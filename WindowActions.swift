import AppKit
import ApplicationServices
import Carbon.HIToolbox

/// Carries out gesture actions. Call from the main thread.
final class GestureActionPerformer {
    private static let fullScreenAttribute = "AXFullScreen"
    /// A hung app must not hold up every window behind it.
    private static let messagingTimeout: Float = 0.5
    private static let missionControlURL = URL(fileURLWithPath: "/System/Applications/Mission Control.app")

    /// Talking to other apps' windows blocks, so it stays off the thread running the event tap.
    private let windowQueue = DispatchQueue(label: "FreeWheel.windows", qos: .userInitiated)
    /// Windows we minimized, in the order we did it. Only touched on `windowQueue`.
    private var minimized: [AXUIElement] = []

    func perform(_ action: GestureAction) {
        switch action {
        case .shortcut(let shortcut):
            if let shortcut { press(shortcut) }
        case .preset(let preset):
            perform(preset.effect)
        }
    }

    private func perform(_ effect: ActionPreset.Effect) {
        switch effect {
        case .nothing:
            break
        case .keys(let shortcut):
            press(shortcut)
        case .mediaKey(let key):
            pressMediaKey(key)
        case .missionControl(let argument):
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.arguments = argument.map { [$0] } ?? []
            configuration.createsNewApplicationInstance = true
            NSWorkspace.shared.openApplication(at: Self.missionControlURL, configuration: configuration)
        case .minimizeAll:
            let apps = appsBackToFront()
            windowQueue.async { self.minimizeAll(apps) }
        case .restoreAll:
            let apps = appsBackToFront()
            windowQueue.async { self.restoreAll(apps) }
        }
    }

    // MARK: Keys

    private func press(_ shortcut: Shortcut) {
        let source = CGEventSource(stateID: .hidSystemState)
        // Each modifier carries a second bit saying it was the left-hand key.
        let modifiers: [(Shortcut.Modifiers, Int, CGEventFlags, UInt64)] = [
            (.control, kVK_Control, .maskControl, 0x0001),
            (.option, kVK_Option, .maskAlternate, 0x0020),
            (.shift, kVK_Shift, .maskShift, 0x0002),
            (.command, kVK_Command, .maskCommand, 0x0008),
        ]
        let held = modifiers.filter { shortcut.modifiers.contains($0.0) }
        var flags: CGEventFlags = []

        func post(_ key: Int, down: Bool, flags: CGEventFlags) {
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(key), keyDown: down) else { return }
            event.flags = flags
            event.post(tap: .cghidEventTap)
        }

        for (_, key, mask, side) in held {
            flags.formUnion(mask.union(CGEventFlags(rawValue: side)))
            post(key, down: true, flags: flags)
        }
        // A real keyboard marks these keys, and system shortcuts such as ⌃← don't fire without it.
        var keyFlags = flags
        switch Int(shortcut.keyCode) {
        case kVK_LeftArrow, kVK_RightArrow, kVK_UpArrow, kVK_DownArrow:
            keyFlags.formUnion([.maskSecondaryFn, .maskNumericPad])
        case kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10, kVK_F11, kVK_F12:
            keyFlags.formUnion(.maskSecondaryFn)
        default:
            break
        }
        post(Int(shortcut.keyCode), down: true, flags: keyFlags)
        post(Int(shortcut.keyCode), down: false, flags: keyFlags)
        for (_, key, mask, side) in held.reversed() {
            flags.subtract(mask.union(CGEventFlags(rawValue: side)))
            post(key, down: false, flags: flags)
        }
    }

    private func pressMediaKey(_ key: Int) {
        // 0xA is key down and 0xB key up, in the system-defined event format these keys use.
        for state in [0xA, 0xB] {
            NSEvent.otherEvent(
                with: .systemDefined, location: .zero, modifierFlags: .init(rawValue: UInt(state << 8)),
                timestamp: 0, windowNumber: 0, context: nil, subtype: 8, data1: (key << 16) | (state << 8), data2: -1
            )?.cgEvent?.post(tap: .cghidEventTap)
        }
    }

    // MARK: Windows

    /// Apps with a Dock icon, ordered by how far forward their windows are, frontmost last.
    private func appsBackToFront() -> [pid_t] {
        let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let onScreen = info.compactMap { $0[kCGWindowOwnerPID as String] as? pid_t }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let apps = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && !$0.isHidden && $0.processIdentifier != ownPID }
            .map(\.processIdentifier)
        func depth(_ pid: pid_t) -> Int {
            onScreen.firstIndex(of: pid) ?? onScreen.count
        }
        return apps.sorted { depth($0) > depth($1) }
    }

    private func minimizeAll(_ apps: [pid_t]) {
        for pid in apps {
            // Windows are listed front first.
            for window in windows(of: pid).reversed()
            where !flag(window, kAXMinimizedAttribute) && !flag(window, Self.fullScreenAttribute) {
                if setMinimized(window, true) {
                    minimized.removeAll { CFEqual($0, window) }
                    minimized.append(window)
                }
            }
        }
    }

    private func restoreAll(_ apps: [pid_t]) {
        // With nothing remembered, such as after a relaunch, restore whatever is minimized.
        let targets = minimized.isEmpty
            ? apps.flatMap { windows(of: $0).reversed().filter { flag($0, kAXMinimizedAttribute) } }
            : minimized
        minimized = []
        for window in targets {
            _ = setMinimized(window, false)
        }
        guard let front = targets.last else { return }
        var pid: pid_t = 0
        AXUIElementGetPid(front, &pid)
        AXUIElementPerformAction(front, kAXRaiseAction as CFString)
        DispatchQueue.main.async {
            NSRunningApplication(processIdentifier: pid)?.activate(options: [])
        }
    }

    private func windows(of pid: pid_t) -> [AXUIElement] {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, Self.messagingTimeout)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value) == .success else { return [] }
        return value as? [AXUIElement] ?? []
    }

    private func flag(_ window: AXUIElement, _ attribute: String) -> Bool {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, attribute as CFString, &value) == .success else { return false }
        return value as? Bool ?? false
    }

    private func setMinimized(_ window: AXUIElement, _ minimize: Bool) -> Bool {
        let value: CFBoolean = minimize ? kCFBooleanTrue : kCFBooleanFalse
        return AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, value) == .success
    }
}
