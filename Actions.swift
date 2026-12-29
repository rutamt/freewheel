import AppKit
import Carbon.HIToolbox

struct Shortcut: Equatable {
    struct Modifiers: OptionSet {
        let rawValue: Int
        static let control = Modifiers(rawValue: 1)
        static let option = Modifiers(rawValue: 2)
        static let shift = Modifiers(rawValue: 4)
        static let command = Modifiers(rawValue: 8)
    }

    let keyCode: UInt16
    let modifiers: Modifiers

    init(_ keyCode: Int, _ modifiers: Modifiers = []) {
        self.keyCode = UInt16(keyCode)
        self.modifiers = modifiers
    }

    /// As macOS menus write it, such as ⌃⇧⇥.
    var title: String {
        let symbols: [(Modifiers, String)] = [(.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
        return symbols.filter { modifiers.contains($0.0) }.map(\.1).joined() + Self.keyName(Int(keyCode))
    }

    private static let specialKeys: [Int: String] = [
        kVK_Tab: "⇥", kVK_Return: "↩", kVK_Space: "Space", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦",
        kVK_Escape: "⎋", kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟", kVK_ANSI_KeypadEnter: "⌅",
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
        kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
        kVK_F13: "F13", kVK_F14: "F14", kVK_F15: "F15", kVK_F16: "F16", kVK_F17: "F17", kVK_F18: "F18",
        kVK_F19: "F19", kVK_F20: "F20",
    ]

    /// The character the key types on the current keyboard layout.
    private static func keyName(_ keyCode: Int) -> String {
        if let name = specialKeys[keyCode] { return name }
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let pointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else {
            return "Key \(keyCode)"
        }
        let data = Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue() as Data
        var deadKeys: UInt32 = 0
        var length = 0
        var characters = [UniChar](repeating: 0, count: 4)
        let status = data.withUnsafeBytes { bytes in
            UCKeyTranslate(
                bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress!, UInt16(keyCode), UInt16(kUCKeyActionDisplay), 0,
                UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysMask), &deadKeys, characters.count, &length, &characters
            )
        }
        guard status == noErr, length > 0 else { return "Key \(keyCode)" }
        return String(utf16CodeUnits: characters, count: length).uppercased()
    }
}

/// Everything a swipe can be set to do, apart from a shortcut of the user's own.
enum ActionPreset: String, CaseIterable {
    case none
    case previousTab, nextTab, newTab, closeTab, reopenTab, reload, back, forward
    case minimizeAll, restoreAll, minimizeWindow, fullScreen, hideApp, hideOthers, quitApp
    case missionControl, appWindows, showDesktop, previousSpace, nextSpace, spotlight, screenshot, screenshotTools, lockScreen
    case playPause, previousTrack, nextTrack, volumeUp, volumeDown, mute, brightnessUp, brightnessDown

    enum Effect {
        case nothing
        case keys(Shortcut)
        /// A key from the top row, by its NX_KEYTYPE number.
        case mediaKey(Int)
        /// The argument the Mission Control app takes.
        case missionControl(String?)
        case minimizeAll
        case restoreAll
    }

    static let categories: [(name: String, presets: [ActionPreset])] = [
        ("Tabs & Pages", [.previousTab, .nextTab, .newTab, .closeTab, .reopenTab, .reload, .back, .forward]),
        ("Windows & Apps", [.minimizeAll, .restoreAll, .minimizeWindow, .fullScreen, .hideApp, .hideOthers, .quitApp]),
        ("System", [.missionControl, .appWindows, .showDesktop, .previousSpace, .nextSpace, .spotlight, .screenshot, .screenshotTools, .lockScreen]),
        ("Media & Display", [.playPause, .previousTrack, .nextTrack, .volumeUp, .volumeDown, .mute, .brightnessUp, .brightnessDown]),
    ]

    var title: String { details.title }
    var effect: Effect { details.effect }

    private var details: (title: String, effect: Effect) {
        switch self {
        case .none: return ("Do Nothing", .nothing)
        case .previousTab: return ("Previous Tab", .keys(Shortcut(kVK_Tab, [.control, .shift])))
        case .nextTab: return ("Next Tab", .keys(Shortcut(kVK_Tab, .control)))
        case .newTab: return ("New Tab", .keys(Shortcut(kVK_ANSI_T, .command)))
        case .closeTab: return ("Close Tab or Window", .keys(Shortcut(kVK_ANSI_W, .command)))
        case .reopenTab: return ("Reopen Closed Tab", .keys(Shortcut(kVK_ANSI_T, [.command, .shift])))
        case .reload: return ("Reload", .keys(Shortcut(kVK_ANSI_R, .command)))
        case .back: return ("Back", .keys(Shortcut(kVK_ANSI_LeftBracket, .command)))
        case .forward: return ("Forward", .keys(Shortcut(kVK_ANSI_RightBracket, .command)))
        case .minimizeAll: return ("Minimize All Windows", .minimizeAll)
        case .restoreAll: return ("Restore Minimized Windows", .restoreAll)
        case .minimizeWindow: return ("Minimize Window", .keys(Shortcut(kVK_ANSI_M, .command)))
        case .fullScreen: return ("Toggle Full Screen", .keys(Shortcut(kVK_ANSI_F, [.control, .command])))
        case .hideApp: return ("Hide App", .keys(Shortcut(kVK_ANSI_H, .command)))
        case .hideOthers: return ("Hide Other Apps", .keys(Shortcut(kVK_ANSI_H, [.option, .command])))
        case .quitApp: return ("Quit App", .keys(Shortcut(kVK_ANSI_Q, .command)))
        case .missionControl: return ("Mission Control", .missionControl(nil))
        case .appWindows: return ("App Windows", .missionControl("2"))
        case .showDesktop: return ("Show Desktop", .missionControl("1"))
        case .previousSpace: return ("Previous Space", .keys(Shortcut(kVK_LeftArrow, .control)))
        case .nextSpace: return ("Next Space", .keys(Shortcut(kVK_RightArrow, .control)))
        case .spotlight: return ("Spotlight", .keys(Shortcut(kVK_Space, .command)))
        case .screenshot: return ("Screenshot Selection", .keys(Shortcut(kVK_ANSI_4, [.shift, .command])))
        case .screenshotTools: return ("Screenshot Toolbar", .keys(Shortcut(kVK_ANSI_5, [.shift, .command])))
        case .lockScreen: return ("Lock Screen", .keys(Shortcut(kVK_ANSI_Q, [.control, .command])))
        case .playPause: return ("Play / Pause", .mediaKey(16))
        case .previousTrack: return ("Previous Track", .mediaKey(18))
        case .nextTrack: return ("Next Track", .mediaKey(17))
        case .volumeUp: return ("Volume Up", .mediaKey(0))
        case .volumeDown: return ("Volume Down", .mediaKey(1))
        case .mute: return ("Mute", .mediaKey(7))
        case .brightnessUp: return ("Brightness Up", .mediaKey(2))
        case .brightnessDown: return ("Brightness Down", .mediaKey(3))
        }
    }
}

enum GestureAction: Equatable {
    case preset(ActionPreset)
    /// nil until the user has recorded one.
    case shortcut(Shortcut?)

    private static let shortcutPrefix = "shortcut:"

    var title: String {
        switch self {
        case .preset(let preset): return preset.title
        case .shortcut(let shortcut): return shortcut?.title ?? "No Shortcut Set"
        }
    }

    var storedValue: String {
        switch self {
        case .preset(let preset): return preset.rawValue
        case .shortcut(let shortcut):
            guard let shortcut else { return Self.shortcutPrefix }
            return "\(Self.shortcutPrefix)\(shortcut.keyCode):\(shortcut.modifiers.rawValue)"
        }
    }

    init?(storedValue: String) {
        if storedValue.hasPrefix(Self.shortcutPrefix) {
            let parts = storedValue.dropFirst(Self.shortcutPrefix.count).split(separator: ":").compactMap { Int($0) }
            let valid = parts.count == 2 && (0...Int(UInt16.max)).contains(parts[0])
            self = .shortcut(valid ? Shortcut(parts[0], .init(rawValue: parts[1])) : nil)
        } else if let preset = ActionPreset(rawValue: storedValue) {
            self = .preset(preset)
        } else {
            return nil
        }
    }

    static func defaultAction(for direction: SwipeDirection) -> GestureAction {
        switch direction {
        case .left: return .preset(.previousTab)
        case .right: return .preset(.nextTab)
        case .down: return .preset(.minimizeAll)
        case .up: return .preset(.restoreAll)
        }
    }
}
