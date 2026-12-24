import Foundation

/// 許可の状態から、イベント処理をどう動かす・止めるかを決める。
public enum EngineCommand: Equatable, Sendable {
    /// 押しっぱなしのキーやタイマーを全部片付ける
    case releaseAll
    case stopHID
    case stopTap
    case startTap
    case startHID
}

public enum PermissionPolicy {
    /// メインスレッドで、開始成功後、最初のHID通知を許す前にだけ旧経路を片付ける。
    @discardableResult
    public static func activateHID(opened: Bool, releaseFallback: () -> Void, activate: () -> Void) -> Bool {
        guard opened else { return false }
        releaseFallback()
        activate()
        return true
    }

    /// - アクセシビリティが無い: 何もできないので、全部離してから両方止める。
    /// - 入力監視だけ無い: 全部離して HID を止める（ボタンは通常のイベントから受け取る方式に切り替わる）。
    /// - 許可がある: 止まっているものを動かす。
    public static func commands(accessibility: Bool, inputMonitoring: Bool,
                                tapRunning: Bool, hidRunning: Bool) -> [EngineCommand] {
        var out: [EngineCommand] = []
        if !accessibility {
            if tapRunning || hidRunning { out.append(.releaseAll) }
            if hidRunning { out.append(.stopHID) }
            if tapRunning { out.append(.stopTap) }
            return out
        }
        if !inputMonitoring && hidRunning {
            out.append(.releaseAll)
            out.append(.stopHID)
        }
        if !tapRunning { out.append(.startTap) }
        if inputMonitoring && !hidRunning { out.append(.startHID) }
        return out
    }
}

/// キーボード配列に依存せずに「[」「+」などの文字を打つキーを探す。
public struct KeyStroke: Equatable, Sendable {
    public var keyCode: UInt16
    public var shift: Bool
    public init(keyCode: UInt16, shift: Bool) { self.keyCode = keyCode; self.shift = shift }
}

public enum KeyResolver {
    /// テンキーのキー番号（テンキーの + などは選ばない）
    static let keypadCodes: Set<UInt16> = [65, 67, 69, 71, 75, 76, 78, 81, 82, 83, 84, 85, 86, 87, 88, 89, 91, 92]

    /// - Parameters:
    ///   - candidates: 探す文字と、⇧ 付きを許すか。前にあるものほど優先。
    ///   - table: キー番号 → (そのまま押した文字, ⇧ を押した文字)。今のキーボード配列から作る。
    public static func find(_ candidates: [(character: String, allowShift: Bool)],
                            in table: [UInt16: (plain: String, shifted: String)]) -> KeyStroke? {
        let codes = table.keys.filter { !keypadCodes.contains($0) }.sorted()
        for c in candidates {
            if let code = codes.first(where: { table[$0]?.plain == c.character }) {
                return KeyStroke(keyCode: code, shift: false)
            }
            if c.allowShift, let code = codes.first(where: { table[$0]?.shifted == c.character }) {
                return KeyStroke(keyCode: code, shift: true)
            }
        }
        return nil
    }

    public static let backCandidates: [(character: String, allowShift: Bool)] = [("[", true)]
    public static let forwardCandidates: [(character: String, allowShift: Bool)] = [("]", true)]
    /// 拡大: 「+」がそのまま打てればそれ、無ければ「=」（米国配列の ⌘=）、それも無ければ ⇧ 付きの「+」（日本語配列の ⌘⇧;）
    public static let zoomInCandidates: [(character: String, allowShift: Bool)] = [("+", false), ("=", false), ("+", true)]
    public static let zoomOutCandidates: [(character: String, allowShift: Bool)] = [("-", true)]
}
