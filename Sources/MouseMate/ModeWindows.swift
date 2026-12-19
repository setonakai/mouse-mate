import AppKit
import MouseCore
import SwiftUI

/// お試しモードで画面の右上に出す「お試し中・残り○分」の帯。クリックは素通りする。
final class TrialOverlay {
    private let panel: NSPanel
    private let label = NSTextField(labelWithString: "")

    init() {
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 360, height: 34),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.ignoresMouseEvents = true
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]

        let box = NSVisualEffectView(frame: panel.contentRect(forFrameRect: panel.frame))
        box.material = .hudWindow
        box.state = .active
        box.wantsLayer = true
        box.layer?.cornerRadius = 8
        box.layer?.borderWidth = 2
        box.layer?.borderColor = NSColor.systemOrange.cgColor
        label.font = .systemFont(ofSize: 13, weight: .semibold)
        label.textColor = .labelColor
        label.alignment = .center
        label.frame = box.bounds.insetBy(dx: 8, dy: 8)
        label.autoresizingMask = [.width, .height]
        box.addSubview(label)
        panel.contentView = box
    }

    func show(remaining: TimeInterval) {
        label.stringValue = "🧪 MouseMate \(TrialCountdown.label(remaining: remaining))（\(EmergencyStop.label) で止める）"
        if let screen = NSScreen.main {
            let f = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: f.maxX - panel.frame.width - 12, y: f.maxY - panel.frame.height - 8))
        }
        panel.orderFrontRegardless()
    }

    func close() { panel.orderOut(nil) }
}

/// 観察モードの窓: 「本番なら何をするか」を新しい順に表示する。
struct ObservationView: View {
    @ObservedObject var state: AppState
    let stop: () -> Void
    let openSettings: () -> Void

    private static let timeFormat: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("観察モード：何も変更していません").font(.headline)
            Text("マウスのボタンやホイールを操作すると、本番ならどうするかをここに表示します。実際のクリック・キー・スクロールは今までどおりです。")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text("macOS の「終了して再度開く」やアプリの直接起動では、いつもこの観察モードで開きます。本番と同じ動きを試すときだけ、試す/2_お試しモード.command を開いてください。")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if !state.inputMonitoringGranted {
                Label("「入力監視」の許可がまだです。サイドボタンを読むために必要です（キーを送る許可は求めません）。",
                      systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                Button("システム設定を開く（入力監視）") {
                    Permissions.requestInputMonitoring()
                    Permissions.openInputMonitoringSettings()
                }
            }
            Divider()
            if state.observations.isEmpty {
                Text("（まだありません。マウスのボタンを押してみてください）")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(state.observations.enumerated()), id: \.offset) { i, item in
                            HStack(alignment: .top) {
                                Text(Self.timeFormat.string(from: item.time))
                                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                Text(item.text + "（予定）")
                                    .fontWeight(i == 0 ? .semibold : .regular)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            Divider()
            HStack {
                Button("割り当てを変える（設定）", action: openSettings)
                Spacer()
                Button("観察をやめる（終了）", action: stop)
            }
        }
        .padding(14)
        .frame(width: 460, height: 400)
    }
}
