import AppKit
import CoreGraphics
import MouseCore

/// マウスのイベントを受け取り、設定どおりに書き換えたり動作を行ったりする中心部分。
///
/// - ボタンの押し・離し: HID（入力監視の許可）から受け取る。HID が使えないときは通常のイベントから受け取る。
/// - イベントタップ（アクセシビリティの許可）: 割り当てたボタンの元のイベントを止める、ドラッグ量を測る、スクロールを書き換える。
/// - 割り当てが無いボタン・左右ボタン・キーボードには一切手を出さない。
final class EventEngine: EventOutput {
    /// 判断の中心（MouseCore。単体テストあり）。ここは macOS のイベントとのつなぎ役。
    let core: EventCore

    var config: AppConfig {
        get { core.config }
        set { core.config = newValue }
    }
    var onButtonSeen: ((Int) -> Void)? {
        get { core.onButtonSeen } set { core.onButtonSeen = newValue }
    }
    var captureHandler: ((Int) -> Void)? {
        get { core.captureHandler } set { core.captureHandler = newValue }
    }
    var onObservation: ((String) -> Void)? {
        get { core.onObservation } set { core.onObservation = newValue }
    }
    /// 非常停止キー（⌃⌥⌘S）が押されたとき。設定されているときだけキーボードも見張る（start より前に設定すること）。
    var onEmergencyStop: (() -> Void)? {
        get { core.onEmergencyStop } set { core.onEmergencyStop = newValue }
    }
    var emergencyStopKeyCode: UInt16 {
        get { core.emergencyStopKeyCode } set { core.emergencyStopKeyCode = newValue }
    }
    var mayChangeEvents: Bool { core.mayChangeEvents }

    private let performer = ActionPerformer()
    private let hid = HIDButtonMonitor()
    private let scroller = SmoothScroller()
    private var tap: CFMachPort?
    private var tapSource: CFRunLoopSource?

    private(set) var isTapRunning = false
    var isHIDRunning: Bool { hid.isRunning }

    private let useHID: Bool

    init(config: AppConfig, useHID: Bool = true, mayChangeEvents: Bool = true) {
        self.useHID = useHID
        core = EventCore(config: config, mayChangeEvents: mayChangeEvents, output: nil,
                         doubleClickInterval: NSEvent.doubleClickInterval,
                         schedule: { delay, fire in
                             let item = DispatchWorkItem(block: fire)
                             DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
                             return { item.cancel() }
                         })
        core.output = self
        hid.onButton = { [weak self] number, down, stamp in
            self?.core.button(number, down: down, stamp: stamp)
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
        guard useHID else { return }
        hid.start {
            if self.isTapRunning { self.releaseEverything() }
        }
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
        var types: [CGEventType] = [.otherMouseDown, .otherMouseUp, .otherMouseDragged,
                                    .mouseMoved, .leftMouseDragged, .rightMouseDragged, .scrollWheel]
        if onEmergencyStop != nil { types.append(.keyDown) }
        let mask = types.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << $1.rawValue) }
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        guard let t = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                                        // 観察モードは読むだけのタップ（イベントを止めたり書き換えたりできない）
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

    // MARK: - イベントタップ（CGEvent と EventCore のつなぎ）

    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            // 停止中に押下・解除を取りこぼした可能性がある。
            releaseEverything()
            // macOS が止めたタップを再開する
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        default:
            break
        }
        if event.isSynthesizedByUs { return Unmanaged.passUnretained(event) }

        let eventTime = event.timestamp == 0 ? nil : Double(event.timestamp) / 1e9
        let verdict: TapVerdict
        switch type {
        case .keyDown:
            verdict = core.keyDown(keyCode: UInt16(event.getIntegerValueField(.keyboardEventKeycode)),
                                   flags: event.flags.rawValue)

        case .otherMouseDown, .otherMouseUp:
            let number = Int(event.getIntegerValueField(.mouseEventButtonNumber)) + 1
            let down = type == .otherMouseDown
            let eventNumber = event.getIntegerValueField(.mouseEventNumber)
            let stamp = InputStamp(event: eventTime)
            verdict = core.buttonEventVerdict(number, down: down, eventNumber: eventNumber, stamp: stamp)
            if !hid.isRunning {
                // 設定変更を伴うキャプチャ処理より先にタップの判定を確定しておく。
                core.button(number, down: down, stamp: stamp, eventNumber: eventNumber)
            }

        case .otherMouseDragged:
            let number = Int(event.getIntegerValueField(.mouseEventButtonNumber)) + 1
            verdict = core.moved(dx: Double(event.getIntegerValueField(.mouseEventDeltaX)),
                                 dy: Double(event.getIntegerValueField(.mouseEventDeltaY)),
                                 draggingButton: number, stamp: InputStamp(event: eventTime))

        case .mouseMoved, .leftMouseDragged, .rightMouseDragged:
            verdict = core.moved(dx: Double(event.getIntegerValueField(.mouseEventDeltaX)),
                                 dy: Double(event.getIntegerValueField(.mouseEventDeltaY)),
                                 stamp: InputStamp(event: eventTime))

        case .scrollWheel:
            let time = Double(event.timestamp) / 1e9
            let stamp = InputStamp(event: time > 0 ? time : nil, device: hid.wheelDevice(at: time))
            verdict = core.scroll(vertical: event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1),
                                  horizontal: event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2),
                                  flags: event.flags.rawValue,
                                  isContinuous: event.getIntegerValueField(.scrollWheelEventIsContinuous) != 0,
                                  now: ProcessInfo.processInfo.systemUptime, stamp: stamp) {
                guard let copy = event.copy() else { return nil }
                return { [weak self] result in
                    guard let self, self.mayChangeEvents, self.isTapRunning else { return }
                    if result == .rewriteScroll { self.rewriteScroll(copy) }
                    copy.markAsOurs()
                    copy.post(tap: .cgSessionEventTap)
                }
            }

        default:
            verdict = .pass
        }

        // 観察モードでは、念のためどの答えでもそのまま通す（読むだけのタップなので、そもそも変えられない）
        guard mayChangeEvents else { return Unmanaged.passUnretained(event) }
        switch verdict {
        case .pass:
            return Unmanaged.passUnretained(event)
        case .swallow:
            return nil
        case .passAsMouseMoved:
            // 元のボタンは止めているので、アプリには普通のマウス移動として見せる
            event.type = .mouseMoved
            return Unmanaged.passUnretained(event)
        case .rewriteScroll:
            rewriteScroll(event)
            return Unmanaged.passUnretained(event)
        }
    }

    private func rewriteScroll(_ event: CGEvent) {
        rewrite(event, fields: (.scrollWheelEventDeltaAxis1, .scrollWheelEventDeltaAxis2), integer: true)
        rewrite(event, fields: (.scrollWheelEventFixedPtDeltaAxis1, .scrollWheelEventFixedPtDeltaAxis2), integer: false)
        rewrite(event, fields: (.scrollWheelEventPointDeltaAxis1, .scrollWheelEventPointDeltaAxis2), integer: true)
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

    /// 押しっぱなしのキー（修飾キーを含む）やタイマーを全部片付ける（無効化・終了・非常停止・設定変更のとき）。
    func releaseEverything() {
        core.releaseEverything()
        scroller.stop()
    }

    // MARK: - EventOutput（EventCore からの頼みを実際に行う）

    func perform(_ action: ActionConfig, buttonNumber: Int) {
        guard mayChangeEvents else { return }
        performer.perform(action, buttonNumber: buttonNumber)
    }

    func send(_ key: KeyEvent) {
        guard mayChangeEvents else { return }
        performer.send(key)
    }

    func click(buttonNumber: Int) {
        guard mayChangeEvents else { return }
        performer.click(buttonNumber: buttonNumber)
    }

    func zoom(_ direction: Int) {
        guard mayChangeEvents else { return }
        performer.zoom(direction)
    }

    func smoothScroll(vertical: Double, horizontal: Double, speed: Double, smoothness: Double, flags: UInt64) {
        guard mayChangeEvents else { return }
        scroller.smoothness = smoothness
        scroller.add(vertical: vertical, horizontal: horizontal, speed: speed, flags: CGEventFlags(rawValue: flags))
    }

    func stopSmoothScroll() {
        scroller.stop()
    }
}
