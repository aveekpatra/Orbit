import AppKit
import Darwin

/// One finger as MultitouchSupport reports it (96 bytes; field layout matches MTTouch).
struct MTTouch {
    var frame: Int32
    var timestamp: Double
    var identifier: Int32
    var state: Int32
    var fingerID: Int32
    var handID: Int32
    var normalizedX: Float
    var normalizedY: Float
    var velocityX: Float
    var velocityY: Float
    var size: Float
    var unknown1: Int32
    var angle: Float
    var majorAxis: Float
    var minorAxis: Float
    var absX: Float
    var absY: Float
    var absVelocityX: Float
    var absVelocityY: Float
    var unknown2: Int32
    var unknown3: Int32
    var density: Float
}

/// Watches the trackpad for a three, four or five finger pinch (open) and spread (close),
/// reporting how far along the gesture is so the launcher can follow the fingers.
final class TrackpadPinchMonitor: @unchecked Sendable {
    static let shared = TrackpadPinchMonitor()

    enum Event {
        case began(pinchIn: Bool)
        case changed(CGFloat)
        case ended(commit: Bool)
    }

    /// Called on the main queue.
    var handler: ((Event) -> Void)?

    private typealias Callback = @convention(c) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, Int32, Double, Int32) -> Int32
    private typealias CreateList = @convention(c) () -> Unmanaged<CFArray>?
    private typealias Register = @convention(c) (UnsafeMutableRawPointer?, Callback) -> Void
    private typealias Start = @convention(c) (UnsafeMutableRawPointer?, Int32) -> Int32
    private typealias Stop = @convention(c) (UnsafeMutableRawPointer?) -> Int32

    private let lock = NSLock()
    private var fingers = 0
    private var devices: [UnsafeMutableRawPointer] = []
    private var running = false
    private var symbols: (create: CreateList, register: Register, unregister: Register, start: Start, stop: Stop)?

    // Gesture state, touched only on the MultitouchSupport thread (under the lock).
    private var startSpread: CGFloat = 0
    private var startCentroid = CGPoint.zero
    private var mode = 0 // 0 undecided, 1 pinch in, 2 spread, -1 ignored
    private var progress: CGFloat = 0
    private var samples: [(TimeInterval, CGFloat)] = []
    private var active = false

    private init() {
        guard let handle = dlopen("/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport", RTLD_NOW),
              let create = dlsym(handle, "MTDeviceCreateList"),
              let register = dlsym(handle, "MTRegisterContactFrameCallback"),
              let unregister = dlsym(handle, "MTUnregisterContactFrameCallback"),
              let start = dlsym(handle, "MTDeviceStart"),
              let stop = dlsym(handle, "MTDeviceStop") else { return }
        symbols = (unsafeBitCast(create, to: CreateList.self), unsafeBitCast(register, to: Register.self),
                   unsafeBitCast(unregister, to: Register.self), unsafeBitCast(start, to: Start.self),
                   unsafeBitCast(stop, to: Stop.self))
    }

    var isAvailable: Bool { symbols != nil }

    func setFingers(_ count: Int) {
        lock.lock()
        fingers = count
        lock.unlock()
        if count == 0 { stopDevices() } else { restart() }
    }

    /// Devices come and go (sleep, a Magic Trackpad connecting), so callers restart on wake.
    func restart() {
        stopDevices()
        guard fingers > 0, let symbols, let list = symbols.create()?.takeRetainedValue() else { return }
        let count = CFArrayGetCount(list)
        for i in 0..<count {
            guard let raw = CFArrayGetValueAtIndex(list, i) else { continue }
            let device = UnsafeMutableRawPointer(mutating: raw)
            symbols.register(device, touchCallback)
            _ = symbols.start(device, 0)
            devices.append(device)
        }
        running = true
    }

    private func stopDevices() {
        guard let symbols else { return }
        for device in devices {
            symbols.unregister(device, touchCallback)
            _ = symbols.stop(device)
        }
        devices.removeAll()
        running = false
    }

    fileprivate func process(_ raw: UnsafeMutableRawPointer?, count: Int32, timestamp: Double) {
        let touches = raw?.assumingMemoryBound(to: MTTouch.self)
        lock.lock()
        defer { lock.unlock() }
        let required = fingers
        guard required > 0 else { return }
        var points: [CGPoint] = []
        if let touches, count > 0 {
            for i in 0..<Int(count) {
                let t = touches[i]
                // 3 = touch began, 4 = touching.
                if t.state == 3 || t.state == 4 {
                    points.append(CGPoint(x: CGFloat(t.normalizedX) * 1.55, y: CGFloat(t.normalizedY)))
                }
            }
        }
        let matches = points.count == required || (required == 4 && points.count == 5)
        if matches {
            let cx = points.map(\.x).reduce(0, +) / CGFloat(points.count)
            let cy = points.map(\.y).reduce(0, +) / CGFloat(points.count)
            let centroid = CGPoint(x: cx, y: cy)
            let spread = points.map { hypot($0.x - cx, $0.y - cy) }.reduce(0, +) / CGFloat(points.count)
            if startSpread == 0 {
                startSpread = max(spread, 0.01)
                startCentroid = centroid
                mode = 0
                progress = 0
                samples = []
                return
            }
            let change = (startSpread - spread) / startSpread // > 0 pinching in
            let travel = hypot(centroid.x - startCentroid.x, centroid.y - startCentroid.y)
            if mode == 0 {
                if abs(change) > 0.1, travel < abs(change) * 0.9 {
                    mode = change > 0 ? 1 : 2
                    active = true
                    let pinchIn = mode == 1
                    DispatchQueue.main.async { self.handler?(.began(pinchIn: pinchIn)) }
                } else if travel > 0.14 {
                    mode = -1
                }
            }
            if mode == 1 || mode == 2 {
                let amount = mode == 1 ? change : -change * 0.8
                progress = ((amount - 0.06) / 0.32).clamped(0...1)
                samples.append((timestamp, progress))
                if samples.count > 8 { samples.removeFirst() }
                let p = progress
                DispatchQueue.main.async { self.handler?(.changed(p)) }
            }
        } else if startSpread != 0, points.count < required || points.count > required + 1 {
            if active {
                var velocity: CGFloat = 0
                if let first = samples.first, let last = samples.last, last.0 > first.0 {
                    velocity = (last.1 - first.1) / CGFloat(last.0 - first.0)
                }
                let commit = progress > 0.42 || (progress > 0.12 && velocity > 1.2)
                DispatchQueue.main.async { self.handler?(.ended(commit: commit)) }
            }
            startSpread = 0
            mode = 0
            active = false
            progress = 0
        }
    }
}

private let touchCallback: @convention(c) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, Int32, Double, Int32) -> Int32 = {
    _, touches, count, timestamp, _ in
    TrackpadPinchMonitor.shared.process(touches, count: count, timestamp: timestamp)
    return 0
}

/// Whether macOS itself uses this pinch (to show Apps), which would fire alongside Orbit.
enum SystemGestures {
    static func pinchEnabled(fingers: Int) -> Bool {
        guard fingers >= 4 else { return false }
        let domains = ["com.apple.AppleMultitouchTrackpad", "com.apple.driver.AppleBluetoothMultitouch.trackpad"]
        let key = fingers == 5 ? "TrackpadFiveFingerPinchGesture" : "TrackpadFourFingerPinchGesture"
        return domains.contains { domain in
            (UserDefaults(suiteName: domain)?.object(forKey: key) as? Int ?? 2) != 0
        }
    }

    static func openTrackpadSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Trackpad-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }
}
