import Foundation

/// アプリの動かし方。
public enum RunMode: String, Sendable {
    /// 本番（/Applications に入れて使う）
    case normal
    /// 観察モード: 何も変えず、「本番なら何をするか」を表示するだけ
    case observe
    /// お試しモード: 本番と同じ動きを短時間だけ。自動起動の登録はしない
    case trial

    /// お試し用アプリ（build/MouseMateTrial.app）の ID。scripts/build-app.sh が付ける。
    public static let trialBundleIdentifier = "io.github.setonakai.MouseMate.trial"

    public static func isTrialBundle(_ bundleIdentifier: String?) -> Bool {
        (bundleIdentifier ?? "").hasSuffix(".trial")
    }

    /// 起動したアプリと引数から、動かし方を決める。
    /// お試し用アプリは、--trial とはっきり指定されたときだけお試しモードになり、それ以外は必ず観察モード（何も変更しない）。
    /// Finder から直接開いたときや、macOS の「終了して開き直す」では引数が渡らないため、安全な側に倒す。
    public static func resolve(arguments: [String], bundleIdentifier: String?) -> RunMode {
        let requested = from(arguments: arguments)
        if requested == .normal && isTrialBundle(bundleIdentifier) { return .observe }
        return requested
    }

    /// 引数だけを見た指定（指定なしは .normal）。アプリの動かし方は resolve で決めること。
    static func from(arguments: [String]) -> RunMode {
        if arguments.contains("--observe") { return .observe }
        if arguments.contains("--trial") { return .trial }
        return .normal
    }

    public var launchArguments: [String] {
        switch self {
        case .normal: return []
        case .observe: return ["--observe"]
        case .trial: return ["--trial"]
        }
    }

    /// ログイン時の自動起動に登録してよいか（本番だけ）
    public var mayRegisterLoginItem: Bool { self == .normal }
    /// キーを送る・イベントを止める・書き換えるか（観察モードではしない）
    public var mayChangeEvents: Bool { self != .observe }
    /// アクセシビリティの許可が必要か（観察モードは読むだけなので不要）
    public var needsAccessibility: Bool { self != .observe }

    /// お試しモードで自動終了するまでの時間（秒）
    public static let trialDuration: TimeInterval = 10 * 60

    public var title: String {
        switch self {
        case .normal: return "MouseMate"
        case .observe: return "MouseMate 観察モード"
        case .trial: return "MouseMate お試しモード"
        }
    }
}

/// お試しモードの残り時間の表示。
public enum TrialCountdown {
    public static func label(remaining: TimeInterval) -> String {
        let r = max(0, remaining)
        if r >= 60 {
            return "お試し中・残り \(Int((r / 60).rounded(.up))) 分"
        }
        return "お試し中・残り \(Int(r.rounded(.up))) 秒"
    }
}

/// 観察モードで「本番なら何をするか」を日本語にする。
public enum ObservationText {
    public static func describe(action: ActionConfig) -> String {
        switch action.kind {
        case .shortcut:
            let s = action.shortcut?.displayString ?? "（未登録のショートカット）"
            return action.holdWhilePressed ? "\(s) を押し続ける" : "\(s) を1回押す"
        case .doNothing:
            return "何もしない（元のボタンの動きも止める）"
        default:
            return action.kind.title
        }
    }

    /// ボタンの判定結果 1 つを文にする。タイマーなど利用者に関係ないものは nil。
    public static func describe(effect: ButtonEffect, button: ButtonConfig) -> String? {
        let name = ButtonConfig.displayName(for: button.buttonNumber)
        switch effect {
        case .perform(let trigger):
            guard let a = button.action(for: trigger) else { return nil }
            var tapAction = a
            tapAction.holdWhilePressed = false
            return "\(name)を\(trigger.title) → \(describe(action: tapAction))"
        case .holdBegin:
            let s = button.holdAction?.shortcut?.displayString ?? "キー"
            return "\(name)を押した → \(s) を押し続ける（離すまで）"
        case .holdEnd:
            let s = button.holdAction?.shortcut?.displayString ?? "キー"
            return "\(name)を離した（または安全装置）→ \(s) を離す"
        case .passthroughClick:
            return "\(name)をクリック → 割り当てが無いので、元のクリックをそのまま送る"
        case .scheduleTimer, .cancelTimer:
            return nil
        }
    }

    public static func unassigned(button number: Int) -> String {
        "\(ButtonConfig.displayName(for: number))を押した → 割り当てなし（今までどおり）"
    }

    public static func describe(scroll: ScrollDecision) -> String? {
        switch scroll {
        case .pass:
            return nil
        case .modify(let v, let h):
            return "ホイール → 向きを変えて送る（縦 \(fmt(v))・横 \(fmt(h))）"
        case .smooth(let v, let h):
            return "ホイール → なめらかスクロール（縦 \(fmt(v))・横 \(fmt(h))）"
        case .zoom(let d):
            return d > 0 ? "修飾キー＋ホイール → 拡大（⌘+）" : "修飾キー＋ホイール → 縮小（⌘-）"
        }
    }

    private static func fmt(_ x: Double) -> String {
        x == x.rounded() ? String(Int(x)) : String(format: "%.1f", x)
    }
}

/// 非常停止キー ⌃⌥⌘S（Control＋Option＋Command＋S）。
/// macOS の標準ショートカットで ⌃⌥⌘ の 3 つを同時に使うものは、⌃⌥⌘8（色を反転）・⌃⌥⌘,／⌃⌥⌘.（コントラスト）・
/// ⌃⌥⌘＋電源ボタン（全アプリ終了＆システム終了）だけで、S とは重ならない（README に根拠）。
public enum EmergencyStop {
    /// S のキー番号（米国配列・日本語配列で同じ）
    public static let keyCode: UInt16 = 1
    public static let modifiers: ModifierSet = [.control, .option, .command]
    public static let label = "⌃⌥⌘S"
    public static let spokenLabel = "Control＋Option＋Command＋S"

    /// macOS の標準ショートカットのうち ⌃⌥⌘ を使うもののキー番号（8・ピリオド・カンマ）。
    public static let macOSControlOptionCommandKeys: Set<UInt16> = [28, 47, 43]

    /// キーが押されたイベントが非常停止キーか。⌃⌥⌘ の 3 つだけが押されていること（⇧ などが加わったら別のキー）。
    public static func matches(keyCode: UInt16, flags: UInt64, stopKeyCode: UInt16 = EmergencyStop.keyCode) -> Bool {
        keyCode == stopKeyCode && ModifierSet(flags: flags) == modifiers
    }
}
