import AppKit
import MouseCore
import SwiftUI

/// 「記録」を押したあとにキーを押すと、そのショートカットを登録する部品。
struct ShortcutRecorder: View {
    @Binding var shortcut: Shortcut?
    // @State は新しい SDK ではマクロになり、Xcode なしのビルドで使えないため、小さなクラスで状態を持つ。
    @StateObject private var model = RecorderModel()
    private var recording: Bool { model.recording }

    var body: some View {
        HStack(spacing: 8) {
            Text(recording ? "キーを押してください…（esc でやめる）" : (shortcut?.displayString ?? "未登録"))
                .font(.system(.body, design: .rounded))
                .lineLimit(1)
                .frame(minWidth: 120, maxWidth: 260, alignment: .leading)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 6).fill(recording ? Color.accentColor.opacity(0.15) : Color.secondary.opacity(0.1)))
            Button(recording ? "やめる" : "記録") {
                recording ? stop() : start()
            }
            .fixedSize()
            if shortcut != nil && !recording {
                Button("消す") { shortcut = nil }
                    .fixedSize()
            }
        }
        .onDisappear { stop() }
    }

    private func start() {
        model.recording = true
        model.monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { event in
            let mods = ModifierSet(flags: UInt64(event.modifierFlags.intersection(.deviceIndependentFlagsMask).rawValue))
            if event.keyCode == 53 && mods.isEmpty { // esc
                stop()
                return nil
            }
            shortcut = Shortcut(keyCode: event.keyCode, modifiers: mods, keyLabel: Self.label(for: event))
            stop()
            return nil
        }
    }

    private func stop() {
        model.recording = false
        if let m = model.monitor { NSEvent.removeMonitor(m) }
        model.monitor = nil
    }

    static func label(for event: NSEvent) -> String {
        if let special = specialKeys[event.keyCode] { return special }
        let chars = event.charactersIgnoringModifiers ?? ""
        return chars.isEmpty ? "キー\(event.keyCode)" : chars.uppercased()
    }

    private static let specialKeys: [UInt16: String] = [
        36: "↩", 48: "⇥", 49: "スペース", 51: "⌫", 117: "⌦", 53: "esc",
        123: "←", 124: "→", 125: "↓", 126: "↑",
        115: "Home", 119: "End", 116: "PageUp", 121: "PageDown",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6",
        98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12",
        105: "F13", 107: "F14", 113: "F15", 106: "F16", 64: "F17", 79: "F18", 80: "F19", 90: "F20",
    ]
}

final class RecorderModel: ObservableObject {
    @Published var recording = false
    var monitor: Any?
}
