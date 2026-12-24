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

    private var level = 1
    private var click: Trigger { [.click, .doubleClick, .tripleClick][level - 1] }
    private var hold: Trigger { [.longPress, .doubleHold, .tripleHold][level - 1] }
    private var waitsForMore: Bool {
        let third = config.action(for: .tripleClick) != nil || config.action(for: .tripleHold) != nil
        return (level < 3 && third) || (level == 1 &&
            (config.action(for: .doubleClick) != nil || config.action(for: .doubleHold) != nil))
    }

    var hasPendingHold: Bool { pending && config.action(for: hold) != nil }

    public var pending: Bool { state == .pressed || state == .secondDown }

    // 遅れて届いたホイールが前の段に属するとき、残りを単発として数え直さない。
    private var invalidSequence = false

    func invalidateSequence() {
        invalidSequence = true
    }

    public func down() -> [ButtonEffect] {
        guard state == .idle || state == .waitingSecond else { return [] }
        if config.holdAction != nil {
            // 複合操作と保持が混在するデータでは、先にキーを押さない。
            guard config.wheel == nil, config.dragMode == nil else {
                state = .consumed
                return []
            }
            state = .holding
            return [.holdBegin, .scheduleTimer(maxHoldDuration)]
        }
        if state == .idle { invalidSequence = false }
        level = state == .waitingSecond ? level + 1 : 1
        state = level == 1 ? .pressed : .secondDown
        dragX = 0
        dragY = 0
        return config.action(for: hold) == nil ? [.cancelTimer] : [.scheduleTimer(longPressDuration)]
    }

    public func consume() -> [ButtonEffect] {
        guard pending else { return [] }
        state = .consumed
        return [.cancelTimer]
    }

    public func crossedThreshold(dx: Double, dy: Double) -> Trigger? {
        dragX += dx
        dragY += dy
        guard max(abs(dragX), abs(dragY)) >= gestureThreshold else { return nil }
        if abs(dragX) >= abs(dragY) { return dragX > 0 ? .dragRight : .dragLeft }
        return dragY > 0 ? .dragDown : .dragUp
    }

    public func drag(dx: Double, dy: Double) -> [ButtonEffect] {
        guard pending,
              let trigger = crossedThreshold(dx: dx, dy: dy) else { return [] }
        return consume() + (config.action(for: trigger) == nil ? [] : [.perform(trigger)])
    }

    private func resolvedClick() -> [ButtonEffect] {
        if invalidSequence { return [] }
        if level == 1 { return [singleClick()] }
        // 連打が未設定でも単発のショートカットを遅れて発火させない。
        return config.action(for: click) == nil ? [] : [.perform(click)]
    }

    public func up() -> [ButtonEffect] {
        if state == .consumed && invalidSequence && waitsForMore {
            state = .waitingSecond
            return [.scheduleTimer(doubleClickInterval)]
        }
        switch state {
        case .holding:
            state = .idle
            return [.cancelTimer, .holdEnd]
        case .pressed, .secondDown:
            if waitsForMore {
                state = .waitingSecond
                return [.scheduleTimer(doubleClickInterval)]
            }
            state = .idle
            let cancel: [ButtonEffect] = level == 1 || config.action(for: hold) != nil ? [.cancelTimer] : []
            return cancel + resolvedClick()
        case .consumed:
            state = .idle
            return []
        case .idle, .waitingSecond:
            return []
        }
    }

    public func timerFired() -> [ButtonEffect] {
        switch state {
        case .pressed, .secondDown:
            guard config.action(for: hold) != nil else { return [] }
            state = .consumed
            return invalidSequence ? [] : [.perform(hold)]
        case .waitingSecond:
            state = .idle
            return resolvedClick()
        case .holding:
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
