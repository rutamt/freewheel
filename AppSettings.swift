import AppKit
import ServiceManagement

private enum DefaultsKey {
    static let middleClickKey = "middleClickKey"
    static let legacyClickEnabled = "fnClickEnabled"
    static let legacyClickModifiers = "clickModifiers"
    static let mouseAutoScroll = "mouseAutoScrollEnabled"
    static let legacyTrackpadAutoScroll = "trackpadAutoScrollEnabled"
    static let threeFingerClickAutoScroll = "threeFingerClickAutoScrollEnabled"
    static let threeFingerTapAutoScroll = "threeFingerTapAutoScrollEnabled"
    static let noAutoScrollApps = "noAutoScrollBundleIDs"
    static let reverseAutoScroll = "reverseAutoScrollEnabled"
    static let autoScrollSensitivity = "autoScrollSensitivity"
    static let autoScrollHoldTime = "autoScrollHoldTime"
    static let threeFingerClick = "threeFingerClickEnabled"
    static let threeFingerTap = "threeFingerTapEnabled"
    static let ignoredApps = "ignoredBundleIDs"
    static let iconHidden = "menuBarIconHidden"
    static let swipesEnabled = "fourFingerSwipesEnabled"
    static let swipeDistance = "swipeDistance"
    static let swipeAngle = "swipeAngle"
    static func swipeAction(_ direction: SwipeDirection) -> String { "swipeAction.\(direction.rawValue)" }
}

/// Every setting, shared by the menu and the settings window. Changes are saved and take
/// effect as they're made. Main thread only.
final class AppSettings: ObservableObject {
    static let sensitivityRange: ClosedRange<Double> = 0.25...4
    static let holdTimes: [Double] = [0.1, 0.15, 0.2, 0.3, 0.5]
    private static let middleClickKeyOff = "off"

    @Published var swipes = SwipeSettings() { didSet { save() } }
    @Published var swipeActions: [SwipeDirection: GestureAction] = [:] { didSet { save() } }
    /// nil turns key + click off.
    @Published var middleClickKey: MiddleClickKey? { didSet { save() } }
    @Published var threeFingerClick = true { didSet { save() } }
    @Published var threeFingerTap = false { didSet { save() } }
    @Published var mouseAutoScroll = true { didSet { save() } }
    @Published var threeFingerClickAutoScroll = false { didSet { save() } }
    @Published var threeFingerTapAutoScroll = false { didSet { save() } }
    @Published var reverseAutoScroll = false { didSet { save() } }
    @Published var sensitivity = 1.0 { didSet { save() } }
    @Published var holdTime = 0.15 { didSet { save() } }
    @Published var ignoredApps: Set<String> = [] { didSet { save() } }
    @Published var noAutoScrollApps: Set<String> = [] { didSet { save() } }
    @Published var iconVisible = true {
        didSet {
            defaults.set(!iconVisible, forKey: DefaultsKey.iconHidden)
            onIconVisibilityChange?(iconVisible)
        }
    }

    // Reported by the app, not saved.
    @Published var accessibilityGranted = false
    @Published var lastSwipe: SwipeEvent?

    var onIconVisibilityChange: ((Bool) -> Void)?

    private let defaults = UserDefaults.standard
    private let eventTap: EventTapManager
    private let trackpad: TrackpadManager
    private var loaded = false
    /// Held while swipes are on, so App Nap can't delay acting on one.
    private var swipeActivity: NSObjectProtocol?

    var trackpadAvailable: Bool { trackpad.isAvailable }
    var wasIconHidden: Bool { defaults.bool(forKey: DefaultsKey.iconHidden) }

    init(eventTap: EventTapManager, trackpad: TrackpadManager) {
        self.eventTap = eventTap
        self.trackpad = trackpad
        load()
        loaded = true
        save()
    }

    // MARK: Start at login

    var startsAtLogin: Bool { SMAppService.mainApp.status == .enabled }

    func setStartsAtLogin(_ enabled: Bool) {
        let service = SMAppService.mainApp
        do {
            if enabled {
                try service.register()
            } else {
                try service.unregister()
            }
        } catch {
            let alert = NSAlert(error: error)
            alert.messageText = "Could not change Start at Login"
            alert.runModal()
        }
        if service.status == .requiresApproval {
            SMAppService.openSystemSettingsLoginItems()
        }
        objectWillChange.send()
    }

    // MARK: Loading and saving

    private func load() {
        defaults.register(defaults: [
            DefaultsKey.mouseAutoScroll: true,
            DefaultsKey.autoScrollSensitivity: 1.0,
            DefaultsKey.autoScrollHoldTime: 0.15,
            DefaultsKey.threeFingerClick: true,
            DefaultsKey.swipesEnabled: true,
            DefaultsKey.swipeDistance: SwipeSettings().distance,
            DefaultsKey.swipeAngle: SwipeSettings().angle,
        ])
        migrateTrackpadAutoScroll()

        func clamped<T: Comparable>(_ value: T, _ range: ClosedRange<T>) -> T {
            min(max(value, range.lowerBound), range.upperBound)
        }
        swipes = SwipeSettings(
            enabled: defaults.bool(forKey: DefaultsKey.swipesEnabled),
            distance: clamped(defaults.float(forKey: DefaultsKey.swipeDistance), SwipeSettings.distanceRange),
            angle: clamped(defaults.float(forKey: DefaultsKey.swipeAngle), SwipeSettings.angleRange)
        )
        swipeActions = Dictionary(uniqueKeysWithValues: SwipeDirection.allCases.map { direction in
            let stored = defaults.string(forKey: DefaultsKey.swipeAction(direction)).flatMap(GestureAction.init(storedValue:))
            return (direction, stored ?? .defaultAction(for: direction))
        })
        middleClickKey = loadMiddleClickKey()
        threeFingerClick = defaults.bool(forKey: DefaultsKey.threeFingerClick)
        threeFingerTap = defaults.bool(forKey: DefaultsKey.threeFingerTap)
        mouseAutoScroll = defaults.bool(forKey: DefaultsKey.mouseAutoScroll)
        threeFingerClickAutoScroll = defaults.bool(forKey: DefaultsKey.threeFingerClickAutoScroll)
        threeFingerTapAutoScroll = defaults.bool(forKey: DefaultsKey.threeFingerTapAutoScroll)
        reverseAutoScroll = defaults.bool(forKey: DefaultsKey.reverseAutoScroll)
        sensitivity = clamped(defaults.double(forKey: DefaultsKey.autoScrollSensitivity), Self.sensitivityRange)
        holdTime = defaults.double(forKey: DefaultsKey.autoScrollHoldTime)
        ignoredApps = Set(defaults.stringArray(forKey: DefaultsKey.ignoredApps) ?? [])
        noAutoScrollApps = Set(defaults.stringArray(forKey: DefaultsKey.noAutoScrollApps) ?? [])
    }

    private func save() {
        guard loaded else { return }
        defaults.set(swipes.enabled, forKey: DefaultsKey.swipesEnabled)
        defaults.set(swipes.distance, forKey: DefaultsKey.swipeDistance)
        defaults.set(swipes.angle, forKey: DefaultsKey.swipeAngle)
        for (direction, action) in swipeActions {
            defaults.set(action.storedValue, forKey: DefaultsKey.swipeAction(direction))
        }
        defaults.set(middleClickKey?.rawValue ?? Self.middleClickKeyOff, forKey: DefaultsKey.middleClickKey)
        defaults.set(threeFingerClick, forKey: DefaultsKey.threeFingerClick)
        defaults.set(threeFingerTap, forKey: DefaultsKey.threeFingerTap)
        defaults.set(mouseAutoScroll, forKey: DefaultsKey.mouseAutoScroll)
        defaults.set(threeFingerClickAutoScroll, forKey: DefaultsKey.threeFingerClickAutoScroll)
        defaults.set(threeFingerTapAutoScroll, forKey: DefaultsKey.threeFingerTapAutoScroll)
        defaults.set(reverseAutoScroll, forKey: DefaultsKey.reverseAutoScroll)
        defaults.set(sensitivity, forKey: DefaultsKey.autoScrollSensitivity)
        defaults.set(holdTime, forKey: DefaultsKey.autoScrollHoldTime)
        defaults.set(Array(ignoredApps), forKey: DefaultsKey.ignoredApps)
        defaults.set(Array(noAutoScrollApps), forKey: DefaultsKey.noAutoScrollApps)
        apply()
    }

    private func apply() {
        eventTap.middleClickKey = middleClickKey
        eventTap.threeFingerClickEnabled = threeFingerClick
        eventTap.threeFingerTapEnabled = threeFingerTap
        eventTap.mouseAutoScrollEnabled = mouseAutoScroll
        eventTap.threeFingerClickAutoScrollEnabled = threeFingerClickAutoScroll
        eventTap.threeFingerTapAutoScrollEnabled = threeFingerTapAutoScroll
        eventTap.autoScroll.reverseDirection = reverseAutoScroll
        eventTap.autoScroll.sensitivity = CGFloat(sensitivity)
        eventTap.holdTime = holdTime
        eventTap.ignoredBundleIDs = ignoredApps
        eventTap.noAutoScrollBundleIDs = noAutoScrollApps

        let recognizeTaps = threeFingerTap || threeFingerTapAutoScroll
        let watchClicks = threeFingerClick || threeFingerClickAutoScroll
        trackpad.tapEnabled = recognizeTaps
        trackpad.swipeSettings = swipes
        trackpad.setRunning(recognizeTaps || watchClicks || swipes.enabled)

        if swipes.enabled, swipeActivity == nil {
            swipeActivity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Trackpad swipes")
        } else if !swipes.enabled, let activity = swipeActivity {
            ProcessInfo.processInfo.endActivity(activity)
            swipeActivity = nil
        }
    }

    private func loadMiddleClickKey() -> MiddleClickKey? {
        if let stored = defaults.string(forKey: DefaultsKey.middleClickKey) {
            return MiddleClickKey(rawValue: stored)
        }

        // Carry over the earlier checkbox-based settings; a saved combination keeps its first key.
        var key: MiddleClickKey? = .fn
        if defaults.object(forKey: DefaultsKey.legacyClickModifiers) != nil {
            let flags = CGEventFlags(rawValue: UInt64(truncatingIfNeeded: defaults.integer(forKey: DefaultsKey.legacyClickModifiers)))
            key = MiddleClickKey.allCases.first { flags.contains($0.flag) } ?? .fn
        }
        if defaults.object(forKey: DefaultsKey.legacyClickEnabled) != nil, !defaults.bool(forKey: DefaultsKey.legacyClickEnabled) {
            key = nil
        }
        defaults.removeObject(forKey: DefaultsKey.legacyClickEnabled)
        defaults.removeObject(forKey: DefaultsKey.legacyClickModifiers)
        return key
    }

    /// The old single Trackpad switch becomes Three-Finger Click, leaving taps as middle clicks for links.
    private func migrateTrackpadAutoScroll() {
        guard defaults.object(forKey: DefaultsKey.legacyTrackpadAutoScroll) != nil else { return }
        defaults.set(defaults.bool(forKey: DefaultsKey.legacyTrackpadAutoScroll), forKey: DefaultsKey.threeFingerClickAutoScroll)
        defaults.removeObject(forKey: DefaultsKey.legacyTrackpadAutoScroll)
    }
}
