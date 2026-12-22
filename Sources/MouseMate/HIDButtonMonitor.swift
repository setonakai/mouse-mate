import Foundation
import MouseCore
import IOKit.hid

/// マウスが実際に送ってきたボタンの信号を、macOS がイベントにする前の段階（HID）で受け取る。
/// EM04 のサイドボタンは、ほかのアプリ（Mac Mouse Fix など）が動いていると通常のイベントに出てこないことがあるため、
/// ボタンの押し・離しはここで受け取る。「入力監視」の許可が必要。
final class HIDButtonMonitor {
    /// (ボタン番号 1〜, 押した=true)
    var onButton: ((Int, Bool, InputStamp) -> Void)?
    private static let secondsPerTick: Double = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return Double(info.numer) / Double(info.denom) / 1e9
    }()
    private var wheels: [(time: Double, device: UInt)] = []

    // CGEvent には一般マウスのデバイスIDがない。直近のHIDと一意に対応するときだけ補う。
    func wheelDevice(at time: Double) -> UInt? {
        WheelSource.device(at: time, samples: wheels)
    }
    /// マウスが取り外された（Bluetooth が切れた）とき
    var onDeviceRemoved: (() -> Void)?

    private var manager: IOHIDManager?
    /// デバイスごと・ボタンごとの押下状態（同じ値が続けて届いても 1 回として扱う）
    private var pressed: [String: Bool] = [:]

    private(set) var isRunning = false

    @discardableResult
    func start(releaseFallback: () -> Void) -> Bool {
        precondition(Thread.isMainThread)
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
            guard monitor.isRunning else { return }
            monitor.handle(value)
        }, context)
        IOHIDManagerRegisterDeviceRemovalCallback(m, { context, _, _, _ in
            guard let context else { return }
            let monitor = Unmanaged<HIDButtonMonitor>.fromOpaque(context).takeUnretainedValue()
            guard monitor.isRunning else { return }
            monitor.pressed.removeAll()
            monitor.wheels.removeAll()
            monitor.onDeviceRemoved?()
        }, context)
        // RunLoop に登録する前に開く。失敗したマネージャーは通知を配送しない。
        let result = IOHIDManagerOpen(m, IOOptionBits(kIOHIDOptionsTypeNone))
        return PermissionPolicy.activateHID(opened: result == kIOReturnSuccess, releaseFallback: releaseFallback) {
            manager = m
            isRunning = true
            IOHIDManagerScheduleWithRunLoop(m, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        }
    }

    func stop() {
        guard let m = manager else { return }
        isRunning = false
        IOHIDManagerUnscheduleFromRunLoop(m, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        IOHIDManagerClose(m, IOOptionBits(kIOHIDOptionsTypeNone))
        manager = nil
        pressed.removeAll()
        wheels.removeAll()
    }

    private func handle(_ value: IOHIDValue) {
        let element = IOHIDValueGetElement(value)
        let page = IOHIDElementGetUsagePage(element)
        let usage = Int(IOHIDElementGetUsage(element))
        let wheel = (page == kHIDPage_GenericDesktop && usage == kHIDUsage_GD_Wheel)
            || (page == kHIDPage_Consumer && usage == 0x238) // AC Pan
        guard wheel || (page == kHIDPage_Button && usage >= 1) else { return }
        let isDown = IOHIDValueGetIntegerValue(value) != 0
        let device = UInt(bitPattern: Unmanaged.passUnretained(IOHIDElementGetDevice(element)).toOpaque())
        let time = Double(IOHIDValueGetTimeStamp(value)) * Self.secondsPerTick
        if wheel {
            if isDown, let now = InputStamp.nanoseconds(time) {
                wheels.removeAll { now - (InputStamp.nanoseconds($0.time) ?? 0) > 20_000_000 }
                wheels.append((time, device))
            }
            return
        }
        let key = "\(device)-\(usage)"
        if pressed[key, default: false] == isDown { return }
        pressed[key] = isDown
        onButton?(usage, isDown, InputStamp(event: time > 0 ? time : nil, device: device))
    }
}
