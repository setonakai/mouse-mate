import AppKit
import ApplicationServices
import IOKit.hid

/// macOS の許可（アクセシビリティ・入力監視）の確認と、設定画面を開く処理。
enum Permissions {
    /// アクセシビリティ: マウスのイベントを書き換えたり、キーを押したことにするために必要。
    static var accessibility: Bool { AXIsProcessTrusted() }

    /// 入力監視: マウスのボタン信号（サイドボタンを含む）を直接受け取るために必要。
    static var inputMonitoring: Bool {
        IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted
    }

    static var allGranted: Bool { accessibility && inputMonitoring }

    /// macOS の確認ダイアログを出してもらう（一覧にこのアプリを載せるため）。
    static func requestAccessibility() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    static func requestInputMonitoring() {
        _ = IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
    }

    static func openAccessibilitySettings() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
    }

    static func openInputMonitoringSettings() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")
    }

    private static func open(_ s: String) {
        if let url = URL(string: s) { NSWorkspace.shared.open(url) }
    }

    /// 同じ機能を持つほかのアプリが動いていると、ボタンが二重に動くことがある。
    static var conflictingAppRunning: String? {
        let names = ["Mac Mouse Fix", "SteerMouse", "BetterTouchTool", "USB Overdrive", "LinearMouse"]
        for app in NSWorkspace.shared.runningApplications {
            guard let n = app.localizedName else { continue }
            if let hit = names.first(where: { n.hasPrefix($0) }) { return hit }
        }
        return nil
    }
}
