import AppKit
import SwiftUI

/// A standard Mac settings window with one toolbar tab per area.
final class SettingsWindowController: NSWindowController {
    init(settings: AppSettings) {
        let tabs = NSTabViewController()
        tabs.tabStyle = .toolbar

        func add<Content: View>(_ title: String, _ symbol: String, _ view: Content) {
            // The form's own height, so nothing scrolls and the window follows when rows come and go.
            let host = NSHostingController(rootView: view.frame(width: 520).fixedSize(horizontal: false, vertical: true))
            host.title = title
            host.sizingOptions = .preferredContentSize
            let item = NSTabViewItem(viewController: host)
            item.label = title
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
            tabs.addTabViewItem(item)
        }
        add("Swipes", "hand.draw", SwipesTab(settings: settings))
        add("Middle Click", "computermouse", MiddleClickTab(settings: settings))
        add("Auto-Scroll", "arrow.up.and.down.circle", AutoScrollTab(settings: settings))
        add("General", "gearshape", GeneralTab(settings: settings))

        let window = NSWindow(contentViewController: tabs)
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.center()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    var isInFront: Bool { window?.isKeyWindow == true }

    func show() {
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

/// Shown on every tab, because without the permission nothing here does anything.
private struct PermissionBanner: View {
    @ObservedObject var settings: AppSettings

    var body: some View {
        if !settings.accessibilityGranted {
            Section {
                HStack {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundColor(.orange)
                    Text("FreeWheel needs Accessibility access to work.")
                    Spacer()
                    Button("Open Settings") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
                    }
                }
            }
        }
    }
}

// MARK: Swipes

private struct SwipesTab: View {
    @ObservedObject var settings: AppSettings

    var body: some View {
        Form {
            PermissionBanner(settings: settings)
            Section {
                Toggle("Four-finger swipes", isOn: $settings.swipes.enabled)
                    .disabled(!settings.trackpadAvailable)
            }
            Section("Actions") {
                ForEach(SwipeDirection.allCases, id: \.self) { direction in
                    ActionRow(direction: direction, action: Binding(
                        get: { settings.swipeActions[direction] ?? .preset(.none) },
                        set: { settings.swipeActions[direction] = $0 }
                    ))
                }
            }
            .disabled(!settings.swipes.enabled)
            Section("Recognition") {
                SliderRow(
                    title: "Swipe distance", value: String(format: "%.0f%%", settings.swipes.distance * 100),
                    caption: "Lower fires sooner. Raise it if swipes fire by accident.",
                    selection: $settings.swipes.distance, range: SwipeSettings.distanceRange
                )
                SliderRow(
                    title: "Diagonal tolerance", value: String(format: "%.0f°", settings.swipes.angle),
                    caption: "Higher accepts more slanted swipes.",
                    selection: $settings.swipes.angle, range: SwipeSettings.angleRange
                )
            }
            .disabled(!settings.swipes.enabled)
            Section {
                Text(testResult).font(.headline)
            } header: {
                Text("Try it")
            } footer: {
                Text("While this window is in front, swipes are shown here and not performed.")
                    .font(.caption).foregroundColor(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private var testResult: String {
        switch settings.lastSwipe {
        case .swipe(let direction):
            return "✓ \(direction.title): \((settings.swipeActions[direction] ?? .preset(.none)).title)"
        case .missed(let reason):
            return "✗ \(reason)"
        case nil:
            return "Swipe with four fingers"
        }
    }
}

private struct ActionRow: View {
    private static let custom = "custom"

    let direction: SwipeDirection
    @Binding var action: GestureAction

    var body: some View {
        HStack {
            Label(direction.title, systemImage: "arrow.\(direction.rawValue)")
            Spacer()
            if case .shortcut(let shortcut) = action {
                ShortcutRecorder(shortcut: shortcut) { action = .shortcut($0) }
                    .frame(width: 120)
            }
            Picker(direction.title, selection: choice) {
                Text(ActionPreset.none.title).tag(ActionPreset.none.rawValue)
                Text("Keyboard Shortcut…").tag(Self.custom)
                ForEach(ActionPreset.categories, id: \.name) { category in
                    Section(category.name) {
                        ForEach(category.presets, id: \.self) { preset in
                            Text(preset.title).tag(preset.rawValue)
                        }
                    }
                }
            }
            .labelsHidden()
            .fixedSize()
        }
    }

    private var choice: Binding<String> {
        Binding(
            get: {
                if case .preset(let preset) = action { return preset.rawValue }
                return Self.custom
            },
            set: { value in
                if value == Self.custom {
                    if case .preset = action { action = .shortcut(nil) }
                } else if let preset = ActionPreset(rawValue: value) {
                    action = .preset(preset)
                }
            }
        )
    }
}

/// A button that, once clicked, takes the next key combination pressed.
private struct ShortcutRecorder: NSViewRepresentable {
    let shortcut: Shortcut?
    let onRecord: (Shortcut) -> Void

    func makeNSView(context: Context) -> RecorderButton { RecorderButton() }

    func updateNSView(_ button: RecorderButton, context: Context) {
        button.shortcut = shortcut
        button.onRecord = onRecord
        button.refresh()
    }
}

private final class RecorderButton: NSButton {
    private static let escapeKeyCode: UInt16 = 53

    var shortcut: Shortcut?
    var onRecord: ((Shortcut) -> Void)?
    private var monitor: Any?
    private var observer: NSObjectProtocol?

    init() {
        super.init(frame: .zero)
        bezelStyle = .rounded
        target = self
        action = #selector(toggleRecording)
        toolTip = "Click, then press the shortcut. Escape cancels."
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    func refresh() {
        title = monitor != nil ? "Type keys…" : shortcut?.title ?? "Record"
    }

    @objc private func toggleRecording() {
        if monitor != nil {
            stopRecording()
            return
        }
        // A monitor sees ⌘W, ⌃⇥ and the like before the window can act on them.
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.record(event)
            return nil
        }
        observer = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: window, queue: .main) { [weak self] _ in
            self?.stopRecording()
        }
        refresh()
    }

    private func record(_ event: NSEvent) {
        var modifiers: Shortcut.Modifiers = []
        if event.modifierFlags.contains(.control) { modifiers.insert(.control) }
        if event.modifierFlags.contains(.option) { modifiers.insert(.option) }
        if event.modifierFlags.contains(.shift) { modifiers.insert(.shift) }
        if event.modifierFlags.contains(.command) { modifiers.insert(.command) }

        if event.keyCode != Self.escapeKeyCode || !modifiers.isEmpty {
            shortcut = Shortcut(Int(event.keyCode), modifiers)
            onRecord?(shortcut!)
        }
        stopRecording()
    }

    private func stopRecording() {
        monitor.map(NSEvent.removeMonitor)
        monitor = nil
        observer.map(NotificationCenter.default.removeObserver)
        observer = nil
        refresh()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { stopRecording() }
    }
}

private struct SliderRow<Value: BinaryFloatingPoint>: View where Value.Stride: BinaryFloatingPoint {
    let title: String
    let value: String
    let caption: String
    @Binding var selection: Value
    let range: ClosedRange<Value>

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                Text(value).foregroundColor(.secondary).monospacedDigit()
            }
            Slider(value: $selection, in: range) { Text(title) }.labelsHidden()
            Text(caption).font(.caption).foregroundColor(.secondary)
        }
    }
}

// MARK: Middle click

private struct MiddleClickTab: View {
    @ObservedObject var settings: AppSettings

    var body: some View {
        Form {
            PermissionBanner(settings: settings)
            Section("Mouse or trackpad") {
                Picker("Hold while clicking", selection: $settings.middleClickKey) {
                    Text("Off").tag(MiddleClickKey?.none)
                    ForEach(MiddleClickKey.allCases, id: \.self) { key in
                        Text(key.title).tag(Optional(key))
                    }
                }
            }
            Section("Trackpad") {
                Toggle("Three-finger click", isOn: $settings.threeFingerClick)
                Toggle("Three-finger tap", isOn: $settings.threeFingerTap)
            }
            .disabled(!settings.trackpadAvailable)
        }
        .formStyle(.grouped)
    }
}

// MARK: Auto-scroll

private struct AutoScrollTab: View {
    @ObservedObject var settings: AppSettings

    var body: some View {
        Form {
            PermissionBanner(settings: settings)
            Section("Start with") {
                Toggle("Mouse wheel click", isOn: $settings.mouseAutoScroll)
                Toggle("Three-finger click", isOn: $settings.threeFingerClickAutoScroll)
                    .disabled(!settings.trackpadAvailable)
                Toggle("Three-finger tap", isOn: $settings.threeFingerTapAutoScroll)
                    .disabled(!settings.trackpadAvailable)
            }
            Section("Behavior") {
                Picker("Wheel hold time", selection: $settings.holdTime) {
                    ForEach(AppSettings.holdTimes, id: \.self) { seconds in
                        Text("\(seconds.formatted()) s").tag(seconds)
                    }
                }
                Toggle("Reverse direction", isOn: $settings.reverseAutoScroll)
                // A log scale puts 1x in the middle.
                SliderRow(
                    title: "Speed", value: String(format: "%.2fx", settings.sensitivity),
                    caption: "How fast the page scrolls for a given cursor distance.",
                    selection: Binding(get: { log2(settings.sensitivity) }, set: { settings.sensitivity = pow(2, $0) }),
                    range: log2(AppSettings.sensitivityRange.lowerBound)...log2(AppSettings.sensitivityRange.upperBound)
                )
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: General

private struct GeneralTab: View {
    @ObservedObject var settings: AppSettings

    var body: some View {
        Form {
            PermissionBanner(settings: settings)
            Section {
                Toggle("Start at login", isOn: Binding(get: { settings.startsAtLogin }, set: settings.setStartsAtLogin))
                Toggle(isOn: $settings.iconVisible) {
                    Text("Show menu bar icon")
                    Text("When hidden, open FreeWheel again or press fn ⌃⌥M to bring it back.")
                }
            }
            AppList(title: "Turn FreeWheel off in", apps: $settings.ignoredApps)
            AppList(title: "Turn auto-scroll off in", apps: $settings.noAutoScrollApps)
        }
        .formStyle(.grouped)
    }
}

private struct AppList: View {
    private static let maxRows = 4

    let title: String
    @Binding var apps: Set<String>

    var body: some View {
        Section(title) {
            // The window grows with its content, so a long list has to scroll by itself.
            if apps.count > Self.maxRows {
                ScrollView {
                    VStack(spacing: 10) { rows }.padding(.trailing, 12)
                }
                .frame(height: 150)
            } else {
                rows
            }
            Button("Add App…", action: addApp)
        }
    }

    private var rows: some View {
        ForEach(apps.sorted(), id: \.self) { bundleID in
            HStack {
                Text(name(of: bundleID))
                Spacer()
                Button {
                    apps.remove(bundleID)
                } label: {
                    Image(systemName: "minus.circle")
                }
                .buttonStyle(.borderless)
                .help("Remove")
            }
        }
    }

    private func name(of bundleID: String) -> String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return bundleID }
        return FileManager.default.displayName(atPath: url.path)
    }

    private func addApp() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        guard panel.runModal() == .OK, let url = panel.url, let bundleID = Bundle(url: url)?.bundleIdentifier else { return }
        apps.insert(bundleID)
    }
}
