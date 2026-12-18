import Foundation

// MARK: - キーの押し・離しの並び

/// 送るキーイベント 1 つ分。
public struct KeyEvent: Equatable, Sendable {
    public var keyCode: UInt16
    public var down: Bool
    /// 修飾キー（⌃⌥⇧⌘）そのものの押し・離しなら true
    public var isModifierKey: Bool
    /// このイベントに付ける修飾キーなどの印（CGEventFlags の値）
    public var flags: UInt64
}

public enum KeySequence {
    /// 修飾キーとそのキー番号（左側のキー）。押す順番もこの順。
    public static let modifierKeys: [(mod: ModifierSet, code: UInt16)] = [
        (.control, 59), (.option, 58), (.shift, 56), (.command, 55),
    ]
    public static let modifierKeyCodes: Set<UInt16> = Set(modifierKeys.map(\.code))

    static let secondaryFn: UInt64 = 0x80_0000   // maskSecondaryFn
    static let numericPad: UInt64 = 0x20_0000    // maskNumericPad

    /// ショートカットを押す（down=true）・離す（down=false）ときに送るキーイベントの並び。
    /// 押すとき: 修飾キーを ⌃⌥⇧⌘ の順に押してから本体のキー。離すとき: 本体のキーを離してから修飾キーを逆順に離す。
    public static func press(_ s: Shortcut, down: Bool, arrow: Bool = false) -> [KeyEvent] {
        let modKeys = modifierKeys.filter { s.modifiers.contains($0.mod) }
        var keyFlags = s.modifiers.rawValue
        if arrow || (123...126).contains(s.keyCode) { keyFlags |= secondaryFn | numericPad }
        var out: [KeyEvent] = []
        if down {
            var current: UInt64 = 0
            for m in modKeys {
                current |= m.mod.rawValue
                out.append(KeyEvent(keyCode: m.code, down: true, isModifierKey: true, flags: current))
            }
            out.append(KeyEvent(keyCode: s.keyCode, down: true, isModifierKey: false, flags: keyFlags))
        } else {
            out.append(KeyEvent(keyCode: s.keyCode, down: false, isModifierKey: false, flags: keyFlags))
            var current = s.modifiers.rawValue
            for m in modKeys.reversed() {
                current &= ~m.mod.rawValue
                out.append(KeyEvent(keyCode: m.code, down: false, isModifierKey: true, flags: current))
            }
        }
        return out
    }
}

// MARK: - 出力先

/// EventCore が「実際に何かをする」ときの出力先。アプリでは CGEvent を送る。テストでは記録するだけ。
public protocol EventOutput: AnyObject {
    /// 割り当てた動作（ショートカットの 1 回押し、戻る、Mission Control など）を行う
    func perform(_ action: ActionConfig, buttonNumber: Int)
    /// キーイベントを 1 つ送る（押し続けの開始・終了に使う）
    func send(_ key: KeyEvent)
    /// 元のボタンのクリックを送り直す
    func click(buttonNumber: Int)
    /// 拡大（+1）・縮小（-1）
    func zoom(_ direction: Int)
    /// なめらかスクロールに量を足す
    func smoothScroll(vertical: Double, horizontal: Double, speed: Double, smoothness: Double, flags: UInt64)
    /// なめらかスクロールを止める
    func stopSmoothScroll()
}

/// 「delay 秒後に fire を呼ぶ」。戻り値を呼ぶと取り消す。
public typealias TimerScheduler = (_ delay: TimeInterval, _ fire: @escaping () -> Void) -> (() -> Void)

/// イベントタップに返す答え。
public enum TapVerdict: Equatable, Sendable {
    /// そのまま通す
    case pass
    /// 止める（アプリに届けない）
    case swallow
    /// 普通のマウス移動に変えて通す（割り当てたボタンのドラッグ）
    case passAsMouseMoved
    /// スクロールの値を書き換えて通す（ScrollLogic.transform で書き換える）
    case rewriteScroll
}

// MARK: - 判断の中心

/// マウスのイベントをどう扱うかを決め、必要なら出力先に動作を頼む。OS に依存しないので単体テストできる。
/// mayChangeEvents が false（観察モード）のときは、どのイベントも .pass を返し、出力先には一切頼まない。
public final class EventCore {
    public var config: AppConfig {
        didSet { configDidChange(from: oldValue) }
    }
    public let mayChangeEvents: Bool
    public weak var output: EventOutput?
    private let schedule: TimerScheduler
    private let doubleClickInterval: TimeInterval

    /// 観察モードで「本番なら何をするか」を知らせる
    public var onObservation: ((String) -> Void)?
    /// ボタン（3 番以降）が押されたとき
    public var onButtonSeen: ((Int) -> Void)?
    /// 設定画面で「ボタンを押して追加」を待っている間だけ入る
    public var captureHandler: ((Int) -> Void)?
    /// 非常停止キーが押されたとき（設定されているときだけキーボードを見る）
    public var onEmergencyStop: (() -> Void)?
    public var emergencyStopKeyCode: UInt16 = EmergencyStop.keyCode

    private var machines: [Int: ButtonStateMachine] = [:]
    private var timers: [Int: () -> Void] = [:]
    /// 押し続けているショートカット（離すときに同じものを離すため）
    public private(set) var heldShortcuts: [Int: Shortcut] = [:]
    private var lastZoomTime: TimeInterval = -1
    private var lastScrollObservation: TimeInterval = -1

    public init(config: AppConfig, mayChangeEvents: Bool, output: EventOutput?,
                doubleClickInterval: TimeInterval = 0.3, schedule: @escaping TimerScheduler) {
        self.config = config
        self.mayChangeEvents = mayChangeEvents
        self.output = output
        self.doubleClickInterval = doubleClickInterval
        self.schedule = schedule
        rebuildMachines()
    }

    public func isManaged(_ number: Int) -> Bool {
        guard config.enabled, number >= 3, let b = config.button(number) else { return false }
        return b.hasAnyAction
    }

    // MARK: キー

    /// キーが押された。非常停止キーなら押し続けを全部離して onEmergencyStop を呼ぶ。
    public func keyDown(keyCode: UInt16, flags: UInt64) -> TapVerdict {
        guard let stop = onEmergencyStop,
              EmergencyStop.matches(keyCode: keyCode, flags: flags, stopKeyCode: emergencyStopKeyCode) else { return .pass }
        releaseEverything()
        stop()
        return mayChangeEvents ? .swallow : .pass
    }

    // MARK: ボタン

    /// 通常のイベント（otherMouseDown / Up）が来たときの答え。
    public func buttonEventVerdict(_ number: Int) -> TapVerdict {
        guard mayChangeEvents else { return .pass }
        if captureHandler != nil && number >= 3 { return .swallow }
        return isManaged(number) ? .swallow : .pass
    }

    /// ボタンの押し・離し（HID から、または HID が使えないときは通常のイベントから）。
    public func button(_ number: Int, down: Bool) {
        guard number >= 3 else { return }   // 左右ボタンには手を出さない
        if down {
            onButtonSeen?(number)
            if let capture = captureHandler {
                capture(number)
                return
            }
        }
        guard config.enabled else { return }
        guard isManaged(number), let m = machines[number] else {
            if down && !mayChangeEvents { onObservation?(ObservationText.unassigned(button: number)) }
            return
        }
        apply(down ? m.down() : m.up(), button: number)
    }

    /// マウスが動いた（dx, dy）。buttonNumber はドラッグ中のボタン（otherMouseDragged のとき）。
    public func moved(dx: Double, dy: Double, draggingButton: Int? = nil) -> TapVerdict {
        if config.enabled, dx != 0 || dy != 0 {
            for (number, m) in machines where m.state == .pressed {
                apply(m.drag(dx: dx, dy: dy), button: number)
            }
        }
        if mayChangeEvents, let n = draggingButton, isManaged(n) { return .passAsMouseMoved }
        return .pass
    }

    private func apply(_ effects: [ButtonEffect], button number: Int) {
        guard let b = config.button(number) else { return }
        for effect in effects {
            if !mayChangeEvents {
                // 観察モード: 本番ならすることを知らせるだけ。タイマーは判定のために本番と同じく動かす。
                if let text = ObservationText.describe(effect: effect, button: b) { onObservation?(text) }
                switch effect {
                case .scheduleTimer, .cancelTimer: break
                default: continue
                }
            }
            switch effect {
            case .perform(let trigger):
                if let action = b.action(for: trigger) { output?.perform(action, buttonNumber: number) }
            case .holdBegin:
                if let s = b.holdAction?.shortcut {
                    heldShortcuts[number] = s
                    KeySequence.press(s, down: true).forEach { output?.send($0) }
                }
            case .holdEnd:
                if let s = heldShortcuts.removeValue(forKey: number) {
                    KeySequence.press(s, down: false).forEach { output?.send($0) }
                }
            case .passthroughClick:
                output?.click(buttonNumber: number)
            case .scheduleTimer(let delay):
                timers.removeValue(forKey: number)?()
                timers[number] = schedule(delay) { [weak self] in
                    guard let self, let m = self.machines[number] else { return }
                    self.timers[number] = nil
                    self.apply(m.timerFired(), button: number)
                }
            case .cancelTimer:
                timers.removeValue(forKey: number)?()
            }
        }
    }

    // MARK: スクロール

    /// スクロールが来た（値は行単位、now は秒）。
    public func scroll(vertical: Double, horizontal: Double, flags: UInt64, isContinuous: Bool,
                       now: TimeInterval) -> TapVerdict {
        guard config.enabled else { return .pass }
        let s = config.scroll
        let decision = ScrollLogic.decide(vertical: vertical, horizontal: horizontal, flags: flags,
                                          isContinuous: isContinuous, config: s)
        if !mayChangeEvents {
            // 観察モード: スクロールは変えずに、本番ならどうするかを（間引いて）知らせる
            if let text = ObservationText.describe(scroll: decision),
               lastScrollObservation < 0 || now - lastScrollObservation > 0.5 {
                lastScrollObservation = now
                onObservation?(text)
            }
            return .pass
        }
        switch decision {
        case .pass:
            return .pass
        case .modify:
            return .rewriteScroll
        case .smooth(let sv, let sh):
            // 横スクロール用の修飾キーはアプリに渡さない（二重に横にならないように）
            var passFlags = flags
            if s.horizontalEnabled, ModifierSet(flags: flags) == s.horizontalModifier {
                passFlags &= ~s.horizontalModifier.rawValue
            }
            output?.smoothScroll(vertical: sv, horizontal: sh, speed: s.speed, smoothness: s.smoothness, flags: passFlags)
            return .swallow
        case .zoom(let direction):
            if lastZoomTime < 0 || now - lastZoomTime > 0.06 {
                lastZoomTime = now
                output?.zoom(direction)
            }
            return .swallow
        }
    }

    // MARK: 設定・片付け

    private func configDidChange(from old: AppConfig) {
        if old.buttons != config.buttons || old.longPressDuration != config.longPressDuration
            || old.gestureThreshold != config.gestureThreshold || old.enabled != config.enabled
            || old.maxHoldDuration != config.maxHoldDuration {
            releaseEverything()
            rebuildMachines()
        }
        if !config.enabled || !config.scroll.smoothEnabled { output?.stopSmoothScroll() }
    }

    private func rebuildMachines() {
        machines = [:]
        for b in config.buttons where b.hasAnyAction {
            machines[b.buttonNumber] = ButtonStateMachine(
                config: b,
                doubleClickInterval: doubleClickInterval,
                longPressDuration: config.longPressDuration,
                gestureThreshold: config.gestureThreshold,
                maxHoldDuration: config.maxHoldDuration)
        }
    }

    /// 押しっぱなしのキー（修飾キーを含む）とタイマーを全部片付ける（無効化・終了・非常停止・設定変更のとき）。
    public func releaseEverything() {
        for (_, cancel) in timers { cancel() }
        timers.removeAll()
        for (_, m) in machines { _ = m.reset() }
        let held = heldShortcuts
        heldShortcuts.removeAll()
        for (_, s) in held.sorted(by: { $0.key < $1.key }) {
            KeySequence.press(s, down: false).forEach { output?.send($0) }
        }
        if mayChangeEvents { output?.stopSmoothScroll() }
    }
}

// MARK: - お試しモードの止め方

/// お試しモードの終わり方を 1 か所にまとめる。時間切れ・非常停止キー・メニューのどれでも、
/// onStop（アプリではイベント処理を止めてキーを全部離し、終了する）を 1 回だけ呼ぶ。
public final class TrialSession {
    public enum StopReason: Equatable, Sendable {
        case timeUp
        case emergencyKey
        case menu
    }

    public let endTime: TimeInterval
    public private(set) var stopReason: StopReason?
    private let onStop: (StopReason) -> Void

    public init(start: TimeInterval, duration: TimeInterval = RunMode.trialDuration,
                onStop: @escaping (StopReason) -> Void) {
        endTime = start + duration
        self.onStop = onStop
    }

    public var isStopped: Bool { stopReason != nil }

    public func remaining(now: TimeInterval) -> TimeInterval { max(0, endTime - now) }

    /// 1 秒ごとに呼ぶ。時間切れなら止める。
    public func tick(now: TimeInterval) {
        if now >= endTime { stop(.timeUp) }
    }

    public func stop(_ reason: StopReason) {
        guard stopReason == nil else { return }
        stopReason = reason
        onStop(reason)
    }
}
