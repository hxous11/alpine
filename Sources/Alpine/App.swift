import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private let prefs = Prefs.shared
    private let store = UsageStore()
    private let awake = KeepAwake()
    private let notifier = Notifier()
    private let hotkey = Hotkey()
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
            MainActor.assumeIsolated { self?.refresh(force: true) }
        }

        tick()
        refresh(force: true)
    }

    func applicationWillTerminate(_ notification: Notification) { awake.shutdown() }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openSettings()
        return false
    }

    // MARK: Loop

    private func tick() {
        awake.evaluate()
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
        let paused = prefs.pauseWhenIdle && idle > 300 && !awake.isHolding
        if !paused && store.shouldRefresh(interval: prefs.refreshInterval) { refresh() }
        redraw()
    }

    private func refresh(force: Bool = false) {
        Task { await store.refresh(force: force); redraw() }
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
    @objc private func menuSettings() { openSettings() }
    @objc private func menuQuit() { NSApp.terminate(nil) }

    private func togglePopover() {
        if let p = popover, p.isShown { p.performClose(nil) } else { showPopover() }
    }

    private func showPopover() {
        guard let button = status.item.button else { return }
        let actions = PopoverActions(
            refresh: { [weak self] in self?.refresh(force: true) },
            openSettings: { [weak self] in self?.openSettings() },
            toggleAwake: { [weak self] in self?.toggleAwake() },
            quit: { NSApp.terminate(nil) })
        let host = NSHostingController(rootView: PopoverView(store: store, awake: awake, prefs: prefs, actions: actions))
        host.sizingOptions = .preferredContentSize
        let p = NSPopover()
        p.behavior = .transient
        p.delegate = self
        p.contentViewController = host
        p.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        NSApp.activate()
        popover = p
        if let s = store.snapshot, Date().timeIntervalSince(s.fetchedAt) < 20 { return }
        refresh(force: true)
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

    private func openSettings() {
        popover?.performClose(nil)
        if settings == nil {
            let c = SettingsWindowController(store: store, awake: awake)
            c.onClose = { [weak self] in
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.settings = nil } }
            }
            settings = c
        }
        NSApp.activate()
        settings?.showWindow(nil)
        settings?.window?.makeKeyAndOrderFront(nil)
    }
}
