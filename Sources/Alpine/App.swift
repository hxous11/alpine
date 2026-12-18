import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private let prefs = Prefs.shared
    private let store = UsageStore()
    private let awake = KeepAwake()
    private let notifier = Notifier()
    private let hotkey = Hotkey()
    private let updater = Updater()
    private var status: StatusItemController!
    private var popover: NSPopover?
    private var settings: SettingsWindowController?
    private var timer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        status = StatusItemController(target: self, action: #selector(statusClicked))
        store.onUpdate = { [weak self] old, new in
            History.record(new.weekly)
            self?.notifier.process(old: old, new: new)
            self?.redraw()
        }
        awake.onRelease = { [weak self] in self?.notifier.awakeReleased() }
        Hotkey.action = { [weak self] in self?.togglePopover() }
        updater.onFound = { [weak self] v in self?.notifier.updateAvailable(v) }

        applyPrefs()
        observePrefs()
        notifier.requestPermission()

        // One shared, coalesced tick drives refresh, keep-awake and the menu bar countdown.
        let t = Timer(timeInterval: 15, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        t.tolerance = 5
        RunLoop.main.add(t, forMode: .common)
        timer = t

        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if self?.store.canRefreshNow(maxAge: 180) == true { self?.refresh(force: true) } }
        }

        tick() // fetches only if the saved numbers are older than the schedule allows
    }

    func applicationWillTerminate(_ notification: Notification) { awake.shutdown() }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openSettings()
        return false
    }

    // MARK: Loop

    private func tick() {
        store.ingestBridge()
        awake.evaluate()
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
        let paused = prefs.pauseWhenIdle && idle > 300 && !awake.isHolding
        let active = awake.claudeCount > 0 || awake.recentlyActive
        if !paused && store.shouldRefresh(interval: prefs.refreshInterval, active: active) { refresh() }
        updater.checkIfDue()
        redraw()
    }

    private func refresh(force: Bool = false) {
        Task { await store.refresh(force: force); redraw() }
    }

    /// RESYNC: re-read the login, clear errors and backoff, fetch fresh, re-check keep-awake.
    private func resync() {
        Task {
            await store.resync()
            if let w = store.snapshot?.weekly { History.record(w) }
            awake.evaluate()
            redraw()
        }
    }

    private func installUpdate() {
        Task { await updater.installAvailable() }
    }

    private func redraw() { status.update(store: store, awake: awake) }

    // MARK: Preferences

    private func applyPrefs() {
        NSApp.appearance = prefs.appearance.nsAppearance
        let policy: NSApplication.ActivationPolicy = prefs.showInDock ? .regular : .accessory
        if NSApp.activationPolicy() != policy { NSApp.setActivationPolicy(policy) }
        hotkey.setEnabled(prefs.hotkeyEnabled)
    }

    private func observePrefs() {
        withObservationTracking {
            _ = prefs.appearance; _ = prefs.showInDock; _ = prefs.hotkeyEnabled; _ = prefs.style
            _ = prefs.showCountdown; _ = prefs.colorOnlyPastThresholds; _ = prefs.shrinkIndex
            _ = prefs.accentIndex; _ = prefs.use24h; _ = prefs.awakeMode; _ = prefs.trigClaudeWorking
            _ = prefs.trigClaudeAny; _ = prefs.trigBuildTools; _ = prefs.letDisplaySleep; _ = prefs.batteryIndex
            _ = prefs.maxHoldIndex; _ = prefs.graceIndex
        } onChange: { [weak self] in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.applyPrefs()
                    self.awake.evaluate()
                    self.redraw()
                    self.observePrefs()
                }
            }
        }
    }

    // MARK: Status item

    @objc private func statusClicked() {
        if NSApp.currentEvent?.type == .rightMouseUp {
            let menu = NSMenu()
            menu.addItem(withTitle: "Refresh Now", action: #selector(menuRefresh), keyEquivalent: "r").target = self
            menu.addItem(withTitle: "Resync", action: #selector(menuResync), keyEquivalent: "").target = self
            menu.addItem(withTitle: "Check for Updates…", action: #selector(menuCheckUpdates), keyEquivalent: "").target = self
            menu.addItem(withTitle: "Settings…", action: #selector(menuSettings), keyEquivalent: ",").target = self
            menu.addItem(.separator())
            menu.addItem(withTitle: "Quit Alpine", action: #selector(menuQuit), keyEquivalent: "q").target = self
            status.item.menu = menu
            status.item.button?.performClick(nil)
            status.item.menu = nil
        } else {
            togglePopover()
        }
    }

    @objc private func menuRefresh() { refresh(force: true) }
    @objc private func menuResync() { resync() }
    @objc private func menuCheckUpdates() {
        openSettings(tab: .account)
        Task { await updater.check(userInitiated: true) }
    }
    @objc private func menuSettings() { openSettings() }
    @objc private func menuQuit() { NSApp.terminate(nil) }

    private func togglePopover() {
        if let p = popover, p.isShown { p.performClose(nil) } else { showPopover() }
    }

    private func showPopover() {
        guard let button = status.item.button else { return }
        let actions = PopoverActions(
            refresh: { [weak self] in self?.refresh(force: true) },
            resync: { [weak self] in self?.resync() },
            installUpdate: { [weak self] in self?.installUpdate() },
            openSettings: { [weak self] in self?.openSettings() },
            toggleAwake: { [weak self] in self?.toggleAwake() },
            quit: { NSApp.terminate(nil) })
        let host = NSHostingController(rootView: PopoverView(store: store, awake: awake, prefs: prefs, updater: updater, actions: actions))
        host.sizingOptions = .preferredContentSize
        let p = NSPopover()
        p.behavior = .transient
        p.delegate = self
        p.contentViewController = host
        p.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        NSApp.activate()
        popover = p
        // Opening the popover only asks Anthropic when the numbers are a few minutes old.
        if store.canRefreshNow(maxAge: 180) { refresh(force: true) }
    }

    func popoverDidClose(_ notification: Notification) {
        // Drop the SwiftUI view tree while closed to keep memory low.
        popover?.contentViewController = nil
        popover = nil
    }

    private func toggleAwake() {
        if prefs.awakeMode == .off {
            prefs.awakeMode = prefs.lastActiveMode == .off ? .smart : prefs.lastActiveMode
        } else {
            prefs.lastActiveMode = prefs.awakeMode
            prefs.awakeMode = .off
        }
    }

    private func openSettings(tab: SettingsTab? = nil) {
        popover?.performClose(nil)
        if settings == nil {
            let c = SettingsWindowController(store: store, awake: awake, updater: updater,
                                             resync: { [weak self] in self?.resync() },
                                             installUpdate: { [weak self] in self?.installUpdate() })
            c.onClose = { [weak self] in
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.settings = nil } }
            }
            settings = c
        }
        if let tab { settings?.show(tab) }
        NSApp.activate()
        settings?.showWindow(nil)
        settings?.window?.makeKeyAndOrderFront(nil)
    }
}
