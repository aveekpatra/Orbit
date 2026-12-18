import AppKit

/// Horizontal pages that follow the fingers, rubber-band at the ends and settle with the
/// release velocity. Also turns mouse wheels, side buttons and click-drags into page turns.
@MainActor
final class Pager {
    let animator: SpringAnimator
    var pageWidth: CGFloat = 1000
    var pageCount: () -> Int = { 1 }
    /// While dragging an icon, one empty page past the last is reachable.
    var allowsExtraPage = false

    private var tracking = false
    private var raw: CGFloat = 0
    private var dragStartRaw: CGFloat = 0
    private var startPage = 0
    private var axis = 0
    private var tracker = VelocityTracker()
    private var wheelAccum: CGFloat = 0
    private var wheelLockUntil: TimeInterval = 0

    init(onChange: @escaping (CGFloat) -> Void) {
        animator = SpringAnimator(value: 0, epsilon: 0.0004, onChange: onChange)
    }

    var value: CGFloat { animator.value }
    var targetPage: Int { Int(animator.target.rounded()) }
    var maxPage: CGFloat { CGFloat(max(0, pageCount() - 1 + (allowsExtraPage ? 1 : 0))) }
    var isTracking: Bool { tracking }

    func set(page: Int) {
        animator.set(CGFloat(page).clamped(0...maxPage))
    }

    func go(to page: Int, velocity: CGFloat? = nil) {
        let p = CGFloat(page).clamped(0...maxPage)
        animator.animate(to: p, velocity: velocity, response: 0.46, damping: 0.9)
    }

    func clampIntoRange() {
        if animator.target > maxPage || animator.value > maxPage { go(to: Int(maxPage)) }
    }

    // MARK: Trackpad and wheel

    func scroll(_ e: NSEvent) {
        let dx = e.scrollingDeltaX
        let dy = e.scrollingDeltaY
        if e.phase.contains(.mayBegin) || e.phase.contains(.began) {
            begin()
            if e.phase.contains(.mayBegin) { return }
        }
        if tracking, e.phase.contains(.changed) || e.phase.contains(.began) {
            if axis == 0 {
                if abs(dx) > abs(dy) { axis = 1 } else if abs(dy) > abs(dx) { axis = 2 }
            }
            let d = axis == 2 ? dy : dx
            raw -= d / pageWidth
            tracker.add(raw, at: e.timestamp)
            animator.set(rubber(raw))
            return
        }
        if tracking, e.phase.contains(.ended) || e.phase.contains(.cancelled) {
            tracking = false
            snap(velocity: tracker.velocity(now: e.timestamp))
            return
        }
        if !e.momentumPhase.isEmpty { return }
        guard e.phase.isEmpty else { return }

        // A wheel (or a smooth-scrolling mouse without gesture phases).
        let d = abs(dy) >= abs(dx) ? dy : dx
        guard d != 0 else { return }
        if e.hasPreciseScrollingDeltas {
            wheelAccum += d
            guard abs(wheelAccum) > 30 else { return }
        } else {
            wheelAccum = d
        }
        guard e.timestamp >= wheelLockUntil else { wheelAccum = 0; return }
        let direction = wheelAccum < 0 ? 1 : -1
        wheelAccum = 0
        wheelLockUntil = e.timestamp + 0.28
        go(to: targetPage + direction)
    }

    private func begin() {
        tracking = true
        animator.stop()
        raw = unrubber(animator.value)
        startPage = Int(raw.rounded())
        tracker.reset()
        axis = 0
    }

    // MARK: Click-drag on empty space

    func beginDrag() {
        begin()
        dragStartRaw = raw
    }

    func drag(translation dx: CGFloat, time: TimeInterval) {
        guard tracking else { return }
        raw = dragStartRaw - dx / pageWidth
        tracker.add(raw, at: time)
        animator.set(rubber(raw))
    }

    func endDrag(time: TimeInterval) {
        guard tracking else { return }
        tracking = false
        snap(velocity: tracker.velocity(now: time))
    }

    // MARK: Settling

    private func snap(velocity v: CGFloat) {
        let current = animator.value
        var target: CGFloat
        if abs(v) > 0.3 {
            target = v > 0 ? (current + 0.0001).rounded(.down) + 1 : (current - 0.0001).rounded(.up) - 1
            target = target.clamped(CGFloat(startPage - 1)...CGFloat(startPage + 1))
        } else {
            target = current.rounded()
        }
        target = target.clamped(0...maxPage)
        // Critically damped, and capped: a hard flick must not carry past the next page and back.
        animator.animate(to: target, velocity: v.clamped(-8...8), response: 0.46, damping: 1)
    }

    private func rubber(_ x: CGFloat) -> CGFloat {
        let maxP = maxPage
        if x < 0 { return rubberBand(x * pageWidth, dimension: pageWidth) / pageWidth }
        if x > maxP { return maxP + rubberBand((x - maxP) * pageWidth, dimension: pageWidth) / pageWidth }
        return x
    }

    private func unrubber(_ y: CGFloat) -> CGFloat {
        let maxP = maxPage
        func inverse(_ f: CGFloat) -> CGFloat {
            let d = pageWidth, c: CGFloat = 0.55
            let ratio = min(abs(f) / d, 0.95)
            let x = (1 / (1 - ratio) - 1) * d / c
            return f < 0 ? -x : x
        }
        if y < 0 { return inverse(y * pageWidth) / pageWidth }
        if y > maxP { return maxP + inverse((y - maxP) * pageWidth) / pageWidth }
        return y
    }
}

/// Vertical scrolling for the continuous view: direct tracking, the system's momentum,
/// a spring bounce at the ends.
@MainActor
final class Scroller {
    let animator: SpringAnimator
    var maxOffset: () -> CGFloat = { 0 }
    var viewport: CGFloat = 800

    private var tracking = false
    private var raw: CGFloat = 0
    private var ignoreMomentum = false
    private var lastMomentumTime: TimeInterval = 0
    private var momentumVelocity: CGFloat = 0

    init(onChange: @escaping (CGFloat) -> Void) {
        animator = SpringAnimator(value: 0, epsilon: 0.2, onChange: onChange)
    }

    var value: CGFloat { animator.value }

    func set(_ y: CGFloat) { animator.set(y.clamped(0...max(0, maxOffset()))) }

    func scroll(_ e: NSEvent) {
        let dy = e.scrollingDeltaY
        let limit = max(0, maxOffset())
        if e.phase.contains(.mayBegin) || e.phase.contains(.began) {
            tracking = true
            ignoreMomentum = false
            animator.stop()
            raw = unrubber(animator.value, limit: limit)
            if e.phase.contains(.mayBegin) { return }
        }
        if tracking, e.phase.contains(.changed) || e.phase.contains(.began) {
            raw -= dy
            animator.set(rubber(raw, limit: limit))
            return
        }
        if tracking, e.phase.contains(.ended) || e.phase.contains(.cancelled) {
            tracking = false
            if raw < 0 || raw > limit { bounce(limit: limit, velocity: 0) }
            return
        }
        if e.momentumPhase.contains(.began) || e.momentumPhase.contains(.changed) {
            guard !ignoreMomentum else { return }
            let dt = max(e.timestamp - lastMomentumTime, 1.0 / 240)
            lastMomentumTime = e.timestamp
            momentumVelocity = -dy / CGFloat(dt)
            raw -= dy
            if raw < 0 || raw > limit {
                ignoreMomentum = true
                raw = raw.clamped(0...limit)
                animator.set(raw)
                bounce(limit: limit, velocity: momentumVelocity.clamped(-4000...4000))
            } else {
                animator.set(raw)
            }
            return
        }
        if e.momentumPhase.contains(.ended) {
            if animator.value < 0 || animator.value > limit { bounce(limit: limit, velocity: 0) }
            return
        }
        guard e.phase.isEmpty, e.momentumPhase.isEmpty, dy != 0 else { return }
        let step = e.hasPreciseScrollingDeltas ? dy : dy * 42
        let target = (animator.target - step).clamped(0...limit)
        animator.animate(to: target, response: 0.24, damping: 1)
    }

    func scrollToReveal(top: CGFloat, bottom: CGFloat, margin: CGFloat = 24) {
        let limit = max(0, maxOffset())
        var target = animator.target
        if top - margin < target { target = top - margin }
        if bottom + margin > target + viewport { target = bottom + margin - viewport }
        target = target.clamped(0...limit)
        if target != animator.target { animator.animate(to: target, response: 0.34, damping: 1) }
    }

    func nudge(by delta: CGFloat) {
        let limit = max(0, maxOffset())
        animator.set((animator.value + delta).clamped(0...limit))
    }

    func clamp() {
        let limit = max(0, maxOffset())
        if animator.value > limit { animator.animate(to: limit, response: 0.3, damping: 1) }
    }

    private func bounce(limit: CGFloat, velocity: CGFloat) {
        let target = animator.value < 0 ? 0 : (animator.value > limit ? limit : animator.value.clamped(0...limit))
        let edge: CGFloat = velocity < 0 ? 0 : limit
        animator.animate(to: abs(velocity) > 0 ? edge : target, velocity: velocity, response: 0.42, damping: 0.85)
    }

    private func rubber(_ x: CGFloat, limit: CGFloat) -> CGFloat {
        if x < 0 { return rubberBand(x, dimension: viewport) }
        if x > limit { return limit + rubberBand(x - limit, dimension: viewport) }
        return x
    }

    private func unrubber(_ y: CGFloat, limit: CGFloat) -> CGFloat {
        func inverse(_ f: CGFloat) -> CGFloat {
            let d = viewport, c: CGFloat = 0.55
            let ratio = min(abs(f) / d, 0.95)
            let x = (1 / (1 - ratio) - 1) * d / c
            return f < 0 ? -x : x
        }
        if y < 0 { return inverse(y) }
        if y > limit { return limit + inverse(y - limit) }
        return y
    }
}
