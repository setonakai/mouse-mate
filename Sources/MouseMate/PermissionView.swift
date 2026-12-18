import SwiftUI

/// 許可が足りないときに出す案内（日本語）。
struct PermissionView: View {
    @ObservedObject var state: AppState
    let relaunch: () -> Void
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("マウスボタンを使うための許可をお願いします").font(.title2).bold()
            Text("このアプリは、マウスのボタンやホイールの動きを受け取って、設定した動作に置きかえます。そのために macOS の 2 つの許可が必要です。インターネットへの通信はしません。")
                .fixedSize(horizontal: false, vertical: true)

            GroupBox {
                VStack(alignment: .leading, spacing: 12) {
if AppState.mode.needsAccessibility {
                                        PermissionRow(title: "1. アクセシビリティ", granted: state.accessibilityGranted,
                                  purpose: "ボタンの元の動きを止める・キーを押したことにする・スクロールを書き換えるために使います。",
                                  open: {
                                      Permissions.requestAccessibility()
                                      Permissions.openAccessibilitySettings()
                                  })
                    Divider()
                    }
                    PermissionRow(title: "2. 入力監視", granted: state.inputMonitoringGranted,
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
                Text("①「システム設定を開く」を押す\n② 一覧の「MouseMate」をオンにする（一覧に無いときは「＋」から /Applications/MouseMate.app を選ぶ）\n③ Mac のパスワードや Touch ID を求められたら入力する\n④ 両方に ✓ が付くと、自動で動き始めます")
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                Text("入力監視をオンにしたあと「アプリを終了して再度開く」と出たら、そのとおりにするか、下の「アプリを再起動」を押してください。")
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
