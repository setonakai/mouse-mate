import Foundation

/// event は起動からの秒数。received は通知がメインスレッドに届いた時刻。
public struct InputStamp {
    public let event: TimeInterval?
    public let device: UInt?
    let eventNS: Int64?
    let receivedNS: Int64

    // 開始時刻と時間幅を別々に丸めてから加算する。範囲外の入力は時刻不明扱い。
    public static func nanoseconds(_ seconds: TimeInterval) -> Int64? {
        guard seconds >= 0, seconds < 4e9 else { return nil }
        return Int64((seconds * 1e9).rounded())
    }

    public init(event: TimeInterval? = nil, device: UInt? = nil,
                received: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        self.eventNS = event.flatMap(Self.nanoseconds)
        self.event = eventNS == nil ? nil : event
        self.device = device
        self.receivedNS = Self.nanoseconds(received) ?? 0
    }

    func matches(_ other: Self) -> Bool {
        device == nil || other.device == nil || device == other.device
    }
}

struct PressInterval {
    static let graceNS: Int64 = 20_000_000
    static let grace = Double(graceNS) / 1e9
    let start: InputStamp
    var end: InputStamp?
    var holdDeadline: Int64?

    // 押下中と解除後に分かれて届いた移動量も、同じ押下内で合算する。
    final class Motion {
        private var x = 0.0
        private var y = 0.0
        func crosses(_ dx: Double, _ dy: Double, threshold: Double) -> Bool {
            x += dx
            y += dy
            return max(abs(x), abs(y)) >= threshold
        }
    }
    let motion = Motion()

    func contains(_ wheel: InputStamp) -> Bool {
        guard start.matches(wheel) else { return false }
        if let t = wheel.eventNS, let down = start.eventNS {
            if t < down { return false }
            if let holdDeadline, t > holdDeadline { return false }
            if let up = end?.eventNS { return t <= up }
            if end == nil { return true }
        }
        guard wheel.receivedNS >= start.receivedNS - Self.graceNS else { return false }
        return end.map { wheel.receivedNS <= $0.receivedNS + Self.graceNS } ?? true
    }
}

public enum WheelSource {
    public static func device(at time: Double, samples wheels: [(time: Double, device: UInt)]) -> UInt? {
        guard let target = InputStamp.nanoseconds(time) else { return nil }
        let matches = Set(wheels.compactMap { sample -> UInt? in
            guard let t = InputStamp.nanoseconds(sample.time), abs(t - target) <= 2_000_000 else { return nil }
            return sample.device
        })
        return matches.count == 1 ? matches.first : nil
    }
}
