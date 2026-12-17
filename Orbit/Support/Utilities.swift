import AppKit

extension CGPoint {
    static func + (l: CGPoint, r: CGPoint) -> CGPoint { CGPoint(x: l.x + r.x, y: l.y + r.y) }
    static func - (l: CGPoint, r: CGPoint) -> CGPoint { CGPoint(x: l.x - r.x, y: l.y - r.y) }
    func distance(to p: CGPoint) -> CGFloat { hypot(x - p.x, y - p.y) }
}

extension CGRect {
    var center: CGPoint { CGPoint(x: midX, y: midY) }
    init(center: CGPoint, size: CGSize) {
        self.init(x: center.x - size.width / 2, y: center.y - size.height / 2, width: size.width, height: size.height)
    }
}

extension Comparable {
    func clamped(_ range: ClosedRange<Self>) -> Self { min(max(self, range.lowerBound), range.upperBound) }
}

@inline(__always) func lerp(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat { a + (b - a) * t }

/// Apple's rubber-band curve: how far content moves when pulled `overshoot` points past its edge.
func rubberBand(_ overshoot: CGFloat, dimension: CGFloat) -> CGFloat {
    guard dimension > 0 else { return 0 }
    let c: CGFloat = 0.55
    let x = abs(overshoot)
    let result = (1 - 1 / (x * c / dimension + 1)) * dimension
    return overshoot < 0 ? -result : result
}

/// A menu item that runs a closure.
final class ActionMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(_ title: String, symbol: String? = nil, key: String = "", state: NSControl.StateValue = .off, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(run), keyEquivalent: key)
        target = self
        self.state = state
        if let symbol { image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
    }

    required init(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    @objc private func run() { handler() }
}

extension NSMenu {
    func addSubmenu(_ title: String, symbol: String? = nil, build: (NSMenu) -> Void) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        if let symbol { item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
        let sub = NSMenu(title: title)
        build(sub)
        item.submenu = sub
        addItem(item)
    }
}

/// Velocity from the last few samples of a value over time.
struct VelocityTracker {
    private var samples: [(t: TimeInterval, v: CGFloat)] = []

    mutating func reset() { samples.removeAll() }

    mutating func add(_ value: CGFloat, at time: TimeInterval) {
        samples.append((time, value))
        if samples.count > 12 { samples.removeFirst(samples.count - 12) }
    }

    /// Units per second over roughly the last 80 ms.
    func velocity(now: TimeInterval) -> CGFloat {
        guard let last = samples.last else { return 0 }
        // If the finger rested before lifting, there is no velocity.
        if now - last.t > 0.06 { return 0 }
        guard let first = samples.last(where: { last.t - $0.t >= 0.04 }) ?? samples.first, last.t > first.t else { return 0 }
        return (last.v - first.v) / CGFloat(last.t - first.t)
    }
}
