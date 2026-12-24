import Foundation

/// 許可の案内画面の文（モードごと）。
public struct PermissionGuide: Equatable, Sendable {
    public var title: String
    public var intro: String
    /// 番号付きの手順
    public var steps: [String]
    /// 「アプリを再起動」についての注意
    public var relaunchNote: String
    public var needsAccessibility: Bool

    public static func forMode(_ mode: RunMode) -> PermissionGuide {
        switch mode {
        case .normal:
            return PermissionGuide(
                title: "マウスボタンを使うための許可をお願いします",
                intro: "このアプリは、マウスのボタンやホイールの動きを受け取って、設定した動作に置きかえます。そのために macOS の 2 つの許可（アクセシビリティ・入力監視）が必要です。インターネットへの通信はしません。",
                steps: [
                    "「システム設定を開く」を押す",
                    "一覧の「MouseMate」をオンにする（一覧に無いときは「＋」から /Applications/MouseMate.app を選ぶ）",
                    "Mac のパスワードや Touch ID を求められたら入力する",
                    "両方に ✓ が付くと、自動で動き始めます",
                ],
                relaunchNote: "入力監視をオンにしたあと「アプリを終了して再度開く」と出たら、そのとおりにするか、下の「アプリを再起動」を押してください。",
                needsAccessibility: true)
        case .trial:
            return PermissionGuide(
                title: "お試しモード：許可をお願いします",
                intro: "お試しモードは、本番と同じ動きを 10 分だけ試します。/Applications には入れず、ログイン時の自動起動にも登録しません。そのために macOS の 2 つの許可（アクセシビリティ・入力監視）が必要です。インターネットへの通信はしません。",
                steps: [
                    "「システム設定を開く」を押す",
                    "一覧の「MouseMate（お試し）」（「MouseMateTrial」と出ることもあります）をオンにする。本番の「MouseMate」ではありません",
                    "一覧に無いときは「＋」から、リポジトリの build フォルダの MouseMateTrial.app（build/MouseMateTrial.app）を選ぶ",
                    "Mac のパスワードや Touch ID を求められたら入力する",
                    "両方に ✓ が付くと、自動で動き始めます",
                ],
                relaunchNote: "入力監視をオンにしたあと「アプリを終了して再度開く」と出たら、「あとで」を選んで、下の「アプリを再起動」を押してください。「アプリを再起動」ならお試しモードのまま続き、残り時間は 10 分に戻って最初からになります。macOS の「終了して再度開く」で開き直すと、安全のため観察モード（何も変更しない）になります。そのときは観察をやめて、試す/2_お試しモード.command を開いてください。試し終わったら 試す/3_片付け.command で許可を消せます。",
                needsAccessibility: true)
        case .observe:
            return PermissionGuide(
                title: "観察モード：入力監視の許可をお願いします",
                intro: "観察モードは、マウスの操作を読むだけで、何も変更しません。必要な許可は「入力監視」だけです（キーを送るための「アクセシビリティ」は求めません）。インターネットへの通信はしません。",
                steps: [
                    "「システム設定を開く」を押す",
                    "「入力監視」の一覧の「MouseMate（お試し）」（「MouseMateTrial」と出ることもあります）をオンにする",
                    "一覧に無いときは「＋」から、リポジトリの build フォルダの MouseMateTrial.app（build/MouseMateTrial.app）を選ぶ",
                    "Mac のパスワードや Touch ID を求められたら入力する",
                ],
                relaunchNote: "入力監視をオンにしたあと「アプリを終了して再度開く」と出たら、そのとおりにするか、下の「アプリを再起動」を押してください。どちらでも観察モードのまま開き直します。試し終わったら 試す/3_片付け.command で許可を消せます。",
                needsAccessibility: false)
        }
    }

    /// 「① …\n② …」の形
    public var numberedSteps: String {
        let marks = ["①", "②", "③", "④", "⑤", "⑥"]
        return steps.enumerated().map { "\(marks[min($0.offset, marks.count - 1)]) \($0.element)" }.joined(separator: "\n")
    }
}
