import AppKit
import ServiceManagement
import SwiftUI

enum SettingsTab: String, CaseIterable {
    case general, display, alerts, awake, account
    var title: String { ["General", "Display", "Alerts", "Keep Awake", "Account"][index] }
    var symbol: String { ["gearshape", "menubar.rectangle", "bell", "sun.max", "person.crop.circle"][index] }
    var index: Int { SettingsTab.allCases.firstIndex(of: self)! }
}

/// A classic toolbar-tab preferences window. Built on demand and released when closed.
@MainActor
final class SettingsWindowController: NSWindowController, NSToolbarDelegate, NSWindowDelegate {
    private let store: UsageStore
    private let awake: KeepAwake
    private let updater: Updater
    private let resync: () -> Void
    private let installUpdate: () -> Void
    private var tab: SettingsTab = .general
    var onClose: (() -> Void)?

    init(store: UsageStore, awake: KeepAwake, updater: Updater, resync: @escaping () -> Void, installUpdate: @escaping () -> Void) {
        self.store = store
        self.awake = awake
        self.updater = updater
        self.resync = resync
        self.installUpdate = installUpdate
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 520),
                         styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: true)
        w.isReleasedWhenClosed = false
        w.toolbarStyle = .preference
        super.init(window: w)
        w.delegate = self
        let tb = NSToolbar(identifier: "AlpineSettings")
        tb.delegate = self
        tb.displayMode = .iconAndLabel
        tb.selectedItemIdentifier = NSToolbarItem.Identifier(tab.rawValue)
        w.toolbar = tb
        show(tab)
        w.center()
    }

    required init?(coder: NSCoder) { fatalError() }

    func show(_ t: SettingsTab) {
        tab = t
        window?.title = t.title
        window?.toolbar?.selectedItemIdentifier = NSToolbarItem.Identifier(t.rawValue)
        let view = SettingsContent(tab: t, store: store, awake: awake, prefs: Prefs.shared, updater: updater,
                                   resync: resync, installUpdate: installUpdate)
        window?.contentViewController = NSHostingController(rootView: view)
        window?.setContentSize(NSSize(width: 600, height: 520))
    }

    @objc private func select(_ sender: NSToolbarItem) {
        if let t = SettingsTab(rawValue: sender.itemIdentifier.rawValue) { show(t) }
    }

    func windowWillClose(_ notification: Notification) { onClose?() }

    // MARK: Toolbar

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        SettingsTab.allCases.map { NSToolbarItem.Identifier($0.rawValue) }
    }
    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { toolbarAllowedItemIdentifiers(toolbar) }
    func toolbarSelectableItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { toolbarAllowedItemIdentifiers(toolbar) }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        guard let t = SettingsTab(rawValue: id.rawValue) else { return nil }
        let item = NSToolbarItem(itemIdentifier: id)
        item.label = t.title
        item.image = NSImage(systemSymbolName: t.symbol, accessibilityDescription: t.title)
        item.target = self
        item.action = #selector(select(_:))
        return item
    }
}

// MARK: - SwiftUI content

struct SettingsContent: View {
    let tab: SettingsTab
    let store: UsageStore
    let awake: KeepAwake
    @Bindable var prefs: Prefs
    var updater: Updater? = nil
    var resync: () -> Void = {}
    var installUpdate: () -> Void = {}

    var body: some View {
        Form {
            switch tab {
            case .general: general
            case .display: display
            case .alerts: alerts
            case .awake: keepAwake
            case .account: account
            }
        }
        .formStyle(.grouped)
        .tint(Color(nsColor: prefs.accent))
        .frame(width: 600, height: 520)
    }

    // MARK: General

    @State private var loginError: String?

    @ViewBuilder private var general: some View {
        Section("Startup") {
            Toggle("Launch at login", isOn: Binding(
                get: { SMAppService.mainApp.status == .enabled },
                set: { on in
                    do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }; loginError = nil }
                    catch { loginError = "Couldn't change this. Move Alpine to Applications and try again." }
                }))
            if let loginError { Text(loginError).font(.caption).foregroundStyle(.secondary) }
            Toggle("Show in Dock", isOn: $prefs.showInDock)
            Toggle(isOn: $prefs.hotkeyEnabled) {
                HStack { Text("Open popover with shortcut"); Spacer(); KeyCap("⌥ ⌘ A") }
            }
        }
        Section("Refresh") {
            Picker("Refresh every", selection: $prefs.refreshIndex) {
                ForEach(Prefs.refreshOptions.indices, id: \.self) { Text(Prefs.refreshOptions[$0].0).tag($0) }
            }.pickerStyle(.segmented)
            Toggle(isOn: $prefs.pauseWhenIdle) {
                Text("Pause while the Mac is idle")
                Text("Resumes as soon as you're back, or while keep-awake is holding. Smart checks every 5 min while Claude is in use and every 20 min otherwise; Anthropic limits how often this data can be read.")
            }
            Picker("Time format", selection: $prefs.use24h) {
                Text("12-hour").tag(false); Text("24-hour").tag(true)
            }.pickerStyle(.segmented)
        }
        Section("Footprint") {
            TimelineView(.periodic(from: .now, by: 5)) { _ in
                LabeledContent {
                    StatusDot(text: "\(String(format: "%.1f", Footprint.megabytes())) MB in memory", color: .alpineGood)
                } label: {
                    Text("Alpine right now")
                    Text("Built native, with no web views or helpers")
                }
            }
        }
    }

    // MARK: Display

    @ViewBuilder private var display: some View {
        Section("Menu bar") {
            Picker("Style", selection: $prefs.style) {
                ForEach(BarStyle.allCases) { Text($0.label).tag($0) }
            }.pickerStyle(.segmented)
            Toggle("Show reset countdown", isOn: $prefs.showCountdown)
            Toggle(isOn: $prefs.colorOnlyPastThresholds) {
                Text("Colour only past thresholds")
                Text("Stays monochrome until 75%")
            }
            Picker("Shrink to icon below", selection: $prefs.shrinkIndex) {
                ForEach(Prefs.shrinkOptions.indices, id: \.self) { Text(Prefs.shrinkOptions[$0].0).tag($0) }
            }.pickerStyle(.segmented)
        }
        Section("Popover") {
            Toggle("Show 7-day history", isOn: $prefs.showHistory)
            Toggle("Show per-model weekly limits", isOn: $prefs.showOpus)
            Picker("Appearance", selection: $prefs.appearance) {
                ForEach(AppearanceChoice.allCases) { Text($0.label).tag($0) }
            }.pickerStyle(.segmented)
            LabeledContent("Accent") {
                HStack(spacing: 10) {
                    ForEach(Prefs.accentHex.indices, id: \.self) { i in
                        let c = Color(nsColor: NSColor(hex: Prefs.accentHex[i]))
                        Button { prefs.accentIndex = i } label: {
                            Circle().fill(c).frame(width: 18, height: 18)
                                .overlay(Circle().stroke(c, lineWidth: 2).padding(-4).opacity(prefs.accentIndex == i ? 1 : 0))
                                .padding(4)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(["Blue", "Teal", "Violet", "Graphite"][i])
                    }
                }
            }
        }
    }

    // MARK: Alerts

    @ViewBuilder private var alerts: some View {
        Section("Session (5-hour)") {
            LabeledContent("Notify at") { Chips(options: Prefs.sessionThresholds, selection: $prefs.sessionAlerts, accent: prefs.accent) }
            Toggle(isOn: $prefs.paceWarning) {
                Text("Pace warning")
                Text("When you're on track to hit the limit before it resets")
            }
            Toggle(isOn: $prefs.freshSessionAlert) {
                Text("Fresh session")
                Text("Tell me when a new window starts")
            }
        }
        Section("Weekly") {
            LabeledContent("Notify at") { Chips(options: Prefs.weeklyThresholds, selection: $prefs.weeklyAlerts, accent: prefs.accent) }
            Toggle("Weekly reset", isOn: $prefs.weeklyResetAlert)
        }
        Section("Delivery") {
            Toggle("Keep awake released", isOn: $prefs.awakeReleasedAlert)
            Toggle("Play sound", isOn: $prefs.alertSound)
            Button("Open Notification Settings…") {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!)
            }
        }
    }

    // MARK: Keep awake

    @ViewBuilder private var keepAwake: some View {
        Section("Mode") {
            Picker("Keep the Mac awake", selection: $prefs.awakeMode) {
                ForEach(AwakeMode.allCases) { Text($0.label).tag($0) }
            }.pickerStyle(.segmented)
            LabeledContent("Right now") {
                StatusDot(text: awake.statusText, color: awake.isHolding ? .alpineAwake : .tertiaryLabelColor)
            }
        }
        Section("Smart triggers") {
            Toggle(isOn: $prefs.trigClaudeWorking) {
                Text("Claude Code is working")
                Text("A Claude Code process is running and writing to its session")
            }
            Toggle(isOn: $prefs.trigClaudeAny) {
                Text("Any Claude Code process")
                Text("Stay awake while Claude Code is open, even when idle")
            }
            Toggle(isOn: $prefs.trigBuildTools) {
                Text("Build and dev tools")
                Text("While any of these processes run")
            }
            if prefs.trigBuildTools {
                TextField("Process names", text: $prefs.buildTools, axis: .vertical)
                    .lineLimit(1...3).font(.system(size: 12, design: .monospaced))
            }
        }
        Section("Limits") {
            Toggle("Let the display sleep", isOn: $prefs.letDisplaySleep)
            Picker("Release after idle", selection: $prefs.graceIndex) {
                ForEach(Prefs.graceOptions.indices, id: \.self) { Text(Prefs.graceOptions[$0].0).tag($0) }
            }.pickerStyle(.segmented)
            Picker("Stop below battery", selection: $prefs.batteryIndex) {
                ForEach(Prefs.batteryOptions.indices, id: \.self) { Text(Prefs.batteryOptions[$0].0).tag($0) }
            }.pickerStyle(.segmented)
            Picker("Maximum hold", selection: $prefs.maxHoldIndex) {
                ForEach(Prefs.maxHoldOptions.indices, id: \.self) { Text(Prefs.maxHoldOptions[$0].0).tag($0) }
            }.pickerStyle(.segmented)
        }
    }

    // MARK: Status line bridge

    @State private var bridge = StatusLineBridge.status()
    @State private var bridgeError: String?

    private var connectionText: String {
        switch store.connection {
        case .checking: return "Checking…"
        case .connected: return "Connected"
        case .rateLimited(let until): return "Connected · next check in \(Fmt.countdown(to: until))"
        case .signedOut: return "Not signed in"
        case .offline: return "Offline"
        case .error: return "Error"
        }
    }

    private var connectionColor: NSColor {
        switch store.connection {
        case .connected: return .alpineGood
        case .rateLimited, .checking: return .alpineWarning
        default: return .alpineCritical
        }
    }

    @ViewBuilder private var bridgeRow: some View {
        LabeledContent {
            switch bridge {
            case .installed:
                HStack(spacing: 10) {
                    StatusDot(text: store.bridgeIsLive ? "Live · \(Fmt.ago(store.bridgeLastSeen))" : "Waiting for Claude Code",
                              color: store.bridgeIsLive ? .alpineGood : .tertiaryLabelColor)
                    Button("Remove") { run { try StatusLineBridge.uninstall() } }
                }
            case .available:
                Button("Set Up") { run { try StatusLineBridge.install() } }.buttonStyle(.borderedProminent)
            case .manual, .noStatusLine:
                Text("Manual setup").foregroundStyle(.secondary)
            }
        } label: {
            Text("Live numbers from Claude Code")
            switch bridge {
            case .installed(let p), .available(let p):
                Text("Adds one line to \((p as NSString).abbreviatingWithTildeInPath) so Claude Code hands Alpine its usage directly. No extra requests to Anthropic.")
            case .manual(let p):
                Text("Couldn't edit \((p as NSString).abbreviatingWithTildeInPath) automatically. See the README for the one line to add.")
            case .noStatusLine:
                Text("Claude Code has no status line set up. See the README to add one.")
            }
            if let bridgeError { Text(bridgeError).foregroundStyle(Color(nsColor: .alpineCritical)) }
        }
    }

    private func run(_ action: () throws -> Void) {
        do { try action(); bridgeError = nil } catch { bridgeError = error.localizedDescription }
        bridge = StatusLineBridge.status()
    }

    // MARK: Updates

    @ViewBuilder private func updatesSection(_ u: Updater) -> some View {
        Section("Updates") {
            LabeledContent("Version", value: AppInfo.version)
            Toggle(isOn: $prefs.autoUpdate) {
                Text("Check for updates automatically")
                Text("Once a day, from GitHub releases")
            }
            LabeledContent {
                HStack(spacing: 10) {
                    if u.isBusy { ProgressView().controlSize(.small) }
                    if u.availableVersion != nil {
                        Button("Install & Relaunch", action: installUpdate).buttonStyle(.borderedProminent)
                    }
                    Button("Check Now") { Task { await u.check(userInitiated: true) } }.disabled(u.isBusy)
                }
            } label: {
                Text(updateTitle(u))
                Text(updateDetail(u))
            }
        }
    }

    private func updateTitle(_ u: Updater) -> String {
        switch u.state {
        case .idle: return "Updates"
        case .checking: return "Checking…"
        case .upToDate: return "Alpine is up to date"
        case .available(let v): return "Alpine \(v) is available"
        case .downloading: return "Downloading update…"
        case .installing: return "Installing — Alpine will relaunch"
        case .failed: return "Couldn't check for updates"
        }
    }

    private func updateDetail(_ u: Updater) -> String {
        if case .failed(let m) = u.state { return m }
        return "Last checked \(Fmt.ago(u.lastChecked))"
    }

    // MARK: Account

    @State private var confirmReset = false

    @ViewBuilder private var account: some View {
        Section("Data source") {
            LabeledContent {
                StatusDot(text: connectionText, color: connectionColor)
            } label: {
                Text("Claude Code login")
                Text("Read from the macOS Keychain; Alpine never stores or changes it")
            }
            if let e = store.errorMessage { Text(e).font(.caption).foregroundStyle(.secondary) }
            bridgeRow
            LabeledContent("Plan", value: store.plan ?? "—")
            LabeledContent("Last updated", value: Fmt.ago(store.snapshot?.fetchedAt))
            LabeledContent {
                Button(store.isRefreshing ? "Syncing…" : "RESYNC", action: resync).disabled(store.isRefreshing)
            } label: {
                Text("Resync")
                Text("Re-read your Claude Code login and fetch fresh numbers. Use after signing in again or switching accounts.")
            }
        }
        if let updater { updatesSection(updater) }
        Section("Privacy") {
            LabeledContent("Usage data") { StatusDot(text: "Stays on this Mac · no analytics", color: .alpineGood) }
        }
        Section("About") {
            Link("Alpine on GitHub", destination: URL(string: "https://github.com/hxous11/alpine")!)
            Button("Reset all settings…") { confirmReset = true }
                .confirmationDialog("Reset all Alpine settings to their defaults?", isPresented: $confirmReset) {
                    Button("Reset", role: .destructive) { prefs.resetAll() }
                }
        }
    }
}

// MARK: - Small components

struct KeyCap: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.system(size: 12, weight: .semibold)).monospacedDigit()
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 6))
    }
}

struct StatusDot: View {
    let text: String
    let color: NSColor
    var body: some View {
        HStack(spacing: 7) {
            Circle().fill(Color(nsColor: color)).frame(width: 8, height: 8)
            Text(text).foregroundStyle(.secondary).lineLimit(2).multilineTextAlignment(.trailing)
        }
    }
}

struct Chips: View {
    let options: [Int]
    @Binding var selection: Set<Int>
    let accent: NSColor
    var body: some View {
        HStack(spacing: 6) {
            ForEach(options, id: \.self) { v in
                let on = selection.contains(v)
                Button {
                    if on { selection.remove(v) } else { selection.insert(v) }
                } label: {
                    Text("\(v)%").font(.system(size: 12, weight: .semibold)).monospacedDigit()
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .foregroundStyle(on ? Color.white : Color.primary.opacity(0.75))
                        .background(on ? Color(nsColor: accent) : Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}

enum Footprint {
    /// Physical memory footprint, the number Activity Monitor shows as "Memory".
    static func megabytes() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return kr == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : 0
    }
}
