import AppKit
import Carbon.HIToolbox
import Observation

extension Notification.Name {
    static let orbitPreferencesChanged = Notification.Name("OrbitPreferencesChanged")
}

enum PreferenceArea: String {
    case layout, appearance, triggers, app, sources
}

enum PresentationStyle: String, CaseIterable, Identifiable {
    case fullScreen, window
    var id: String { rawValue }
    var title: String { self == .fullScreen ? "Full Screen" : "Window" }
}

enum BackgroundStyle: String, CaseIterable, Identifiable {
    case wallpaper, glass
    var id: String { rawValue }
    var title: String { self == .wallpaper ? "Blurred Wallpaper" : "Glass" }
}

enum ScrollStyle: String, CaseIterable, Identifiable {
    case pages, continuous
    var id: String { rawValue }
    var title: String { self == .pages ? "Pages" : "Continuous" }
}

enum ReopenPosition: String, CaseIterable, Identifiable {
    case lastPage, firstPage
    var id: String { rawValue }
    var title: String { self == .lastPage ? "Last Page" : "First Page" }
}

enum ScreenChoice: String, CaseIterable, Identifiable {
    case pointer, active, main
    var id: String { rawValue }
    var title: String {
        switch self {
        case .pointer: "Screen with Pointer"
        case .active: "Active Screen"
        case .main: "Main Screen"
        }
    }
}

/// Manual, or a sort that is kept up to date as apps are added and used.
enum SortMode: String, CaseIterable, Identifiable {
    case manual, name, mostUsed, lastOpened, dateAdded
    var id: String { rawValue }
    var title: String {
        switch self {
        case .manual: "Manual"
        case .name: "Name"
        case .mostUsed: "Most Used"
        case .lastOpened: "Last Opened"
        case .dateAdded: "Date Added"
        }
    }
    var order: ArrangeOrder? {
        switch self {
        case .manual: nil
        case .name: .name
        case .mostUsed: .mostUsed
        case .lastOpened: .lastOpened
        case .dateAdded: .dateAdded
        }
    }
}

enum PinchGesture: String, CaseIterable, Identifiable {
    case off, three, four, five
    var id: String { rawValue }
    var fingers: Int { switch self { case .off: 0; case .three: 3; case .four: 4; case .five: 5 } }
    var title: String { self == .off ? "Off" : "\(fingers) Fingers" }
}

enum HotCorner: String, CaseIterable, Identifiable {
    case none, topLeft, topRight, bottomLeft, bottomRight
    var id: String { rawValue }
    var title: String {
        switch self {
        case .none: "Off"
        case .topLeft: "Top Left"
        case .topRight: "Top Right"
        case .bottomLeft: "Bottom Left"
        case .bottomRight: "Bottom Right"
        }
    }
}

enum CornerModifier: String, CaseIterable, Identifiable {
    case none, command, option, control, shift
    var id: String { rawValue }
    var title: String {
        switch self {
        case .none: "None"
        case .command: "\u{2318} Command"
        case .option: "\u{2325} Option"
        case .control: "\u{2303} Control"
        case .shift: "\u{21E7} Shift"
        }
    }
    var flags: NSEvent.ModifierFlags {
        switch self {
        case .none: []
        case .command: .command
        case .option: .option
        case .control: .control
        case .shift: .shift
        }
    }
}

/// A key plus modifiers. Stored with device-independent modifier flags.
struct Shortcut: Codable, Equatable, Hashable {
    var keyCode: UInt16
    var modifiers: UInt

    var flags: NSEvent.ModifierFlags { NSEvent.ModifierFlags(rawValue: modifiers) }

    var carbonModifiers: UInt32 {
        var m: UInt32 = 0
        if flags.contains(.command) { m |= UInt32(cmdKey) }
        if flags.contains(.option) { m |= UInt32(optionKey) }
        if flags.contains(.control) { m |= UInt32(controlKey) }
        if flags.contains(.shift) { m |= UInt32(shiftKey) }
        return m
    }

    var display: String {
        var s = ""
        if flags.contains(.control) { s += "\u{2303}" }
        if flags.contains(.option) { s += "\u{2325}" }
        if flags.contains(.shift) { s += "\u{21E7}" }
        if flags.contains(.command) { s += "\u{2318}" }
        return s + Shortcut.keyName(keyCode)
    }

    static let functionKeys: [UInt16: String] = [
        UInt16(kVK_F1): "F1", UInt16(kVK_F2): "F2", UInt16(kVK_F3): "F3", UInt16(kVK_F4): "F4",
        UInt16(kVK_F5): "F5", UInt16(kVK_F6): "F6", UInt16(kVK_F7): "F7", UInt16(kVK_F8): "F8",
        UInt16(kVK_F9): "F9", UInt16(kVK_F10): "F10", UInt16(kVK_F11): "F11", UInt16(kVK_F12): "F12",
        UInt16(kVK_F13): "F13", UInt16(kVK_F14): "F14", UInt16(kVK_F15): "F15", UInt16(kVK_F16): "F16",
        UInt16(kVK_F17): "F17", UInt16(kVK_F18): "F18", UInt16(kVK_F19): "F19", UInt16(kVK_F20): "F20",
    ]

    static func isFunctionKey(_ code: UInt16) -> Bool { functionKeys[code] != nil }

    static func keyName(_ code: UInt16) -> String {
        if let f = functionKeys[code] { return f }
        switch Int(code) {
        case kVK_Space: return "Space"
        case kVK_Return: return "\u{21A9}"
        case kVK_Tab: return "\u{21E5}"
        case kVK_Delete: return "\u{232B}"
        case kVK_ForwardDelete: return "\u{2326}"
        case kVK_Escape: return "\u{238B}"
        case kVK_LeftArrow: return "\u{2190}"
        case kVK_RightArrow: return "\u{2192}"
        case kVK_UpArrow: return "\u{2191}"
        case kVK_DownArrow: return "\u{2193}"
        case kVK_Home: return "\u{2196}"
        case kVK_End: return "\u{2198}"
        case kVK_PageUp: return "\u{21DE}"
        case kVK_PageDown: return "\u{21DF}"
        default: break
        }
        return translate(code)?.uppercased() ?? "Key \(code)"
    }

    /// The character the key types on the current keyboard layout.
    private static func translate(_ code: UInt16) -> String? {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let ptr = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(ptr).takeUnretainedValue() as Data
        return data.withUnsafeBytes { raw -> String? in
            guard let layout = raw.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return nil }
            var dead: UInt32 = 0
            var chars = [UniChar](repeating: 0, count: 4)
            var length = 0
            let status = UCKeyTranslate(layout, code, UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                                        OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, chars.count, &length, &chars)
            guard status == noErr, length > 0 else { return nil }
            return String(utf16CodeUnits: chars, count: length)
        }
    }
}

@MainActor
@Observable
final class Preferences {
    static let shared = Preferences()

    @ObservationIgnored private let defaults = UserDefaults.standard

    // MARK: Layout
    var columns: Int { didSet { save(columns, "columns", .layout) } }
    var rows: Int { didSet { save(rows, "rows", .layout) } }
    var scrollStyle: ScrollStyle { didSet { save(scrollStyle.rawValue, "scrollStyle", .layout) } }
    var reopenPosition: ReopenPosition { didSet { save(reopenPosition.rawValue, "reopenPosition", .layout) } }
    var screenChoice: ScreenChoice { didSet { save(screenChoice.rawValue, "screenChoice", .layout) } }
    var sortMode: SortMode { didSet { save(sortMode.rawValue, "sortMode", .layout) } }

    // MARK: Appearance
    var presentationStyle: PresentationStyle { didSet { save(presentationStyle.rawValue, "presentationStyle", .appearance) } }
    var backgroundStyle: BackgroundStyle { didSet { save(backgroundStyle.rawValue, "backgroundStyle", .appearance) } }
    var blur: Double { didSet { save(blur, "blur", .appearance) } }
    var glassStrength: Double { didSet { save(glassStrength, "glassStrength", .appearance) } }
    var iconScale: Double { didSet { save(iconScale, "iconScale", .appearance) } }
    var showLabels: Bool { didSet { save(showLabels, "showLabels", .appearance) } }

    // MARK: Triggers
    var hotKey: Shortcut? {
        didSet {
            if let hotKey, let data = try? JSONEncoder().encode(hotKey) {
                defaults.set(data, forKey: "hotKey")
            } else {
                defaults.set(Data(), forKey: "hotKey")
            }
            post(.triggers)
        }
    }
    var useF4Key: Bool { didSet { save(useF4Key, "useF4Key", .triggers) } }
    var pinch: PinchGesture { didSet { save(pinch.rawValue, "pinch", .triggers) } }
    var hotCorner: HotCorner { didSet { save(hotCorner.rawValue, "hotCorner", .triggers) } }
    var hotCornerModifier: CornerModifier { didSet { save(hotCornerModifier.rawValue, "hotCornerModifier", .triggers) } }

    // MARK: App
    var showInDock: Bool { didSet { save(showInDock, "showInDock", .app) } }
    /// Orbit opens wherever macOS would open its Apps view, and takes the Apps place in the Dock.
    var replaceSystemApps: Bool { didSet { save(replaceSystemApps, "replaceSystemApps", .triggers) } }
    var searchIncludesHidden: Bool { didSet { save(searchIncludesHidden, "searchIncludesHidden", .app) } }
    var optionToDelete: Bool { didSet { save(optionToDelete, "optionToDelete", .app) } }

    // MARK: Sources
    var customSources: [String] { didSet { save(customSources, "customSources", .sources) } }

    private init() {
        let d = UserDefaults.standard
        let defaultHotKey = Shortcut(keyCode: UInt16(kVK_Space), modifiers: NSEvent.ModifierFlags([.control, .option]).rawValue)
        d.register(defaults: [
            "columns": 7, "rows": 5,
            "scrollStyle": ScrollStyle.pages.rawValue,
            "reopenPosition": ReopenPosition.lastPage.rawValue,
            "screenChoice": ScreenChoice.pointer.rawValue,
            "sortMode": SortMode.manual.rawValue,
            "presentationStyle": PresentationStyle.fullScreen.rawValue,
            "backgroundStyle": BackgroundStyle.wallpaper.rawValue,
            "blur": 0.55, "glassStrength": 0.6, "iconScale": 1.0, "showLabels": true,
            "useF4Key": false,
            "pinch": PinchGesture.four.rawValue,
            "hotCorner": HotCorner.none.rawValue,
            "hotCornerModifier": CornerModifier.none.rawValue,
            "showInDock": true, "replaceSystemApps": true,
            "searchIncludesHidden": false, "optionToDelete": true,
            "customSources": [String](),
        ])
        columns = d.integer(forKey: "columns").clamped(3...15)
        rows = d.integer(forKey: "rows").clamped(2...15)
        scrollStyle = ScrollStyle(rawValue: d.string(forKey: "scrollStyle") ?? "") ?? .pages
        reopenPosition = ReopenPosition(rawValue: d.string(forKey: "reopenPosition") ?? "") ?? .lastPage
        screenChoice = ScreenChoice(rawValue: d.string(forKey: "screenChoice") ?? "") ?? .pointer
        sortMode = SortMode(rawValue: d.string(forKey: "sortMode") ?? "") ?? .manual
        presentationStyle = PresentationStyle(rawValue: d.string(forKey: "presentationStyle") ?? "") ?? .fullScreen
        backgroundStyle = BackgroundStyle(rawValue: d.string(forKey: "backgroundStyle") ?? "") ?? .wallpaper
        blur = d.double(forKey: "blur").clamped(0...1)
        glassStrength = d.double(forKey: "glassStrength").clamped(0...1)
        iconScale = d.double(forKey: "iconScale").clamped(0.7...1.3)
        showLabels = d.bool(forKey: "showLabels")
        if let data = d.data(forKey: "hotKey") {
            hotKey = data.isEmpty ? nil : (try? JSONDecoder().decode(Shortcut.self, from: data))
        } else {
            hotKey = defaultHotKey
        }
        useF4Key = d.bool(forKey: "useF4Key")
        pinch = PinchGesture(rawValue: d.string(forKey: "pinch") ?? "") ?? .four
        hotCorner = HotCorner(rawValue: d.string(forKey: "hotCorner") ?? "") ?? .none
        hotCornerModifier = CornerModifier(rawValue: d.string(forKey: "hotCornerModifier") ?? "") ?? .none
        showInDock = d.bool(forKey: "showInDock")
        replaceSystemApps = d.bool(forKey: "replaceSystemApps")
        searchIncludesHidden = d.bool(forKey: "searchIncludesHidden")
        optionToDelete = d.bool(forKey: "optionToDelete")
        customSources = d.stringArray(forKey: "customSources") ?? []
    }

    private func save(_ value: Any, _ key: String, _ area: PreferenceArea) {
        defaults.set(value, forKey: key)
        post(area)
    }

    private func post(_ area: PreferenceArea) {
        NotificationCenter.default.post(name: .orbitPreferencesChanged, object: nil, userInfo: ["area": area.rawValue])
    }
}
