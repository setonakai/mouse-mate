import AppKit
import CoreGraphics
import MouseCore

/// マウスのイベントを受け取り、設定どおりに書き換えたり動作を行ったりする中心部分。
///
/// - ボタンの押し・離し: HID（入力監視の許可）から受け取る。HID が使えないときは通常のイベントから受け取る。
/// - イベントタップ（アクセシビリティの許可）: 割り当てたボタンの元のイベントを止める、ドラッグ量を測る、スクロールを書き換える。
/// - 割り当てが無いボタン・左右ボタン・キーボードには一切手を出さない。
final class EventEngine {
    var config: AppConfig {
        didSet { configDidChange(from: oldValue) }
    }

    /// ボタン（3 番以降）が押されたときに番号を知らせる（設定画面の「最後に押されたボタン」用）。
    var onButtonSeen: ((Int) -> Void)?
    /// 設定画面で「ボタンを押して追加」を待っている間だけ入る。押されたボタンは動作させずにここへ渡す。
    var captureHandler: ((Int) -> Void)?

    private let performer = ActionPerformer()
    private let hid = HIDButtonMonitor()
    private let scroller = SmoothScroller()
    private var tap: CFMachPort?
    private var tapSource: CFRunLoopSource?

    private var machines: [Int: ButtonStateMachine] = [:]
    private var timers: [Int: DispatchWorkItem] = [:]
    /// 押している間押し続けているショートカット（離すときに同じものを離すため）
    private var heldShortcuts: [Int: Shortcut] = [:]
    private var lastZoomTime: TimeInterval = 0

    private(set) var isTapRunning = false
    var isHIDRunning: Bool { hid.isRunning }

    private let useHID: Bool
    /// false（観察モード）のときは、イベントを止めない・書き換えない・キーを送らない。読むだけ。
    let mayChangeEvents: Bool
    /// 観察モードで「本番なら何をするか」を知らせる
    var onObservation: ((String) -> Void)?
    /// 非常停止キー（⌃⌥⌘S）が押されたとき。設定されているときだけキーボードも見張る（start より前に設定すること）。
    var onEmergencyStop: (() -> Void)?
    var emergencyStopKeyCode: UInt16 = EmergencyStop.keyCode
    private var lastScrollObservation: TimeInterval = 0

    init(config: AppConfig, useHID: Bool = true, mayChangeEvents: Bool = true) {
        self.config = config
        self.useHID = useHID
        self.mayChangeEvents = mayChangeEvents
        rebuildMachines()
        hid.onButton = { [weak self] number, down in
            self?.handleButton(number, down: down, fromHID: true)
        }
        hid.onDeviceRemoved = { [weak self] in self?.releaseEverything() }
        observeSystemEvents()
    }

    /// スリープ・画面ロック・ユーザ切り替えのときは、押しっぱなしのキーを全部離す。
    static let releaseNotificationNames = ["com.apple.screenIsLocked", "com.apple.screensaver.didstart"]
    static let testReleaseNotificationName = "io.github.setonakai.MouseMate.test.release"

    private func observeSystemEvents() {
        let ws = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification,
                     NSWorkspace.sessionDidResignActiveNotification] {
            ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.releaseEverything() }
        }
        var names = Self.releaseNotificationNames
        if !useHID { names.append(Self.testReleaseNotificationName) } // 動作確認モード用
        for name in names {
            DistributedNotificationCenter.default().addObserver(forName: Notification.Name(name), object: nil, queue: .main) { [weak self] _ in
                self?.releaseEverything()
            }
        }
    }

    // MARK: - 開始・停止

    /// 許可がそろっていれば動き始める。戻り値は「イベントタップが動いているか」。
    @discardableResult
    func start() -> Bool {
        startHID()
        startTap()
        return isTapRunning
    }

    func startHID() {
        if useHID { hid.start() }
    }

    func startTap() {
        if !isTapRunning { createTap() }
    }

    /// 入力監視の許可が無くなったとき: HID を止め、ボタンは通常のイベントから受け取る方式に切り替わる。
    func stopHID() {
        hid.stop()
    }

    func stop() {
        releaseEverything()
        stopTap()
        hid.stop()
    }

    func stopTap() {
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            if let tapSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), tapSource, .commonModes) }
            CFMachPortInvalidate(tap)
        }
        tap = nil
        tapSource = nil
        isTapRunning = false
    }

    private func createTap() {
        let types: [CGEventType] = [.otherMouseDown, .otherMouseUp, .otherMouseDragged,
                                    .mouseMoved, .leftMouseDragged, .rightMouseDragged, .scrollWheel]
        var allTypes = types
        if onEmergencyStop != nil { allTypes.append(.keyDown) }
        let mask = allTypes.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << $1.rawValue) }
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        guard let t = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                                        options: mayChangeEvents ? .defaultTap : .listenOnly,
                                        eventsOfInterest: mask,
                                        callback: { _, type, event, refcon in
            guard let refcon else { return Unmanaged.passUnretained(event) }
            let engine = Unmanaged<EventEngine>.fromOpaque(refcon).takeUnretainedValue()
            return engine.handle(type: type, event: event)
        }, userInfo: refcon) else {
            isTapRunning = false
            return
        }
        let src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, t, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
        CGEvent.tapEnable(tap: t, enable: true)
        tap = t
        tapSource = src
        isTapRunning = true
    }

    // MARK: - イベントタップ

    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            // macOS が止めたタップを再開する
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        default:
            break
        }
        if event.isSynthesizedByUs { return Unmanaged.passUnretained(event) }

        switch type {
        case .keyDown:
            let code = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
            if let stop = onEmergencyStop,
               EmergencyStop.matches(keyCode: code, flags: event.flags.rawValue, stopKeyCode: emergencyStopKeyCode) {
                // 押し続けのキーをすぐ離してから、終了は次の周回で（タップの中で終了処理をしない）
                releaseEverything()
                DispatchQueue.main.async { stop() }
                return mayChangeEvents ? nil : Unmanaged.passUnretained(event)
            }
            return Unmanaged.passUnretained(event)

        case .otherMouseDown, .otherMouseUp:
            let number = Int(event.getIntegerValueField(.mouseEventButtonNumber)) + 1
            let down = type == .otherMouseDown
            if !hid.isRunning {
                // HID が使えないときは、こちらで押し・離しを判定する
                handleButton(number, down: down, fromHID: false)
            }
            if captureHandler != nil && number >= 3 { return nil }
            if !mayChangeEvents { return Unmanaged.passUnretained(event) }
            return isManaged(number) ? nil : Unmanaged.passUnretained(event)

        case .otherMouseDragged:
            let number = Int(event.getIntegerValueField(.mouseEventButtonNumber)) + 1
            feedDrag(event)
            if mayChangeEvents && isManaged(number) {
                // 元のボタンは止めているので、アプリには普通のマウス移動として見せる
                event.type = .mouseMoved
            }
            return Unmanaged.passUnretained(event)

        case .mouseMoved, .leftMouseDragged, .rightMouseDragged:
            feedDrag(event)
            return Unmanaged.passUnretained(event)

        case .scrollWheel:
            return handleScroll(event)

        default:
            return Unmanaged.passUnretained(event)
        }
    }

    private func isManaged(_ number: Int) -> Bool {
        guard config.enabled, number >= 3, let b = config.button(number) else { return false }
        return b.hasAnyAction
    }

    private func feedDrag(_ event: CGEvent) {
        guard config.enabled else { return }
        let dx = Double(event.getIntegerValueField(.mouseEventDeltaX))
        let dy = Double(event.getIntegerValueField(.mouseEventDeltaY))
        guard dx != 0 || dy != 0 else { return }
        for (number, m) in machines where m.state == .pressed {
            apply(m.drag(dx: dx, dy: dy), button: number)
        }
    }

    // MARK: - ボタン

    private func handleButton(_ number: Int, down: Bool, fromHID: Bool) {
        // 左右ボタンには手を出さない
        guard number >= 3 else { return }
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
                if let action = b.action(for: trigger) {
                    performer.perform(action, buttonNumber: number)
                }
            case .holdBegin:
                if let s = b.holdAction?.shortcut {
                    heldShortcuts[number] = s
                    performer.press(s, down: true)
                }
            case .holdEnd:
                if let s = heldShortcuts.removeValue(forKey: number) {
                    performer.press(s, down: false)
                }
            case .passthroughClick:
                performer.click(buttonNumber: number)
            case .scheduleTimer(let delay):
                timers[number]?.cancel()
                let item = DispatchWorkItem { [weak self] in
                    guard let self, let m = self.machines[number] else { return }
                    self.timers[number] = nil
                    self.apply(m.timerFired(), button: number)
                }
                timers[number] = item
                DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
            case .cancelTimer:
                timers.removeValue(forKey: number)?.cancel()
            }
        }
    }

    // MARK: - スクロール

    private func handleScroll(_ event: CGEvent) -> Unmanaged<CGEvent>? {
        guard config.enabled else { return Unmanaged.passUnretained(event) }
        let s = config.scroll
        let isContinuous = event.getIntegerValueField(.scrollWheelEventIsContinuous) != 0
        let v = event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1)
        let h = event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2)
        let flags = event.flags.rawValue

        let decision = ScrollLogic.decide(vertical: v, horizontal: h, flags: flags, isContinuous: isContinuous, config: s)
        if !mayChangeEvents {
            // 観察モード: スクロールは変えずに、本番ならどうするかを（間引いて）知らせる
            let now = ProcessInfo.processInfo.systemUptime
            if let text = ObservationText.describe(scroll: decision), now - lastScrollObservation > 0.5 {
                lastScrollObservation = now
                onObservation?(text)
            }
            return Unmanaged.passUnretained(event)
        }
        switch decision {
        case .pass:
            return Unmanaged.passUnretained(event)

        case .modify:
            rewrite(event, fields: (.scrollWheelEventDeltaAxis1, .scrollWheelEventDeltaAxis2), integer: true)
            rewrite(event, fields: (.scrollWheelEventFixedPtDeltaAxis1, .scrollWheelEventFixedPtDeltaAxis2), integer: false)
            rewrite(event, fields: (.scrollWheelEventPointDeltaAxis1, .scrollWheelEventPointDeltaAxis2), integer: true)
            return Unmanaged.passUnretained(event)

        case .smooth(let sv, let sh):
            scroller.smoothness = s.smoothness
            // 修飾キー（横スクロール用など）はアプリに渡さない。⇧ を押したまま縦→横にした場合に二重で横にならないように。
            var passFlags = event.flags
            if s.horizontalEnabled, ModifierSet(flags: flags) == s.horizontalModifier {
                passFlags.remove(CGEventFlags(rawValue: s.horizontalModifier.rawValue))
            }
            scroller.add(vertical: sv, horizontal: sh, speed: s.speed, flags: passFlags)
            return nil

        case .zoom(let direction):
            let now = ProcessInfo.processInfo.systemUptime
            if now - lastZoomTime > 0.06 {
                lastZoomTime = now
                performer.zoom(direction)
            }
            return nil
        }
    }

    private func rewrite(_ event: CGEvent, fields: (CGEventField, CGEventField), integer: Bool) {
        let a = integer ? Double(event.getIntegerValueField(fields.0)) : event.getDoubleValueField(fields.0)
        let b = integer ? Double(event.getIntegerValueField(fields.1)) : event.getDoubleValueField(fields.1)
        let r = ScrollLogic.transform(vertical: a, horizontal: b, flags: event.flags.rawValue, config: config.scroll)
        if integer {
            event.setIntegerValueField(fields.0, value: Int64(r.vertical))
            event.setIntegerValueField(fields.1, value: Int64(r.horizontal))
        } else {
            event.setDoubleValueField(fields.0, value: r.vertical)
            event.setDoubleValueField(fields.1, value: r.horizontal)
        }
    }

    // MARK: - 設定の変更

    private func configDidChange(from old: AppConfig) {
        if old.buttons != config.buttons || old.longPressDuration != config.longPressDuration
            || old.gestureThreshold != config.gestureThreshold || old.enabled != config.enabled
            || old.maxHoldDuration != config.maxHoldDuration {
            releaseEverything()
            rebuildMachines()
        }
        if !config.enabled || !config.scroll.smoothEnabled { scroller.stop() }
    }

    private func rebuildMachines() {
        machines = [:]
        for b in config.buttons where b.hasAnyAction {
            machines[b.buttonNumber] = ButtonStateMachine(
                config: b,
                doubleClickInterval: NSEvent.doubleClickInterval,
                longPressDuration: config.longPressDuration,
                gestureThreshold: config.gestureThreshold,
                maxHoldDuration: config.maxHoldDuration)
        }
    }

    /// 押しっぱなしのキーやタイマーを全部片付ける（無効化・終了・設定変更のとき）。
    func releaseEverything() {
        for (_, item) in timers { item.cancel() }
        timers.removeAll()
        for (_, m) in machines { _ = m.reset() }
        for (_, s) in heldShortcuts { performer.press(s, down: false) }
        heldShortcuts.removeAll()
        scroller.stop()
    }
}
