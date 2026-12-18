import AppKit
import CryptoKit
import Observation

/// Keeps Orbit up to date from its GitHub releases.
///
/// Every release carries `update-macos.json`: the version, the zip's name, size and SHA-256, and an
/// Ed25519 signature over those fields. Orbit installs a zip only when a key listed below signed it
/// and the download matches its size and SHA-256. A small helper then waits for Orbit to quit, swaps
/// the app, opens the new copy, and puts the old one back if the new one does not stay up.
@MainActor
@Observable
final class Updater {
    static let shared = Updater()

    struct Release: Codable, Equatable {
        let version: String
        let asset: String
        let size: Int
        let sha256: String
        let signature: String
    }

    enum Phase: Equatable {
        case idle
        case checking
        case upToDate
        case downloading
        case installing
        case failed(String)
    }

    /// Public keys whose signatures Orbit trusts. Ship a new key in a release before signing with it.
    nonisolated private static let keys = ["kGz0w8flIF96cWhn+EAPzDg/VEyefmW/8l6gfunYd54="]
    static let repo = "aveekpatra/Orbit"
    static let releasesPage = URL(string: "https://github.com/\(repo)/releases")!
    private static let interval: TimeInterval = 6 * 60 * 60

    private(set) var phase: Phase = .idle
    /// A newer release whose signature checked out.
    private(set) var available: Release?
    private(set) var lastChecked: Date?
    var automatic = !UserDefaults.standard.bool(forKey: "updatesOff") {
        didSet { UserDefaults.standard.set(!automatic, forKey: "updatesOff") }
    }

    let currentVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"

    @ObservationIgnored private var timer: Timer?

    var isBusy: Bool { [.checking, .downloading, .installing].contains(phase) }

    // MARK: Checking

    /// Checks shortly after launch, then every six hours while Orbit runs.
    func start() {
        if DebugHooks.enabled, CommandLine.arguments.contains("--update-now") {
            Task {
                if await check() != nil { await install() }
                DebugHooks.log("UPDATE \(phase)")
            }
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in self?.backgroundCheck() }
        timer = Timer.scheduledTimer(withTimeInterval: 30 * 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.backgroundCheck() }
        }
    }

    private func backgroundCheck() {
        guard automatic, !isBusy else { return }
        if let lastChecked, Date().timeIntervalSince(lastChecked) < Self.interval { return }
        Task { await check() }
    }

    /// Looks for a newer release. Returns it, or nil when Orbit is up to date or the check failed.
    @discardableResult
    func check() async -> Release? {
        guard !isBusy else { return available }
        phase = .checking
        do {
            var request = URLRequest(url: feed("update-macos.json"))
            request.cachePolicy = .reloadIgnoringLocalCacheData
            request.timeoutInterval = 20
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                throw UpdateError("GitHub did not send the update information. Try again later.")
            }
            let release = try JSONDecoder().decode(Release.self, from: data)
            guard Self.verify(release) else { throw UpdateError("The update information is not signed by Orbit.") }
            lastChecked = Date()
            if Self.isNewer(release.version, than: currentVersion) {
                available = release
                phase = .idle
            } else {
                available = nil
                phase = .upToDate
            }
        } catch {
            phase = .failed(Self.describe(error))
        }
        return available
    }

    /// The "Check for Updates" command: checks, then says what it found.
    func checkNow() {
        Task {
            await check()
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            if let release = available {
                alert.messageText = "Orbit \(release.version) is available"
                alert.informativeText = "You have \(currentVersion). Orbit restarts to update. Your layout and settings stay as they are."
                alert.addButton(withTitle: "Update Now")
                alert.addButton(withTitle: "Later")
                alert.addButton(withTitle: "What\u{2019}s New")
                switch alert.runModal() {
                case .alertFirstButtonReturn: installNow()
                case .alertThirdButtonReturn: NSWorkspace.shared.open(Self.releasesPage)
                default: break
                }
            } else if case .failed(let message) = phase {
                alert.messageText = "Orbit could not check for updates"
                alert.informativeText = message
                alert.runModal()
            } else {
                alert.messageText = "Orbit is up to date"
                alert.informativeText = "Version \(currentVersion) is the newest."
                alert.runModal()
            }
        }
    }

    /// Installs the available release, and says so if that fails.
    func installNow() {
        Task {
            await install()
            if case .failed(let message) = phase {
                NSApp.activate(ignoringOtherApps: true)
                let alert = NSAlert()
                alert.messageText = "Orbit could not update"
                alert.informativeText = message
                alert.addButton(withTitle: "OK")
                alert.addButton(withTitle: "Open Releases")
                if alert.runModal() == .alertSecondButtonReturn { NSWorkspace.shared.open(Self.releasesPage) }
            }
        }
    }

    // MARK: Installing

    func install() async {
        guard let release = available, !isBusy else { return }
        let app = Bundle.main.bundleURL
        let folder = app.deletingLastPathComponent()
        guard FileManager.default.isWritableFile(atPath: folder.path),
              FileManager.default.isWritableFile(atPath: app.path) else {
            phase = .failed("Orbit can\u{2019}t replace itself in \(folder.path). Download Orbit \(release.version) from GitHub instead.")
            return
        }
        phase = .downloading
        do {
            let work = try Self.workFolder()
            let zip = work.appendingPathComponent(release.asset)
            var request = URLRequest(url: feed(release.asset, version: release.version))
            request.cachePolicy = .reloadIgnoringLocalCacheData
            let (file, response) = try await URLSession.shared.download(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                throw UpdateError("GitHub did not send Orbit \(release.version). Try again later.")
            }
            try FileManager.default.moveItem(at: file, to: zip)
            let staged = try await Task.detached { try Self.unpack(zip, release, in: work) }.value
            phase = .installing
            try relaunch(replacing: app, with: staged, work: work)
        } catch {
            phase = .failed(Self.describe(error))
        }
    }

    /// Checks the zip against the signed manifest and unpacks it. Runs off the main thread.
    nonisolated private static func unpack(_ zip: URL, _ release: Release, in work: URL) throws -> URL {
        let data = try Data(contentsOf: zip, options: .mappedIfSafe)
        guard data.count == release.size else { throw UpdateError("The download is incomplete. Try again.") }
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard digest == release.sha256.lowercased() else {
            throw UpdateError("The download does not match its SHA-256. Orbit did not install it.")
        }
        let out = work.appendingPathComponent("unpacked")
        try? FileManager.default.removeItem(at: out)
        try run("/usr/bin/ditto", ["-x", "-k", zip.path, out.path])
        let app = out.appendingPathComponent("Orbit.app")
        let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))
        guard info?["CFBundleIdentifier"] as? String == Bundle.main.bundleIdentifier,
              info?["CFBundleShortVersionString"] as? String == release.version else {
            throw UpdateError("The download is not Orbit \(release.version).")
        }
        try run("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path])
        try? run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", app.path])
        return app
    }

    /// Hands over to the helper and quits. The helper opens the new copy once this one is gone.
    private func relaunch(replacing app: URL, with staged: URL, work: URL) throws {
        let script = work.appendingPathComponent("swap.sh")
        try Self.helper.write(to: script, atomically: true, encoding: .utf8)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [script.path, String(ProcessInfo.processInfo.processIdentifier), app.path, staged.path,
                             work.appendingPathComponent("previous/Orbit.app").path, work.appendingPathComponent("update.log").path]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        NSApp.terminate(nil)
    }

    private static let helper = """
    #!/bin/sh
    # Swaps Orbit for its update once Orbit has quit. Puts the old copy back if the new one does not stay up.
    pid=$1 app=$2 new=$3 old=$4 log=$5
    exec >>"$log" 2>&1
    trap '' HUP INT TERM
    echo "$(date) updating $app"
    n=0
    while kill -0 "$pid" 2>/dev/null; do
      n=$((n + 1))
      [ $n -gt 100 ] && kill -9 "$pid" 2>/dev/null
      sleep 0.1
    done
    bin="$app/Contents/MacOS/Orbit"
    restore() {
      echo "$1; putting the old copy back"
      pkill -f "^$bin" 2>/dev/null
      rm -rf "$app"
      mv "$old" "$app" && open "$app" --args --quiet
      exit 1
    }
    rm -rf "$old"
    mkdir -p "$(dirname "$old")"
    mv "$app" "$old" || { echo "could not move the old copy"; open "$app" --args --quiet; exit 1; }
    ditto "$new" "$app" || restore "could not copy the new copy"
    xattr -dr com.apple.quarantine "$app" 2>/dev/null
    /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$app" 2>/dev/null
    open "$app" --args --quiet --updated || restore "could not open the new copy"
    up=0 n=0
    while [ $n -lt 40 ]; do
      if pgrep -f "^$bin" >/dev/null 2>&1; then up=1; break; fi
      sleep 0.5
      n=$((n + 1))
    done
    [ $up = 1 ] && sleep 6 && pgrep -f "^$bin" >/dev/null 2>&1 || restore "the new copy did not stay up"
    rm -rf "$(dirname "$old")" "$(dirname "$new")" "$(dirname "$log")"/*.zip
    echo "$(date) done"
    """

    // MARK: Helpers

    /// Where releases come from. The `updateFeed` default points a test build at a local folder.
    private func feed(_ name: String, version: String? = nil) -> URL {
        if let base = UserDefaults.standard.string(forKey: "updateFeed"), let url = URL(string: base) {
            return url.appendingPathComponent(name)
        }
        if let version {
            return URL(string: "https://github.com/\(Self.repo)/releases/download/v\(version)/\(name)")!
        }
        return URL(string: "https://github.com/\(Self.repo)/releases/latest/download/\(name)")!
    }

    nonisolated static func verify(_ release: Release) -> Bool {
        let safe = release.asset.range(of: #"^[A-Za-z0-9._-]+\.zip$"#, options: .regularExpression) != nil
        guard safe, !release.asset.hasPrefix("."), let signature = Data(base64Encoded: release.signature) else { return false }
        let message = Data("orbit-update\n\(release.version)\n\(release.asset)\n\(release.size)\n\(release.sha256)\n".utf8)
        return keys.contains { key in
            guard let raw = Data(base64Encoded: key),
                  let publicKey = try? Curve25519.Signing.PublicKey(rawRepresentation: raw) else { return false }
            return publicKey.isValidSignature(signature, for: message)
        }
    }

    nonisolated static func isNewer(_ a: String, than b: String) -> Bool {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }
        let y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) {
            let p = i < x.count ? x[i] : 0
            let q = i < y.count ? y[i] : 0
            if p != q { return p > q }
        }
        return false
    }

    private static func workFolder() throws -> URL {
        let caches = try FileManager.default.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let work = caches.appendingPathComponent("\(Bundle.main.bundleIdentifier ?? "Orbit")/Update")
        try? FileManager.default.removeItem(at: work.appendingPathComponent("unpacked"))
        for item in (try? FileManager.default.contentsOfDirectory(at: work, includingPropertiesForKeys: nil)) ?? []
        where item.pathExtension == "zip" {
            try? FileManager.default.removeItem(at: item)
        }
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        return work
    }

    nonisolated private static func run(_ tool: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw UpdateError("\(URL(fileURLWithPath: tool).lastPathComponent) failed while installing the update.")
        }
    }

    private static func describe(_ error: Error) -> String {
        if let error = error as? UpdateError { return error.message }
        if (error as? URLError) != nil { return "Orbit could not reach GitHub. Check the network and try again." }
        return error.localizedDescription
    }
}

struct UpdateError: Error {
    let message: String
    init(_ message: String) { self.message = message }
}
