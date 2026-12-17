import AppKit
import QuartzCore

/// Drives one value with a critically tuned spring on the display's refresh (120 Hz on ProMotion).
/// Unlike a SwiftUI animation, the current value and velocity are always known, so a gesture can
/// grab the value mid-flight and the next animation keeps its momentum.
@MainActor
final class SpringAnimator: NSObject {
    private(set) var value: CGFloat
    private(set) var velocity: CGFloat = 0
    private(set) var target: CGFloat
    var isAnimating: Bool { link != nil }

    /// Settling threshold, in the value's own units.
    var epsilon: CGFloat

    private var response: CGFloat = 0.4
    private var dampingRatio: CGFloat = 0.9
    private var link: CADisplayLink?
    private var simTime: CFTimeInterval = 0
    private var completion: (() -> Void)?
    private let onChange: (CGFloat) -> Void

    init(value: CGFloat, epsilon: CGFloat = 0.0005, onChange: @escaping (CGFloat) -> Void) {
        self.value = value
        self.target = value
        self.epsilon = epsilon
        self.onChange = onChange
    }

    /// Jumps to a value with no motion.
    func set(_ newValue: CGFloat) {
        stop()
        value = newValue
        target = newValue
        velocity = 0
        onChange(newValue)
    }

    func animate(to newTarget: CGFloat,
                 velocity initialVelocity: CGFloat? = nil,
                 response: CGFloat = 0.4,
                 damping: CGFloat = 0.9,
                 completion: (() -> Void)? = nil) {
        // A new target replaces the old animation; its completion no longer applies.
        self.completion = nil
        target = newTarget
        if let initialVelocity { velocity = initialVelocity }
        self.response = max(response, 0.05)
        self.dampingRatio = damping
        self.completion = completion
        if abs(value - target) < epsilon && abs(velocity) < epsilon * 10 {
            finish()
            return
        }
        startLink()
    }

    func stop() {
        link?.invalidate()
        link = nil
        completion = nil
    }

    private func startLink() {
        guard link == nil else { return }
        let screen = NSScreen.main ?? NSScreen.screens.first
        guard let link = screen?.displayLink(target: self, selector: #selector(tick(_:))) else {
            value = target
            velocity = 0
            onChange(value)
            finish()
            return
        }
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        simTime = 0
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func tick(_ link: CADisplayLink) {
        let goal = link.targetTimestamp
        if simTime == 0 { simTime = link.timestamp }
        var remaining = min(goal - simTime, 1.0 / 24.0)
        simTime = goal
        let omega = 2 * CGFloat.pi / response
        let k = omega * omega
        let c = 2 * dampingRatio * omega
        let h: CGFloat = 1.0 / 960.0
        while remaining > 0 {
            let step = min(h, CGFloat(remaining))
            let accel = -k * (value - target) - c * velocity
            velocity += accel * step
            value += velocity * step
            remaining -= CFTimeInterval(step)
        }
        if abs(value - target) < epsilon && abs(velocity) < epsilon * 10 {
            value = target
            velocity = 0
            onChange(value)
            finish()
            return
        }
        onChange(value)
    }

    private func finish() {
        link?.invalidate()
        link = nil
        let done = completion
        completion = nil
        done?()
    }
}
