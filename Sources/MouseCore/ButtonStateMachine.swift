import Foundation

/// ボタンの押し方を判定した結果、アプリ側がすべきこと。
public enum ButtonEffect: Equatable, Sendable {
    /// このきっかけに割り当てた動作を 1 回行う。
    case perform(Trigger)
    /// 「押している間キーを押し続ける」の開始・終了。
    case holdBegin
    case holdEnd
    /// 割り当てが無かったので、元のボタンのクリックをそのまま送り直す。
    case passthroughClick
    /// 指定秒数後に timerFired() を呼んでほしい（前のタイマーは取り消す）。
    case scheduleTimer(TimeInterval)
    case cancelTimer
}

/// ボタン 1 つ分の「クリック／ダブルクリック／長押し／押したまま動かす」の判定。
/// 時間やタイマーは外から渡すので、単体でテストできる。
public final class ButtonStateMachine {
    public enum State: Equatable {
        case idle
        case pressed          // 押されている（まだ何も決まっていない）
        case consumed         // 長押しやジェスチャーで使い切った。離されたら終わり
        case waitingSecond    // 1 回目が離された。ダブルクリックの 2 回目を待っている
        case secondDown       // 2 回目が押されている
        case holding          // 押している間キーを押し続けている
    }

    public private(set) var state: State = .idle
    public var config: ButtonConfig
    public var doubleClickInterval: TimeInterval
    public var longPressDuration: TimeInterval
    public var gestureThreshold: Double
    /// 押し続けの最長時間。これを過ぎたら自動でキーを離す（押しっぱなし防止の安全装置）。
    public var maxHoldDuration: TimeInterval

    private var dragX: Double = 0
    private var dragY: Double = 0

    public init(config: ButtonConfig, doubleClickInterval: TimeInterval = 0.3,
                longPressDuration: TimeInterval = 0.45, gestureThreshold: Double = 40,
                maxHoldDuration: TimeInterval = 60) {
        self.config = config
        self.doubleClickInterval = doubleClickInterval
        self.longPressDuration = longPressDuration
        self.gestureThreshold = gestureThreshold
        self.maxHoldDuration = maxHoldDuration
    }

    public func down() -> [ButtonEffect] {
        if config.holdAction != nil {
            if state == .holding { return [] }
            state = .holding
            return [.holdBegin, .scheduleTimer(maxHoldDuration)]
        }
        switch state {
        case .waitingSecond:
            state = .secondDown
            return [.cancelTimer]
        case .idle, .consumed, .secondDown, .pressed, .holding:
            state = .pressed
            dragX = 0
            dragY = 0
            if config.action(for: .longPress) != nil {
                return [.scheduleTimer(longPressDuration)]
            }
            return [.cancelTimer]
        }
    }

    /// ボタンを押したままマウスが動いた量（右・下が正）。
    public func drag(dx: Double, dy: Double) -> [ButtonEffect] {
        guard state == .pressed, config.hasGestures else { return [] }
        dragX += dx
        dragY += dy
        guard max(abs(dragX), abs(dragY)) >= gestureThreshold else { return [] }
        let trigger: Trigger
        if abs(dragX) >= abs(dragY) {
            trigger = dragX > 0 ? .dragRight : .dragLeft
        } else {
            trigger = dragY > 0 ? .dragDown : .dragUp
        }
        state = .consumed
        if config.action(for: trigger) != nil {
            return [.cancelTimer, .perform(trigger)]
        }
        // その向きには割り当てが無い: 動かしたので「クリック」でもない。何もしない。
        return [.cancelTimer]
    }

    public func up() -> [ButtonEffect] {
        switch state {
        case .holding:
            state = .idle
            return [.cancelTimer, .holdEnd]
        case .pressed:
            if config.action(for: .doubleClick) != nil {
                state = .waitingSecond
                return [.scheduleTimer(doubleClickInterval)]
            }
            state = .idle
            return [.cancelTimer, singleClick()]
        case .secondDown:
            state = .idle
            return [.perform(.doubleClick)]
        case .consumed:
            state = .idle
            return []
        case .idle, .waitingSecond:
            return []
        }
    }

    public func timerFired() -> [ButtonEffect] {
        switch state {
        case .pressed:
            guard config.action(for: .longPress) != nil else { return [] }
            state = .consumed
            return [.perform(.longPress)]
        case .waitingSecond:
            state = .idle
            return [singleClick()]
        case .holding:
            // 長く押し続けすぎた: キーを離す。ボタンが離されるまでは何もしない。
            state = .consumed
            return [.holdEnd]
        default:
            return []
        }
    }

    /// 設定が変わったときや無効にしたときに、途中の状態を片付ける。
    public func reset() -> [ButtonEffect] {
        let wasHolding = state == .holding
        state = .idle
        return wasHolding ? [.holdEnd, .cancelTimer] : [.cancelTimer]
    }

    private func singleClick() -> ButtonEffect {
        config.action(for: .click) != nil ? .perform(.click) : .passthroughClick
    }
}
