import AppKit
import CoreGraphics
import MouseCore

/// このアプリが自分で作ったイベントの目印。自分のイベントを自分で処理し直さないために使う。
let syntheticEventMarker: Int64 = 0x4D56_4201

extension CGEvent {
    var isSynthesizedByUs: Bool {
        getIntegerValueField(.eventSourceUserData) == syntheticEventMarker
    }

    func markAsOurs() {
        setIntegerValueField(.eventSourceUserData, value: syntheticEventMarker)
    }
}

/// 割り当てた動作を実際に行う。
final class ActionPerformer {
    private let source = CGEventSource(stateID: .hidSystemState)

    // MARK: - 動作

    func perform(_ action: ActionConfig, buttonNumber: Int) {
        switch action.kind {
        case .shortcut:
            if let s = action.shortcut { tap(s) }
        case .back:
            // ⌘[（キー番号は今のキーボード配列から調べる。日本語配列でも正しく動くように）
            tapCommand(KeyboardLayout.stroke(KeyResolver.backCandidates, fallback: KeyStroke(keyCode: 33, shift: false)))
        case .forward:
            tapCommand(KeyboardLayout.stroke(KeyResolver.forwardCandidates, fallback: KeyStroke(keyCode: 30, shift: false)))
        case .missionControl:
            if !dockNotification("com.apple.expose.awake") {
                openSystemApp("Mission Control")
            }
        case .appExpose:
            if !dockNotification("com.apple.expose.front.awake") {
                tap(Shortcut(keyCode: 125, modifiers: .control, keyLabel: "↓"), arrow: true)
            }
        case .launchpad:
            // macOS 26 以降は「アプリ」、それより前は Launchpad。
            if !openSystemApp("Apps"), !dockNotification("com.apple.launchpad.toggle") {
                openSystemApp("Launchpad")
            }
        case .showDesktop:
            dockNotification("com.apple.showdesktop.awake")
        case .spaceLeft:
            tap(Shortcut(keyCode: 123, modifiers: .control, keyLabel: "←"), arrow: true)
        case .spaceRight:
            tap(Shortcut(keyCode: 124, modifiers: .control, keyLabel: "→"), arrow: true)
        case .middleClick:
            click(buttonNumber: 3)
        case .doNothing:
            break
        }
    }

    // MARK: - キー

    /// ⌘ 付きでキーを 1 回押す（戻る・進む用）。⌘ キー自体の押し・離しも送る。
    private func tapCommand(_ k: KeyStroke) {
        var mods: ModifierSet = .command
        if k.shift { mods.insert(.shift) }
        tap(Shortcut(keyCode: k.keyCode, modifiers: mods, keyLabel: ""))
    }

    /// 拡大（+1）・縮小（-1）。利用者が今押している ⌘ などの押し・離しは合成せず、キーに ⌘ の印だけ付けて送る。
    func zoom(_ direction: Int) {
        let k = direction > 0
            ? KeyboardLayout.stroke(KeyResolver.zoomInCandidates, fallback: KeyStroke(keyCode: 24, shift: false))
            : KeyboardLayout.stroke(KeyResolver.zoomOutCandidates, fallback: KeyStroke(keyCode: 27, shift: false))
        var flags: CGEventFlags = .maskCommand
        if k.shift { flags.insert(.maskShift) }
        postKey(k.keyCode, down: true, flags: flags)
        postKey(k.keyCode, down: false, flags: flags)
    }

    /// ショートカットを 1 回押して離す。
    func tap(_ s: Shortcut, arrow: Bool = false) {
        press(s, down: true, arrow: arrow)
        press(s, down: false, arrow: arrow)
    }

    /// ショートカットを押す（down=true）／離す（down=false）。修飾キーも順番どおりに押し・離しする。
    func press(_ s: Shortcut, down: Bool, arrow: Bool = false) {
        let modKeys = Self.modifierKeys.filter { s.modifiers.contains($0.mod) }
        var flags = CGEventFlags(rawValue: s.modifiers.rawValue)
        if arrow || Self.isArrow(s.keyCode) {
            flags.insert(.maskSecondaryFn)
            flags.insert(.maskNumericPad)
        }
        if down {
            var current = CGEventFlags()
            for m in modKeys {
                current.insert(CGEventFlags(rawValue: m.mod.rawValue))
                postKey(m.code, down: true, flags: current, modifierKey: true)
            }
            postKey(s.keyCode, down: true, flags: flags)
        } else {
            postKey(s.keyCode, down: false, flags: flags)
            var current = CGEventFlags(rawValue: s.modifiers.rawValue)
            for m in modKeys.reversed() {
                current.remove(CGEventFlags(rawValue: m.mod.rawValue))
                postKey(m.code, down: false, flags: current, modifierKey: true)
            }
        }
    }

    private static let modifierKeys: [(mod: ModifierSet, code: UInt16)] = [
        (.control, 59), (.option, 58), (.shift, 56), (.command, 55),
    ]

    private static func isArrow(_ code: UInt16) -> Bool { (123...126).contains(code) }

    private func postKey(_ code: UInt16, down: Bool, flags: CGEventFlags, modifierKey: Bool = false) {
        guard let e = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down) else { return }
        if modifierKey { e.type = .flagsChanged }
        e.flags = flags
        e.markAsOurs()
        e.post(tap: .cghidEventTap)
    }

    // MARK: - マウス

    /// 指定したボタン（1=左, 2=右, 3=中, 4…）を 1 回クリックする。
    func click(buttonNumber: Int) {
        post(buttonNumber: buttonNumber, down: true)
        post(buttonNumber: buttonNumber, down: false)
    }

    func post(buttonNumber: Int, down: Bool) {
        let location = CGEvent(source: nil)?.location ?? .zero
        let type: CGEventType
        switch buttonNumber {
        case 1: type = down ? .leftMouseDown : .leftMouseUp
        case 2: type = down ? .rightMouseDown : .rightMouseUp
        default: type = down ? .otherMouseDown : .otherMouseUp
        }
        let button = CGMouseButton(rawValue: UInt32(max(buttonNumber - 1, 0))) ?? .center
        guard let e = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: location, mouseButton: button) else { return }
        e.setIntegerValueField(.mouseEventButtonNumber, value: Int64(buttonNumber - 1))
        e.markAsOurs()
        e.post(tap: .cghidEventTap)
    }

    // MARK: - システムの機能

    private typealias DockNotify = @convention(c) (CFString, Int32) -> Void
    private lazy var dockNotify: DockNotify? = {
        // Dock に「Mission Control を開いて」などを伝える macOS 内部の関数。無い場合はキー操作などで代用する。
        guard let sym = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CoreDockSendNotification") else { return nil }
        return unsafeBitCast(sym, to: DockNotify.self)
    }()

    @discardableResult
    private func dockNotification(_ name: String) -> Bool {
        guard let f = dockNotify else { return false }
        f(name as CFString, 0)
        return true
    }

    @discardableResult
    private func openSystemApp(_ name: String) -> Bool {
        for dir in ["/System/Applications", "/Applications", "/System/Applications/Utilities"] {
            let url = URL(fileURLWithPath: "\(dir)/\(name).app")
            if FileManager.default.fileExists(atPath: url.path) {
                NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
                return true
            }
        }
        return false
    }
}
