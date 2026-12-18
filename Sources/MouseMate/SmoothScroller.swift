import CoreGraphics
import Foundation
import MouseCore

/// なめらかスクロール: ホイールの 1 段を、細かいピクセル単位のスクロールに分けて少しずつ送る。
final class SmoothScroller {
    private var animator = SmoothScrollAnimator()
    private var timer: DispatchSourceTimer?
    private var flags: CGEventFlags = []
    var smoothness: Double = 0.5

    func add(vertical: Double, horizontal: Double, speed: Double, flags: CGEventFlags) {
        self.flags = flags
        animator.add(vertical: vertical, horizontal: horizontal,
                     at: ProcessInfo.processInfo.systemUptime, speed: speed)
        startTimerIfNeeded()
    }

    func stop() {
        animator.stop()
        timer?.cancel()
        timer = nil
    }

    private func startTimerIfNeeded() {
        guard timer == nil else { return }
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(deadline: .now(), repeating: .nanoseconds(1_000_000_000 / 120), leeway: .microseconds(500))
        t.setEventHandler { [weak self] in self?.frame() }
        timer = t
        t.resume()
    }

    private func frame() {
        if animator.isIdle {
            stop()
            return
        }
        let (v, h) = animator.step(smoothness: smoothness)
        guard v != 0 || h != 0 else { return }
        guard let e = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2,
                              wheel1: Int32(v), wheel2: Int32(h), wheel3: 0) else { return }
        e.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        e.flags = flags
        if let loc = CGEvent(source: nil)?.location { e.location = loc }
        e.markAsOurs()
        e.post(tap: .cghidEventTap)
    }
}
