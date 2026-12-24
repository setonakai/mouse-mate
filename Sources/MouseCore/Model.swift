import Foundation

/// 修飾キー（⌘・⌥・⌃・⇧）。値は CGEventFlags のビットと同じ。
public struct ModifierSet: OptionSet, Codable, Hashable, Sendable {
    public let rawValue: UInt64
    public init(rawValue: UInt64) { self.rawValue = rawValue }

    public static let shift = ModifierSet(rawValue: 0x0002_0000)    // maskShift
    public static let control = ModifierSet(rawValue: 0x0004_0000)  // maskControl
    public static let option = ModifierSet(rawValue: 0x0008_0000)   // maskAlternate
    public static let command = ModifierSet(rawValue: 0x0010_0000)  // maskCommand

    public static let all: ModifierSet = [.shift, .control, .option, .command]

    /// CGEventFlags などの生の値から、修飾キーの部分だけを取り出す。
    public init(flags: UInt64) { self.init(rawValue: flags & ModifierSet.all.rawValue) }

    /// ⌃⌥⇧⌘ の順で記号にする（macOS の表記の順番）。
    public var symbols: String {
        var s = ""
        if contains(.control) { s += "⌃" }
        if contains(.option) { s += "⌥" }
        if contains(.shift) { s += "⇧" }
        if contains(.command) { s += "⌘" }
        return s
    }
}

/// キーボードショートカット（キーコード＋修飾キー）。
public struct Shortcut: Codable, Hashable, Sendable {
    public var keyCode: UInt16
    public var modifiers: ModifierSet
    /// 画面に出す文字（例: "/"）。記録したときのキーの表示。
    public var keyLabel: String

    public init(keyCode: UInt16, modifiers: ModifierSet, keyLabel: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.keyLabel = keyLabel
    }

    public var displayString: String { modifiers.symbols + keyLabel }
}

/// ボタンやジェスチャーに割り当てる動作の種類。
public enum ActionKind: String, Codable, CaseIterable, Sendable {
    case shortcut
    case back
    case forward
    case missionControl
    case appExpose
    case launchpad
    case showDesktop
    case spaceLeft
    case spaceRight
    case leftClick, rightClick
    case middleClick
    case doNothing

    public var title: String {
        switch self {
        case .shortcut: return "キーボードショートカット"
        case .back: return "戻る"
        case .forward: return "進む"
        case .missionControl: return "Mission Control"
        case .appExpose: return "アプリケーションウインドウ（App Exposé）"
        case .launchpad: return "アプリ一覧（Launchpad / アプリ）"
        case .showDesktop: return "デスクトップを表示"
        case .spaceLeft: return "左のデスクトップへ"
        case .spaceRight: return "右のデスクトップへ"
        case .leftClick: return "左クリック"
        case .rightClick: return "右クリック"
        case .middleClick: return "中クリック"
        case .doNothing: return "何もしない"
        }
    }
}

/// 割り当てる動作 1 つ分。
public struct ActionConfig: Codable, Hashable, Sendable {
    public var kind: ActionKind
    public var shortcut: Shortcut?
    /// true のとき「ボタンを押している間、キーを押し続ける」。false なら「1回押す」。
    /// クリックに割り当てたショートカットでだけ意味を持つ。
    public var holdWhilePressed: Bool

    public init(kind: ActionKind, shortcut: Shortcut? = nil, holdWhilePressed: Bool = false) {
        self.kind = kind
        self.shortcut = shortcut
        self.holdWhilePressed = holdWhilePressed
    }

    /// 実際に何かをする設定になっているか（ショートカット未登録のショートカットは無効扱い）。
    public var isUsable: Bool {
        kind != .shortcut || shortcut != nil
    }

    public var isHoldShortcut: Bool {
        kind == .shortcut && holdWhilePressed && shortcut != nil
    }
}

/// 動作のきっかけ。
public enum Trigger: String, Codable, CaseIterable, CodingKeyRepresentable, Sendable {
    case click
    case doubleClick
    case tripleClick, doubleHold, tripleHold
    case longPress
    case dragUp
    case dragDown
    case dragLeft
    case dragRight

    public var title: String {
        switch self {
        case .click: return "クリック"
        case .doubleClick: return "ダブルクリック"
        case .tripleClick: return "トリプルクリック"
        case .doubleHold: return "2回目を長押し"
        case .tripleHold: return "3回目を長押し"
        case .longPress: return "長押し"
        case .dragUp: return "押したまま上へ動かす"
        case .dragDown: return "押したまま下へ動かす"
        case .dragLeft: return "押したまま左へ動かす"
        case .dragRight: return "押したまま右へ動かす"
        }
    }

    public var isGesture: Bool {
        switch self {
        case .dragUp, .dragDown, .dragLeft, .dragRight: return true
        default: return false
        }
    }
}

public enum WheelAction: String, Codable, CaseIterable, Sendable {
    case horizontal, zoom, fast, precise, spaces, desktop

    public var title: String {
        switch self {
        case .horizontal: return "横スクロール"
        case .zoom: return "ズーム（⌘＋／−）"
        case .fast: return "高速スクロール"
        case .precise: return "低速スクロール"
        case .spaces: return "左右のスペース（1回）"
        case .desktop: return "上でデスクトップ・下でアプリ一覧（1回）"
        }
    }
}

public enum DragAction: String, Codable, CaseIterable, Sendable {
    case scroll, spaces

    public var title: String {
        switch self {
        case .scroll: return "連続スクロール（縦・横）"
        case .spaces: return "左右でスペース・上でMission Control・下でApp Exposé（1回）"
        }
    }
}

/// ボタン 1 つ分の設定。buttonNumber は 1=左, 2=右, 3=中（ホイール押し込み）, 4 以上=サイドなど。
public struct ButtonConfig: Codable, Hashable, Identifiable, Sendable {
    public var buttonNumber: Int
    public var actions: [Trigger: ActionConfig]
    public var wheel: WheelAction?
    public var dragMode: DragAction?

    /// キーを消しても押し方は保存する。実行可能かどうかは holdAction で判定する。
    public var usesHoldMode: Bool {
        guard let click = actions[.click] else { return false }
        return click.kind == .shortcut && click.holdWhilePressed
    }

    public func canAdd(_ trigger: Trigger) -> Bool {
        !usesHoldMode && actions[trigger] == nil && (!trigger.isGesture || dragMode == nil)
    }

    @discardableResult
    public mutating func move(_ source: Trigger, to target: Trigger) -> Bool {
        guard canAdd(target), var action = actions[source] else { return false }
        action.holdWhilePressed = false
        actions[source] = nil
        actions[target] = action
        return true
    }

    /// 旧版で保持の背後に保存された条件は、キーの再記録では有効化しない。
    public mutating func updateAction(_ value: ActionConfig?, for trigger: Trigger) {
        var next = value
        let existingHold = trigger == .click && usesHoldMode
        if trigger != .click || next?.kind != .shortcut ||
            (!canHold && !existingHold) {
            next?.holdWhilePressed = false
        }
        actions[trigger] = next
    }

    public var canHold: Bool {
        wheel == nil && dragMode == nil && actions.keys.allSatisfy { $0 == .click }
    }

    public var id: Int { buttonNumber }

    public init(buttonNumber: Int, actions: [Trigger: ActionConfig] = [:]) {
        self.buttonNumber = buttonNumber
        self.actions = actions
    }

    public func action(for trigger: Trigger) -> ActionConfig? {
        guard let a = actions[trigger], a.isUsable else { return nil }
        return a
    }

    /// クリックが「押している間キーを押し続ける」設定か。この場合ほかのきっかけは使わない。
    public var holdAction: ActionConfig? {
        guard let a = action(for: .click), a.isHoldShortcut else { return nil }
        return a
    }

    /// 何か 1 つでも割り当てがあるか。無ければこのボタンには一切手を出さない（今までどおり動く）。
    public var hasAnyAction: Bool {
        // 空欄の間は旧設定の他条件を休止したまま、元の入力を通す。
        if usesHoldMode { return holdAction != nil }
        return wheel != nil || dragMode != nil || Trigger.allCases.contains { action(for: $0) != nil }
    }

    public var hasGestures: Bool {
        Trigger.allCases.contains { $0.isGesture && action(for: $0) != nil }
    }

    public static func displayName(for number: Int) -> String {
        switch number {
        case 1: return "左ボタン"
        case 2: return "右ボタン"
        case 3: return "中ボタン（ホイール押し込み）"
        case 4: return "ボタン4（サイドボタン 手前）"
        case 5: return "ボタン5（サイドボタン 奥）"
        default: return "ボタン\(number)"
        }
    }
}

/// 修飾キー＋スクロールでできること。
public enum ScrollModifierFeature: String, Codable, CaseIterable, Sendable {
    case zoom
    case horizontal

    public var title: String {
        switch self {
        case .zoom: return "拡大・縮小"
        case .horizontal: return "横スクロール"
        }
    }
}

/// スクロールの設定（マウスのホイールだけに効く。トラックパッドには効かない）。
public struct ScrollConfig: Codable, Hashable, Sendable {
    public var smoothEnabled: Bool = false
    /// 速さ（1.0 が標準）。0.3〜3.0。
    public var speed: Double = 1.0
    /// なめらかさ（0 = すぐ止まる, 1 = 長くすべる）。0〜1。
    public var smoothness: Double = 0.5
    /// マウスだけスクロールの向きを逆にする。
    public var reverseVertical: Bool = false
    public var reverseHorizontal: Bool = false

    public var zoomEnabled: Bool = false
    public var zoomModifier: ModifierSet = .command
    public var horizontalEnabled: Bool = false
    public var horizontalModifier: ModifierSet = .shift

    public init() {}
}

/// アプリ全体の設定。
public struct AppConfig: Codable, Hashable, Sendable {
    public var enabled: Bool = true
    public var buttons: [ButtonConfig] = [
        ButtonConfig(buttonNumber: 3),
        ButtonConfig(buttonNumber: 4),
        ButtonConfig(buttonNumber: 5),
    ]
    public var scroll = ScrollConfig()
    /// 長押しと判定するまでの秒数。
    public var longPressDuration: Double = 0.45
    /// ジェスチャーと判定する移動量（ポイント）。
    public var gestureThreshold: Double = 40
    /// 「押している間キーを押し続ける」の安全装置。これより長く押し続けたら自動でキーを離す（秒）。
    public var maxHoldDuration: Double = 60

    public init() {}

    public func button(_ number: Int) -> ButtonConfig? {
        buttons.first { $0.buttonNumber == number }
    }

    // 将来項目が増えても古い設定ファイルを読めるよう、無い項目は初期値にする。
    enum CodingKeys: String, CodingKey { case enabled, buttons, scroll, longPressDuration, gestureThreshold, maxHoldDuration }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppConfig()
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? d.enabled
        buttons = try c.decodeIfPresent([ButtonConfig].self, forKey: .buttons) ?? d.buttons
        scroll = try c.decodeIfPresent(ScrollConfig.self, forKey: .scroll) ?? d.scroll
        longPressDuration = try c.decodeIfPresent(Double.self, forKey: .longPressDuration) ?? d.longPressDuration
        gestureThreshold = try c.decodeIfPresent(Double.self, forKey: .gestureThreshold) ?? d.gestureThreshold
        maxHoldDuration = try c.decodeIfPresent(Double.self, forKey: .maxHoldDuration) ?? d.maxHoldDuration
    }
}

extension ScrollConfig {
    enum CodingKeys: String, CodingKey {
        case smoothEnabled, speed, smoothness, reverseVertical, reverseHorizontal
        case zoomEnabled, zoomModifier, horizontalEnabled, horizontalModifier
    }

    public init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        smoothEnabled = try c.decodeIfPresent(Bool.self, forKey: .smoothEnabled) ?? smoothEnabled
        speed = try c.decodeIfPresent(Double.self, forKey: .speed) ?? speed
        smoothness = try c.decodeIfPresent(Double.self, forKey: .smoothness) ?? smoothness
        reverseVertical = try c.decodeIfPresent(Bool.self, forKey: .reverseVertical) ?? reverseVertical
        reverseHorizontal = try c.decodeIfPresent(Bool.self, forKey: .reverseHorizontal) ?? reverseHorizontal
        zoomEnabled = try c.decodeIfPresent(Bool.self, forKey: .zoomEnabled) ?? zoomEnabled
        zoomModifier = try c.decodeIfPresent(ModifierSet.self, forKey: .zoomModifier) ?? zoomModifier
        horizontalEnabled = try c.decodeIfPresent(Bool.self, forKey: .horizontalEnabled) ?? horizontalEnabled
        horizontalModifier = try c.decodeIfPresent(ModifierSet.self, forKey: .horizontalModifier) ?? horizontalModifier
    }
}
