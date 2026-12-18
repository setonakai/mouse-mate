import Foundation

/// マウスのホイール 1 回分をどう扱うか。
public enum ScrollDecision: Equatable, Sendable {
    /// 何もせずそのまま通す。
    case pass
    /// 値を書き換えて通す（向きの反転・縦横の入れ替え）。行単位の量。
    case modify(vertical: Double, horizontal: Double)
    /// 元のイベントは止めて、なめらかスクロールに回す。行単位の量。
    case smooth(vertical: Double, horizontal: Double)
    /// 元のイベントは止めて、拡大（+1）・縮小（-1）。
    case zoom(Int)
}

public enum ScrollLogic {
    /// - Parameters:
    ///   - vertical/horizontal: ホイールの量（行単位、上・左が正。macOS の値そのまま）
    ///   - flags: そのとき押されている修飾キー
    ///   - isContinuous: トラックパッドなど連続値のデバイスなら true（その場合は何もしない）
    public static func decide(vertical: Double, horizontal: Double, flags: UInt64,
                              isContinuous: Bool, config: ScrollConfig) -> ScrollDecision {
        if isContinuous { return .pass }
        if vertical == 0 && horizontal == 0 { return .pass }

        let mods = ModifierSet(flags: flags)
        if config.zoomEnabled, !config.zoomModifier.isEmpty, mods == config.zoomModifier {
            let amount = vertical != 0 ? vertical : horizontal
            // macOS の値は「上へ回す = 正」。上へ回したら拡大にする。
            return .zoom(amount > 0 ? 1 : -1)
        }
        let (v, h, changed) = transform(vertical: vertical, horizontal: horizontal, flags: flags, config: config)
        if config.smoothEnabled {
            return .smooth(vertical: v, horizontal: h)
        }
        return changed ? .modify(vertical: v, horizontal: h) : .pass
    }
}

extension ScrollLogic {
    /// 向きの反転・縦横の入れ替えだけを行う。値の種類（行・ピクセルなど）を問わず同じ式で使える。
    public static func transform(vertical: Double, horizontal: Double, flags: UInt64,
                                 config: ScrollConfig) -> (vertical: Double, horizontal: Double, changed: Bool) {
        let mods = ModifierSet(flags: flags)
        var v = vertical
        var h = horizontal
        var changed = false
        if config.reverseVertical, v != 0 { v = -v; changed = true }
        if config.reverseHorizontal, h != 0 { h = -h; changed = true }
        if config.horizontalEnabled, !config.horizontalModifier.isEmpty, mods == config.horizontalModifier, h == 0, v != 0 {
            h = v
            v = 0
            changed = true
        }
        return (v, h, changed)
    }
}

/// なめらかスクロールの計算。残りの量を毎フレーム少しずつ出す。
public struct SmoothScrollAnimator: Sendable {
    public var remainingV: Double = 0
    public var remainingH: Double = 0
    private var carryV: Double = 0
    private var carryH: Double = 0
    private var lastTickTime: TimeInterval = 0
    private var streak: Double = 1

    /// 1 行あたりのピクセル数（速さ 1.0 のとき）。
    public static let basePixelsPerLine: Double = 36

    public init() {}

    public var isIdle: Bool { abs(remainingV) < 0.5 && abs(remainingH) < 0.5 }

    /// ホイールが 1 回動いた。素早く続けて回すほど少しずつ加速する。
    public mutating func add(vertical: Double, horizontal: Double, at time: TimeInterval, speed: Double) {
        let gap = time - lastTickTime
        lastTickTime = time
        if gap < 0.08 {
            streak = min(streak + 0.25, 3.0)
        } else {
            streak = 1
        }
        let scale = Self.basePixelsPerLine * speed * streak
        // 向きが変わったら、残っている逆向きの量は捨てる（すぐ反応させるため）。
        if vertical != 0 && remainingV != 0 && (vertical > 0) != (remainingV > 0) { remainingV = 0 }
        if horizontal != 0 && remainingH != 0 && (horizontal > 0) != (remainingH > 0) { remainingH = 0 }
        remainingV += vertical * scale
        remainingH += horizontal * scale
    }

    /// 1 フレーム分（約 1/120 秒）に出すピクセル数を返す。整数ピクセルで返し、端数は次に回す。
    public mutating func step(smoothness: Double) -> (vertical: Int, horizontal: Int) {
        let s = min(max(smoothness, 0), 1)
        let fraction = 0.5 - 0.44 * s   // なめらかさ 0 → 半分ずつ, 1 → 6% ずつ
        func take(_ remaining: inout Double, _ carry: inout Double) -> Int {
            if abs(remaining) < 0.5 {
                remaining = 0
                return 0
            }
            var amount = remaining * fraction
            if abs(amount) < 1 { amount = remaining > 0 ? min(1, remaining) : max(-1, remaining) }
            remaining -= amount
            let total = amount + carry
            let whole = total.rounded(.towardZero)
            carry = total - whole
            return Int(whole)
        }
        let v = take(&remainingV, &carryV)
        let h = take(&remainingH, &carryH)
        return (v, h)
    }

    public mutating func stop() {
        remainingV = 0; remainingH = 0; carryV = 0; carryH = 0
    }
}
