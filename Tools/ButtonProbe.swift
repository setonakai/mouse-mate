// ButtonProbe: マウスボタンの番号を記録する診断ツール。
// 使い方: swift Tools/ButtonProbe.swift [秒数]
// - HID 層（デバイスが実際に送った信号）と CGEvent 層（macOS が作ったイベント）の両方を記録する。
import Foundation
import IOKit.hid
import CoreGraphics

let seconds = Double(CommandLine.arguments.dropFirst().first ?? "60") ?? 60
setvbuf(stdout, nil, _IOLBF, 0)
func log(_ s: String) {
    let t = String(format: "%.3f", Date().timeIntervalSince1970)
    print("[\(t)] \(s)")
}

// --- HID 層 ---
let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
let match: [String: Any] = [kIOHIDDeviceUsagePageKey: kHIDPage_GenericDesktop, kIOHIDDeviceUsageKey: kHIDUsage_GD_Mouse]
IOHIDManagerSetDeviceMatching(manager, match as CFDictionary)
IOHIDManagerRegisterInputValueCallback(manager, { _, _, _, value in
    let el = IOHIDValueGetElement(value)
    guard IOHIDElementGetUsagePage(el) == UInt32(kHIDPage_Button) else { return }
    let dev = IOHIDElementGetDevice(el)
    let name = IOHIDDeviceGetProperty(dev, kIOHIDProductKey as CFString) as? String ?? "?"
    let usage = IOHIDElementGetUsage(el)
    let v = IOHIDValueGetIntegerValue(value)
    log("HID  device=\(name) button=\(usage) \(v != 0 ? "押した" : "離した")")
}, nil)
IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
let r = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
log("HID open result=\(r) (0=成功。失敗なら『入力監視』の許可が必要)")
if let devs = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> {
    for d in devs { log("HID 対象デバイス: \(IOHIDDeviceGetProperty(d, kIOHIDProductKey as CFString) as? String ?? "?")") }
}

// --- CGEvent 層 ---
let mask: CGEventMask = (1 << CGEventType.leftMouseDown.rawValue) | (1 << CGEventType.rightMouseDown.rawValue)
    | (1 << CGEventType.otherMouseDown.rawValue) | (1 << CGEventType.otherMouseUp.rawValue)
if let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
                               eventsOfInterest: mask, callback: { _, type, ev, _ in
    let b = ev.getIntegerValueField(.mouseEventButtonNumber)
    log("CGEv type=\(type.rawValue) buttonNumber=\(b)（0=左,1=右,2=中,3以上=サイド）")
    return Unmanaged.passUnretained(ev)
}, userInfo: nil) {
    CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
    CGEvent.tapEnable(tap: tap, enable: true)
    log("CGEvent tap 作成成功")
} else {
    log("CGEvent tap 作成失敗")
}
log("\(Int(seconds)) 秒間記録します。マウスのボタンを押してください。")
CFRunLoopRunInMode(.defaultMode, seconds, false)
log("終了")
