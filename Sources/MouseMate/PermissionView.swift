import MouseCore
import SwiftUI

/// 許可が足りないときに出す案内（日本語）。
struct PermissionView: View {
    @ObservedObject var state: AppState
    let relaunch: () -> Void
    let close: () -> Void

    /// 文はモードごと（本番・お試し・観察）に MouseCore の PermissionGuide で決める
    private let guide = PermissionGuide.forMode(AppState.mode)

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(guide.title).font(.title2).bold()
            Text(guide.intro)
                .fixedSize(horizontal: false, vertical: true)

            GroupBox {
                VStack(alignment: .leading, spacing: 12) {
                    if guide.needsAccessibility {
                    PermissionRow(title: "1. アクセシビリティ", granted: state.accessibilityGranted,
                                  purpose: "ボタンの元の動きを止める・キーを押したことにする・スクロールを書き換えるために使います。",
                                  open: {
                                      Permissions.requestAccessibility()
                                      Permissions.openAccessibilitySettings()
                                  })
                    Divider()
                    }
                    PermissionRow(title: guide.needsAccessibility ? "2. 入力監視" : "入力監視", granted: state.inputMonitoringGranted,
                                  purpose: "サイドボタンなど、マウスのボタンの信号を受け取るために使います。",
                                  open: {
                                      Permissions.requestInputMonitoring()
                                      Permissions.openInputMonitoringSettings()
                                  })
                }
                .padding(6)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("やり方").bold()
                Text(guide.numberedSteps)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                Text(guide.relaunchNote)
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Button("アプリを再起動", action: relaunch)
                Spacer()
                Button(state.requiredPermissionsGranted ? "閉じる" : "あとで") { close() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 560)
    }
}
