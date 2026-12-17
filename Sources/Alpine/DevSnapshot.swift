#if DEBUG
import AppKit
import SwiftUI

/// Debug-only: `Alpine --snapshot <dir>` renders the popover, settings tabs and menu bar
/// glyphs to PNGs so the UI can be checked without screen-recording permission.
@MainActor
enum DevSnapshot {
    static func run(dir: String) {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        NSApp.appearance = Prefs.shared.appearance.nsAppearance
        let store = UsageStore()
        let awake = KeepAwake()
        let updater = Updater()
        Task { @MainActor in
            await store.refresh(force: true)
            awake.evaluate()
            await updater.check(userInitiated: true)
            print("update check: \(updater.state)")
            let actions = PopoverActions(refresh: {}, resync: {}, installUpdate: {}, openSettings: {}, toggleAwake: {}, quit: {})
            save(PopoverView(store: store, awake: awake, prefs: .shared, updater: updater, actions: actions)
                    .background(Color(nsColor: .windowBackgroundColor)), "\(dir)/popover.png")
            for tab in SettingsTab.allCases {
                save(SettingsContent(tab: tab, store: store, awake: awake, prefs: .shared, updater: updater), "\(dir)/settings-\(tab.rawValue).png")
            }
            let s = store.snapshot?.session?.utilization, w = store.snapshot?.weekly?.utilization
            let glyphs: [NSImage] = [
                StatusItemController.bars(s, w, Prefs.shared.accent, .labelColor, false),
                StatusItemController.bars(78, 64, .alpineWarning, .labelColor, true),
                StatusItemController.ring(s, Prefs.shared.accent, false),
                StatusItemController.peak(s, Prefs.shared.accent, false),
            ]
            saveGlyphs(glyphs, "\(dir)/glyphs.png")
            exit(0)
        }
        app.run()
    }

    /// `Alpine --test-install <dmg>`: runs the real install path against a local DMG.
    static func testInstall(dmg: String) {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do { try await Updater().install(dmg: URL(fileURLWithPath: dmg)) }
            catch { print("install failed: \(error.localizedDescription)"); exit(1) }
        }
        app.run()
    }

    private static func save<V: View>(_ view: V, _ path: String) {
        let host = NSHostingView(rootView: view)
        let size = host.fittingSize
        host.frame = NSRect(origin: .zero, size: size)
        let win = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        win.contentView = host
        host.layoutSubtreeIfNeeded()
        host.display()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }

    private static func saveGlyphs(_ images: [NSImage], _ path: String) {
        let scale: CGFloat = 6
        let w = images.reduce(0) { $0 + $1.size.width + 8 } * scale
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(w), pixelsHigh: Int(16 * scale), bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor(white: 0.93, alpha: 1).setFill(); NSRect(x: 0, y: 0, width: w, height: 16 * scale).fill()
        var x: CGFloat = 0
        for img in images {
            img.draw(in: NSRect(x: x, y: 0, width: img.size.width * scale, height: 16 * scale))
            x += (img.size.width + 8) * scale
        }
        NSGraphicsContext.restoreGraphicsState()
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }
}
#endif
