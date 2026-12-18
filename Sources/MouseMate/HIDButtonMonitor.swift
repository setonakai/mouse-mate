import Foundation
import IOKit.hid

/// マウスが実際に送ってきたボタンの信号を、macOS がイベントにする前の段階（HID）で受け取る。
/// EM04 のサイドボタンは、ほかのアプリ（Mac Mouse Fix など）が動いていると通常のイベントに出てこないことがあるため、
/// ボタンの押し・離しはここで受け取る。「入力監視」の許可が必要。
final class HIDButtonMonitor {
    /// (ボタン番号 1〜, 押した=true)
    var onButton: ((Int, Bool) -> Void)?
    /// マウスが取り外された（Bluetooth が切れた）とき
    var onDeviceRemoved: (() -> Void)?

    private var manager: IOHIDManager?
    /// デバイスごと・ボタンごとの押下状態（同じ値が続けて届いても 1 回として扱う）
    private var pressed: [String: Bool] = [:]

    private(set) var isRunning = false

    @discardableResult
    func start() -> Bool {
        if isRunning { return true }
        guard IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted else { return false }
        let m = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let matches: [[String: Any]] = [
            [kIOHIDDeviceUsagePageKey: kHIDPage_GenericDesktop, kIOHIDDeviceUsageKey: kHIDUsage_GD_Mouse],
            [kIOHIDDeviceUsagePageKey: kHIDPage_GenericDesktop, kIOHIDDeviceUsageKey: kHIDUsage_GD_Pointer],
        ]
        IOHIDManagerSetDeviceMatchingMultiple(m, matches as CFArray)
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterInputValueCallback(m, { context, _, _, value in
            guard let context else { return }
            let monitor = Unmanaged<HIDButtonMonitor>.fromOpaque(context).takeUnretainedValue()
            monitor.handle(value)
        }, context)
        IOHIDManagerRegisterDeviceRemovalCallback(m, { context, _, _, _ in
            guard let context else { return }
            let monitor = Unmanaged<HIDButtonMonitor>.fromOpaque(context).takeUnretainedValue()
            monitor.pressed.removeAll()
            monitor.onDeviceRemoved?()
        }, context)
        IOHIDManagerScheduleWithRunLoop(m, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        let result = IOHIDManagerOpen(m, IOOptionBits(kIOHIDOptionsTypeNone))
        guard result == kIOReturnSuccess else {
            IOHIDManagerUnscheduleFromRunLoop(m, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
            return false
        }
        manager = m
        isRunning = true
        return true
    }

    func stop() {
        guard let m = manager else { return }
        IOHIDManagerUnscheduleFromRunLoop(m, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        IOHIDManagerClose(m, IOOptionBits(kIOHIDOptionsTypeNone))
        manager = nil
        isRunning = false
        pressed.removeAll()
    }

    private func handle(_ value: IOHIDValue) {
        let element = IOHIDValueGetElement(value)
        guard IOHIDElementGetUsagePage(element) == UInt32(kHIDPage_Button) else { return }
        let usage = Int(IOHIDElementGetUsage(element))
        guard usage >= 1 else { return }
        let isDown = IOHIDValueGetIntegerValue(value) != 0
        let device = IOHIDElementGetDevice(element)
        let key = "\(UInt(bitPattern: Unmanaged.passUnretained(device).toOpaque()))-\(usage)"
        if pressed[key, default: false] == isDown { return }
        pressed[key] = isDown
        onButton?(usage, isDown)
    }
}
