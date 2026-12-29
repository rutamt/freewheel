import AppKit
import ApplicationServices

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private static let permissionPollInterval: TimeInterval = 2
    private static let permissionChangeDelay: TimeInterval = 0.5

    private let trackpad = TrackpadManager.shared
    private lazy var eventTap = EventTapManager(trackpad: trackpad)
    private lazy var settings = AppSettings(eventTap: eventTap, trackpad: trackpad)
    private let gesturePerformer = GestureActionPerformer()

    private var statusItem: NSStatusItem!
    private var permissionTimer: Timer?
    private var settingsWindow: SettingsWindowController?
    private var frontmostBundleID: String?

    func applicationDidFinishLaunching(_ notification: Notification) {
        setUpStatusItem()
        settings.onIconVisibilityChange = { [weak self] visible in
            self?.statusItem.isVisible = visible
        }
        eventTap.onToggleIconShortcut = { [weak self] in
            self?.settings.iconVisible.toggle()
        }
        trackpad.onThreeFingerTap = { [weak self] in
            self?.eventTap.handleThreeFingerTap()
        }
        trackpad.onSwipe = { [weak self] event in
            self?.handleSwipe(event)
        }

        // The hidden state is only honored when there is still a way back: without Accessibility
        // the shortcut is dead, and without a login item this launch came from the user opening us.
        settings.iconVisible = !(settings.wasIconHidden && settings.startsAtLogin && AXIsProcessTrusted())

        // Posted whenever any app's Accessibility access changes, including ours being revoked.
        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(accessibilityDidChange),
            name: NSNotification.Name("com.apple.accessibility.api"),
            object: nil
        )
        refreshPermissionState()

        if CommandLine.arguments.contains("--settings") {
            showSettings()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        settings.iconVisible = true
        // The button needs a run loop pass to be laid out after becoming visible.
        DispatchQueue.main.async { [weak self] in
            self?.statusItem.button?.performClick(nil)
        }
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        eventTap.stop()
        trackpad.setRunning(false)
    }

    private func handleSwipe(_ event: SwipeEvent) {
        if let settingsWindow, settingsWindow.isInFront {
            settings.lastSwipe = event
            return
        }
        guard case .swipe(let direction) = event, let action = settings.swipeActions[direction],
              eventTap.isRunning, !eventTap.isFrontmostAppIgnored() else { return }
        gesturePerformer.perform(action)
    }

    // MARK: Menu

    private func setUpStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = Self.loadMenuBarImage()
        statusItem.button?.toolTip = "FreeWheel"

        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        statusItem.menu = menu
    }

    private static func loadMenuBarImage() -> NSImage? {
        let image = Bundle.main.url(forResource: "MenuBarIcon", withExtension: "pdf").flatMap(NSImage.init(contentsOf:))
            ?? NSImage(systemSymbolName: "computermouse", accessibilityDescription: "FreeWheel")
        image?.size = NSSize(width: 18, height: 18)
        image?.isTemplate = true
        return image
    }

    /// Built afresh each time, since most of it depends on settings and the frontmost app.
    func menuNeedsUpdate(_ menu: NSMenu) {
        refreshPermissionState()
        menu.removeAllItems()

        @discardableResult
        func add(_ title: String, _ action: Selector, key: String = "", checked: Bool = false) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.target = self
            item.state = checked ? .on : .off
            menu.addItem(item)
            return item
        }

        if !settings.accessibilityGranted {
            add("Allow Accessibility Access…", #selector(requestAccessibility))
            menu.addItem(.separator())
        }

        add("Four-Finger Swipes", #selector(toggleSwipes), checked: settings.swipes.enabled).isEnabled = trackpad.isAvailable
        add("Mouse Wheel Auto-Scroll", #selector(toggleMouseAutoScroll), checked: settings.mouseAutoScroll)

        let frontmost = NSWorkspace.shared.frontmostApplication
        frontmostBundleID = frontmost?.bundleIdentifier
        if let bundleID = frontmostBundleID {
            let name = frontmost?.localizedName ?? "This App"
            let ignored = settings.ignoredApps.contains(bundleID)
            menu.addItem(.separator())
            add("Use FreeWheel in \(name)", #selector(toggleIgnoreFrontmost), checked: !ignored)
            add("Use Auto-Scroll in \(name)", #selector(toggleNoAutoScrollFrontmost), checked: !ignored && !settings.noAutoScrollApps.contains(bundleID))
                .isEnabled = !ignored
        }

        menu.addItem(.separator())
        add("Settings…", #selector(showSettings), key: ",")
        add("Hide Menu Bar Icon", #selector(hideIcon)).toolTip = "Open FreeWheel again or press fn + Control + Option + M to bring the icon back."
        add("Quit FreeWheel", #selector(NSApplication.terminate(_:)), key: "q").target = NSApp
    }

    // MARK: Accessibility

    @objc private func requestAccessibility() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        refreshPermissionState()
    }

    @objc private func accessibilityDidChange() {
        // The notification lands slightly before the new value is readable.
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.permissionChangeDelay) { [weak self] in
            self?.refreshPermissionState()
        }
    }

    private func refreshPermissionState() {
        let trusted = AXIsProcessTrusted()
        if trusted {
            eventTap.start()
        } else {
            eventTap.stop()
        }
        if settings.accessibilityGranted != trusted {
            settings.accessibilityGranted = trusted
        }

        // Polling exists only for the wait on the user; once the tap is live this costs nothing.
        if trusted && eventTap.isRunning {
            permissionTimer?.invalidate()
            permissionTimer = nil
        } else if permissionTimer == nil {
            let timer = Timer(timeInterval: Self.permissionPollInterval, repeats: true) { [weak self] _ in
                self?.refreshPermissionState()
            }
            timer.tolerance = 1
            RunLoop.main.add(timer, forMode: .common)
            permissionTimer = timer
        }
    }

    // MARK: Actions

    @objc private func showSettings() {
        if settingsWindow == nil {
            settingsWindow = SettingsWindowController(settings: settings)
        }
        settingsWindow?.show()
    }

    @objc private func hideIcon() {
        settings.iconVisible = false
    }

    @objc private func toggleSwipes() {
        settings.swipes.enabled.toggle()
    }

    @objc private func toggleMouseAutoScroll() {
        settings.mouseAutoScroll.toggle()
    }

    @objc private func toggleIgnoreFrontmost() {
        guard let bundleID = frontmostBundleID else { return }
        settings.ignoredApps.formSymmetricDifference([bundleID])
    }

    @objc private func toggleNoAutoScrollFrontmost() {
        guard let bundleID = frontmostBundleID else { return }
        settings.noAutoScrollApps.formSymmetricDifference([bundleID])
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
