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

    private enum Compound { case wheel, drag }
    private var compound: [Int: Compound] = [:]
    private func beginCompound(_ kind: Compound, button n: Int) {
        compound[n] = kind
        // ボタンを離した通知が失われても移動やホイールを奪い続けない。
        timers[n] = schedule(config.maxHoldDuration) { [weak self] in
            self?.compound[n] = nil
            self?.timers[n] = nil
        }
    }

    private var wheelOrder: UInt64 = 0
    private struct PendingWheel {
        let order: UInt64
        let stamp: InputStamp
        let vertical: Double
        let horizontal: Double
        let flags: UInt64
        let now: TimeInterval
        let replay: (TapVerdict) -> Void
        let cancel: () -> Void
    }
    private var awaitingRelease: [Int: [UUID: PendingWheel]] = [:]
    private var recentWheels: [InputStamp] = []
    private var presses: [Int: PressInterval] = [:]
    // 連打の隙間は押下に含めない。最後の区間は presses、確定前の各区間はここに保持。
    private var previous: [Int: [PressInterval]] = [:]
    private var early: [Int: [InputStamp]] = [:]
    private struct DeferredClick {
        let button: Int
        let intervals: [PressInterval]
        let effects: [ButtonEffect]
        let cancel: () -> Void
    }
    private var deferred: [UUID: DeferredClick] = [:]

    private func cancelLateClicks(_ stamp: InputStamp) -> Bool {
        var matched = false
        for (id, click) in deferred where click.intervals.contains(where: { $0.contains(stamp) }) {
            deferred.removeValue(forKey: id)?.cancel()
            matched = true
        }
        for (n, interval) in presses {
            // 時刻不明で前回と現在の両方に重なる場合は、押下中のホイールを優先。
            if interval.end == nil && interval.contains(stamp) { continue }
            let earlier = previous[n]?.contains(where: { $0.contains(stamp) }) == true
            guard earlier || (interval.end != nil && interval.contains(stamp)),
                  let m = machines[n] else { continue }
            guard m.state == .waitingSecond || m.pending else { continue }
            m.invalidateSequence()
            matched = true
        }
        return matched
    }

    private var machines: [Int: ButtonStateMachine] = [:]
    private var timers: [Int: () -> Void] = [:]
    /// 押し続けているショートカット（離すときに同じものを離すため）
    public private(set) var heldShortcuts: [Int: Shortcut] = [:]
    /// 停止時に、タイマーの取消だけでなく保留データの破棄も検証する。
    var hasPendingInput: Bool {
        !swallowedDowns.isEmpty || !timers.isEmpty || !awaitingRelease.isEmpty || !deferred.isEmpty ||
        !recentWheels.isEmpty || !presses.isEmpty || !previous.isEmpty ||
        !early.isEmpty || !compound.isEmpty || !heldShortcuts.isEmpty || !holdOwners.isEmpty ||
        machines.values.contains { $0.state != .idle }
    }

    private struct ZoomTime {
        let event: Int64?
        let arrival: Int64?

        init(_ stamp: InputStamp, now: TimeInterval) {
            event = stamp.eventNS
            arrival = InputStamp.nanoseconds(now)
        }

        func canFollow(_ previous: Self) -> Bool {
            // 片方でも発生時刻が不明なら、両方とも受信時刻で比較する。
            if let event, let prior = previous.event { return event - prior >= 60_000_000 }
            guard let arrival, let prior = previous.arrival else { return false }
            return arrival - prior >= 60_000_000
        }
    }

    private var lastZoom: [Int: ZoomTime] = [:]

    // 0 は修飾キー式。ボタンは押下ごとに独立して間引く。
    private func zoom(_ direction: Int, at time: ZoomTime, button: Int) {
        if let last = lastZoom[button], !time.canFollow(last) { return }
        lastZoom[button] = time
        output?.zoom(direction)
    }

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

    /// 今、新しく押された場合の判定。解除の判定には使わない。
    public func buttonEventVerdict(_ number: Int) -> TapVerdict {
        guard mayChangeEvents else { return .pass }
        if config.enabled && captureHandler != nil && number >= 3 { return .swallow }
        return isManaged(number) ? .swallow : .pass
    }

    // CGEvent の対応する down/up は同じ mouseEventNumber を持つ。
    // HID は別経路なので、実際にタップで抑止した押下だけを記録する。
    private struct TapPress {
        let button: Int
        let event: Int64
        let startNS: Int64?
    }
    private var swallowedDowns: [TapPress] = []

    public func buttonEventVerdict(_ number: Int, down: Bool, eventNumber: Int64, stamp: InputStamp = InputStamp()) -> TapVerdict {
        guard mayChangeEvents, number >= 3 else { return .pass }
        let key = TapPress(button: number, event: eventNumber, startNS: stamp.eventNS)
        // 押下を取りこぼした解除は通す。番号が再利用されたら必ず今回の押下で決め直す。
        if let index = swallowedDowns.firstIndex(where: { $0.button == number && $0.event == eventNumber }) {
            if !down, let start = swallowedDowns[index].startNS, let end = stamp.eventNS, end < start {
                return .pass
            }
            swallowedDowns.remove(at: index)
            if !down { return .swallow }
        }
        guard down, buttonEventVerdict(number) == .swallow else { return .pass }
        // 解除通知が失われ続けても記録を増やし続けない。
        if swallowedDowns.count >= 64 { swallowedDowns.removeFirst() }
        swallowedDowns.append(key)
        return .swallow
    }

    // 同じボタンの保持は最初の押下だけが開始する。識別情報が欠けた解除は
    // キーが残らないよう受け付け、明らかに古い解除は番号再利用時も除外する。
    private struct HoldOwner {
        let start: InputStamp
        let eventNumber: Int64?

        func accepts(_ end: InputStamp, eventNumber: Int64?) -> Bool {
            if let a = start.eventNS, let b = end.eventNS, b < a { return false }
            if let a = start.device, let b = end.device { return a == b }
            if let a = self.eventNumber, let b = eventNumber { return a == b }
            return true
        }
    }
    private var holdOwners: [Int: HoldOwner] = [:]

    // タップの抑止記録とは別に、通過した押下も設定変更をまたいで照合する。
    private var fallbackDowns: [TapPress] = []

    /// ボタンの押し・離し（HID から、または HID が使えないときは通常のイベントから）。
    public func button(_ number: Int, down: Bool, stamp: InputStamp = InputStamp(), eventNumber: Int64? = nil) {
        guard number >= 3 else { return }   // 左右ボタンには手を出さない
        var matchedEvent: Int64?
        if let id = eventNumber, stamp.device == nil {
            if let index = fallbackDowns.firstIndex(where: { $0.button == number && $0.event == id }) {
                if let start = fallbackDowns[index].startNS, let time = stamp.eventNS, time < start { return }
                fallbackDowns.remove(at: index)
                matchedEvent = id
            }
            if down {
                if fallbackDowns.count >= 64 { fallbackDowns.removeFirst() }
                fallbackDowns.append(TapPress(button: number, event: id, startNS: stamp.eventNS))
            }
        }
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
        if !down, let press = presses[number], !press.start.matches(stamp) || press.end != nil { return }
        if !down, var interval = presses[number] {
            interval.end = stamp
            // タイマーと解除のうち先に取り出した側だけが処理する。
            let batch = awaitingRelease.removeValue(forKey: number) ?? [:]
            for wheel in batch.values.sorted(by: {
                ($0.stamp.eventNS ?? $0.stamp.receivedNS, $0.order) <
                ($1.stamp.eventNS ?? $1.stamp.receivedNS, $1.order)
            }) {
                wheel.cancel()
                resolveWheel(wheel, number: number, interval: interval)
            }
        }
        if !down {
            lastZoom[number] = nil
            if compound[number] == .wheel && stamp.eventNS == nil { m.invalidateSequence() }
        }
        if !down, compound.removeValue(forKey: number) != nil {
            timers.removeValue(forKey: number)?()
        }
        guard m.config.holdAction == nil else {
            if down {
                let effects = m.down()
                if effects.contains(.holdBegin) {
                    holdOwners[number] = HoldOwner(start: stamp, eventNumber: eventNumber)
                }
                apply(effects, button: number)
            } else if holdOwners[number]?.accepts(stamp, eventNumber: matchedEvent) != false {
                if matchedEvent == nil, let id = holdOwners[number]?.eventNumber {
                    fallbackDowns.removeAll { $0.button == number && $0.event == id }
                }
                apply(m.up(), button: number)
            }
            return
        }
        if down {
            guard m.state == .idle || m.state == .waitingSecond else { return }
            if m.state == .waitingSecond, let last = presses[number] {
                previous[number, default: []].append(last)
            } else {
                previous[number] = nil
            }
            var press = PressInterval(start: stamp)
            let effects = m.down()
            if m.hasPendingHold, let start = stamp.eventNS,
               let duration = InputStamp.nanoseconds(config.longPressDuration) {
                press.holdDeadline = start + duration
            }
            presses[number] = press
            apply(effects, button: number)
            // 解除が遅れて届くまでは、実際は解除後に回した可能性がある。
            early[number] = recentWheels.filter {
                stamp.receivedNS <= $0.receivedNS + PressInterval.graceNS && press.contains($0)
            }
        } else {
            guard var press = presses[number], press.start.matches(stamp) else { return }
            press.end = stamp
            presses[number] = press
            if early.removeValue(forKey: number)?.contains(where: press.contains) == true {
                recentWheels.removeAll(where: press.contains)
                m.invalidateSequence()
            }
            var effects: [ButtonEffect] = []
            var remaining = PressInterval.grace
            if m.hasPendingHold, let deadline = press.holdDeadline,
               let start = press.start.eventNS, let end = stamp.eventNS, end >= deadline {
                timers.removeValue(forKey: number)?()
                // 解除が猶予中に届いても、さらに20msを足さない。
                let elapsed = stamp.receivedNS - press.start.receivedNS
                let budget = deadline - start + PressInterval.graceNS - elapsed
                remaining = Double(max(0, min(PressInterval.graceNS, budget))) / 1e9
                effects = m.timerFired()
            }
            effects += m.up()
            let clicks = effects.filter {
                switch $0 {
                case .perform, .passthroughClick: return true
                default: return false
                }
            }
            apply(effects.filter { !clicks.contains($0) }, button: number)
            if press.start.eventNS == nil && m.config.wheel == nil {
                // 発生時刻もホイール割当もない従来の入力は解除時に確定する。
                apply(clicks, button: number)
            } else if !clicks.isEmpty {
                let id = UUID()
                let cancel = schedule(remaining) { [weak self] in
                    guard let self, let click = self.deferred.removeValue(forKey: id) else { return }
                    self.apply(click.effects, button: click.button)
                }
                deferred[id] = DeferredClick(button: number, intervals: (previous[number] ?? []) + [press], effects: clicks, cancel: cancel)
            }
            if m.state != .waitingSecond {
                presses[number] = nil
                previous[number] = nil
            }
        }
    }

    /// 解除後の移動では、通過済みのポインタ移動を再現せず誤クリックだけを防ぐ。
    private func reconcileMotion(dx: Double, dy: Double, button: Int?, stamp: InputStamp) {
        func crossed(_ interval: PressInterval) -> Bool {
            interval.contains(stamp) && interval.motion.crosses(dx, dy, threshold: config.gestureThreshold)
        }
        for (id, click) in deferred where button == nil || button == click.button {
            if click.intervals.contains(where: crossed) {
                deferred.removeValue(forKey: id)?.cancel()
            }
        }
        for (n, interval) in presses where button == nil || button == n {
            if previous[n]?.contains(where: crossed) == true ||
                (crossed(interval) && (interval.end != nil || awaitingRelease[n] != nil)) {
                machines[n]?.invalidateSequence()
            }
        }
    }

    /// マウスが動いた（dx, dy）。buttonNumber はドラッグ中のボタン（otherMouseDragged のとき）。
    public func moved(dx: Double, dy: Double, draggingButton: Int? = nil, stamp: InputStamp = InputStamp()) -> TapVerdict {
        if config.enabled, dx != 0 || dy != 0 {
            reconcileMotion(dx: dx, dy: dy, button: draggingButton, stamp: stamp)
            if !compound.isEmpty {
                for (n, m) in machines where m.pending && presses[n]?.start.matches(stamp) != false {
                    apply(m.consume(), button: n)
                }
            }
            if let n = compound.first(where: {
                $0.value == .drag && presses[$0.key]?.start.matches(stamp) != false
            })?.key {
                if mayChangeEvents && machines[n]?.config.dragMode == .scroll {
                    dragScroll(dx, dy)
                }
                return mayChangeEvents ? .swallow : .pass
            }
            let pending = machines.filter { n, m in
                m.pending && awaitingRelease[n] == nil && (draggingButton == nil || draggingButton == n)
                    && presses[n]?.contains(stamp) != false
            }
            if pending.count > 1 {
                if pending.values.contains(where: { $0.crossedThreshold(dx: dx, dy: dy) != nil }) {
                    for (n, m) in pending { apply(m.consume(), button: n) }
                }
                if mayChangeEvents, let n = draggingButton, isManaged(n) { return .passAsMouseMoved }
                return .pass
            }
            for (number, m) in pending {
                if let mode = m.config.dragMode {
                    guard let direction = m.crossedThreshold(dx: dx, dy: dy) else { continue }
                    apply(m.consume(), button: number)

                    beginCompound(.drag, button: number)
                    if !mayChangeEvents {
                        onObservation?(ButtonConfig.displayName(for: number) + "：" + mode.title + "（予定）")
                        return .pass
                    }
                    if mode == .scroll {
                        dragScroll(dx, dy)
                    } else {
                        let kind: ActionKind = switch direction {
                        case .dragLeft: .spaceLeft
                        case .dragRight: .spaceRight
                        case .dragUp: .missionControl
                        default: .appExpose
                        }
                        output?.perform(ActionConfig(kind: kind), buttonNumber: number)
                    }
                    return .swallow
                }
                apply(m.drag(dx: dx, dy: dy), button: number)
            }
        }
        if mayChangeEvents, let n = draggingButton, isManaged(n) { return .passAsMouseMoved }
        return .pass
    }

    private func apply(_ effects: [ButtonEffect], button number: Int) {
        guard let b = config.button(number) else { return }
        for effect in effects {
            if case .holdEnd = effect { holdOwners[number] = nil }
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
                    if m.hasPendingHold, self.presses[number]?.holdDeadline != nil {
                        // 実時刻の閾値は動かさず、直前の通知だけを待つ。
                        self.timers[number] = self.schedule(PressInterval.grace) { [weak self] in
                            self?.finishTimer(number)
                        }
                    } else {
                        self.finishTimer(number)
                    }
                }
            case .cancelTimer:
                timers.removeValue(forKey: number)?()
            }
        }
    }

    private func finishTimer(_ number: Int) {
        guard timers.removeValue(forKey: number) != nil, let m = machines[number] else { return }
        if awaitingRelease[number] != nil { return }
        if m.pending, early[number]?.isEmpty == false {
            apply(m.consume(), button: number)
        } else {
            apply(m.timerFired(), button: number)
        }
        if m.state == .idle {
            presses[number] = nil
            previous[number] = nil
        }
    }

    private func dragScroll(_ dx: Double, _ dy: Double) {
        output?.smoothScroll(vertical: -dy / 36, horizontal: -dx / 36,
                             speed: 0.5, smoothness: 0.35, flags: 0)
    }

    /// 押下中に届いた通知は、解除が遅れている可能性がある。
    /// タップは直ちに返し、確定までは元イベントのコピーだけを保持する。
    private func resolveWheel(_ wheel: PendingWheel, number n: Int, interval: PressInterval) {
        var effective = interval
        // 解除時のバッチでは先行する1件が長押しとの競合に勝つ場合もある。
        if compound[n] == .wheel { effective.holdDeadline = nil }
        if effective.contains(wheel.stamp) {
            commitWheel(n, wheel.vertical, wheel.horizontal, at: ZoomTime(wheel.stamp, now: wheel.now))
        } else {
            let verdict = ordinaryScroll(vertical: wheel.vertical, horizontal: wheel.horizontal,
                                         flags: wheel.flags, isContinuous: false, now: wheel.now, stamp: wheel.stamp)
            if mayChangeEvents && verdict != .swallow { wheel.replay(verdict) }
        }
    }

    private func wheelInput(_ v: Double, _ h: Double, stamp: InputStamp, flags: UInt64,
                            now: TimeInterval, capture: () -> ((TapVerdict) -> Void)?) -> TapVerdict? {
        recentWheels.removeAll { stamp.receivedNS > $0.receivedNS + PressInterval.graceNS }
        let late = cancelLateClicks(stamp)
        let pending = machines.filter { n, m in
            guard m.pending else { return false }
            guard var press = presses[n] else { return true }
            // 先行するホイールの判定中も後続を通常処理へ漏らさない。
            if awaitingRelease[n] != nil { press.holdDeadline = nil }
            return press.contains(stamp)
        }
        if compound.contains(where: { n, mode in
            mode == .drag && presses[n]?.start.matches(stamp) != false
        }) { return mayChangeEvents ? .swallow : .pass }
        let active = compound.first { $0.value == .wheel && presses[$0.key]?.contains(stamp) != false }?.key
        guard let n = active ?? (pending.count == 1 ? pending.keys.first : nil),
              let m = machines[n], m.config.wheel != nil else {
            for (n, machine) in pending {
                // 未割当なら通常処理を今すぐ通す。取消だけを解除時に再判定する。
                // 押下以降の最も早い候補だけで、区間内に1件でもあるか判定できる。
                if let time = stamp.eventNS, presses[n]?.start.eventNS != nil {
                    if early[n]?.contains(where: { ($0.eventNS ?? -1) <= time }) != true {
                        early[n] = [stamp]
                    }
                } else {
                    machine.invalidateSequence()
                    apply(machine.consume(), button: n)
                }
            }
            if pending.isEmpty && (!late || stamp.event == nil) { recentWheels.append(stamp) }
            return nil
        }
        if stamp.event != nil, presses[n]?.start.event != nil {
            let id = UUID()
            let replay = mayChangeEvents ? capture() : nil
            if mayChangeEvents && replay == nil {
                // 複製できない場合は元のスクロールを通し、誤クリックのみ抑止。
                m.invalidateSequence()
                return .pass
            }
            let cancel = schedule(PressInterval.grace) { [weak self] in
                guard let self, let wheel = self.awaitingRelease[n]?.removeValue(forKey: id),
                      let interval = self.presses[n] else { return }
                if self.awaitingRelease[n]?.isEmpty == true { self.awaitingRelease[n] = nil }
                self.resolveWheel(wheel, number: n, interval: interval)
            }
            wheelOrder &+= 1
            awaitingRelease[n, default: [:]][id] = PendingWheel(order: wheelOrder, stamp: stamp, vertical: v,
                horizontal: h, flags: flags, now: now, replay: replay ?? { _ in }, cancel: cancel)
        } else {
            m.invalidateSequence()
            commitWheel(n, v, h, at: ZoomTime(stamp, now: now))
        }
        return mayChangeEvents ? .swallow : .pass
    }

    private func commitWheel(_ n: Int, _ v: Double, _ h: Double, at time: ZoomTime) {
        guard let m = machines[n], let mode = m.config.wheel else { return }
        let active = compound[n]
        if active == nil {
            apply(m.consume(), button: n)
            presses[n]?.holdDeadline = nil
            beginCompound(.wheel, button: n)
        }
        guard mayChangeEvents else {
            if active == nil { onObservation?(ButtonConfig.displayName(for: n) + "：" + mode.title + "（予定）") }
            return
        }
        let delta = v == 0 ? h : v
        switch mode {
        case .desktop, .spaces:
            guard active == nil else { return }
            let kind: ActionKind = mode == .desktop
                ? (delta > 0 ? .showDesktop : .launchpad)
                : (delta > 0 ? .spaceLeft : .spaceRight)
            output?.perform(ActionConfig(kind: kind), buttonNumber: n)
        case .zoom:
            zoom(delta > 0 ? 1 : -1, at: time, button: n)
        case .horizontal:
            output?.smoothScroll(vertical: 0, horizontal: delta, speed: 1, smoothness: 0.4, flags: 0)
        case .fast, .precise:
            output?.smoothScroll(vertical: v, horizontal: h, speed: mode == .fast ? 3 : 0.15,
                                 smoothness: 0.25, flags: 0)
        }
    }

    // MARK: スクロール

    /// スクロールが来た（値は行単位、now は秒）。
    public func scroll(vertical: Double, horizontal: Double, flags: UInt64, isContinuous: Bool,
                       now: TimeInterval, stamp: InputStamp = InputStamp(),
                       capture: () -> ((TapVerdict) -> Void)? = { { _ in } }) -> TapVerdict {
        guard config.enabled else { return .pass }
        if !isContinuous, (vertical != 0 || horizontal != 0),
           let verdict = wheelInput(vertical, horizontal, stamp: stamp, flags: flags,
                                    now: now, capture: capture) { return verdict }
        return ordinaryScroll(vertical: vertical, horizontal: horizontal, flags: flags,
                              isContinuous: isContinuous, now: now, stamp: stamp)
    }

    private func ordinaryScroll(vertical: Double, horizontal: Double, flags: UInt64,
                                isContinuous: Bool, now: TimeInterval, stamp: InputStamp) -> TapVerdict {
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
            zoom(direction, at: ZoomTime(stamp, now: now), button: 0)
            return .swallow
        }
    }

    // MARK: 設定・片付け

    private func configDidChange(from old: AppConfig) {
        if old.buttons != config.buttons || old.longPressDuration != config.longPressDuration
            || old.gestureThreshold != config.gestureThreshold || old.enabled != config.enabled
            || old.maxHoldDuration != config.maxHoldDuration {
            // 割り当てを変更しても、タップで抑止した押下には対応する解除が必要。
            releaseActions()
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
        swallowedDowns.removeAll()
        fallbackDowns.removeAll()
        releaseActions()
    }

    private func releaseActions() {
        for click in deferred.values { click.cancel() }
        deferred.removeAll()
        for batch in awaitingRelease.values { for wheel in batch.values { wheel.cancel() } }
        awaitingRelease.removeAll()
        recentWheels.removeAll()
        presses.removeAll()
        previous.removeAll()
        early.removeAll()
        compound.removeAll()
        lastZoom.removeAll()
        for (_, cancel) in timers { cancel() }
        timers.removeAll()
        for (_, m) in machines { _ = m.reset() }
        let held = heldShortcuts
        holdOwners.removeAll()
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
