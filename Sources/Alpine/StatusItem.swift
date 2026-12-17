import AppKit

/// Draws the menu bar item. Images are tiny drawing-handler NSImages, so they re-render
/// in the right colours when the menu bar switches between light and dark.
@MainActor
final class StatusItemController {
    let item: NSStatusItem
    private var signature = ""
    private let prefs = Prefs.shared

    init(target: AnyObject, action: Selector) {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.target = target
        item.button?.action = action
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        item.button?.imagePosition = .imageLeading
    }

    func update(store: UsageStore, awake: KeepAwake) {
        let snap = store.snapshot
        let stale = store.isStale && snap != nil && store.errorMessage != nil
        let s = snap?.session?.utilization
        let w = snap?.weekly?.utilization
        let reached = (s ?? 0) >= 100
        let countdown = Fmt.countdown(to: snap?.session?.resetsAt)
        let sig = [s.map { "\(Int($0.rounded()))" } ?? "-", w.map { "\(Int($0.rounded()))" } ?? "-", "\(stale)",
                   "\(awake.isHolding)", "\(prefs.style.rawValue)", "\(prefs.showCountdown)", "\(prefs.colorOnlyPastThresholds)",
                   "\(prefs.shrinkIndex)", "\(prefs.accentIndex)", "\(prefs.use24h)", countdown].joined(separator: "|")
        guard sig != signature else { return }
        signature = sig

        let accent = prefs.accent
        let tone: NSColor = {
            guard let s, !stale else { return .tertiaryLabelColor }
            if s >= 90 { return .alpineCritical }
            if s >= 75 { return .alpineWarning }
            return prefs.colorOnlyPastThresholds ? .labelColor : accent
        }()
        let weeklyTone: NSColor = stale ? .tertiaryLabelColor : ((w ?? 0) >= 90 ? .alpineCritical : (w ?? 0) >= 75 ? .alpineWarning : .labelColor)
        let textTone: NSColor = stale ? .tertiaryLabelColor : ((s ?? 0) >= 75 ? tone : .labelColor)

        let pct = s.map { "\(Int($0.rounded()))%" } ?? "–"
        var title: String
        var image: NSImage?
        switch prefs.style {
        case .bars: image = Self.bars(s, w, tone, weeklyTone, awake.isHolding); title = pct
        case .ring: image = Self.ring(s, tone, awake.isHolding); title = pct
        case .peak: image = Self.peak(s, tone, awake.isHolding); title = ""
        case .text: image = awake.isHolding ? Self.dot() : nil; title = s == nil ? "–" : "\(pct) · \(countdown)"
        case .both:
            image = awake.isHolding ? Self.dot() : nil
            title = "S \(s.map { "\(Int($0.rounded()))" } ?? "–")  W \(w.map { "\(Int($0.rounded()))" } ?? "–")"
        }
        if reached && !stale { title = Fmt.time(snap?.session?.resetsAt, use24h: prefs.use24h) }
        else if stale { title = prefs.style == .peak ? "" : "–" }
        else if prefs.showCountdown && prefs.style != .text && s != nil && prefs.style != .peak { title += " · \(countdown)" }

        // Shrink to just the icon while usage is low.
        if let below = prefs.shrinkBelow, let s, s < below, !reached {
            if prefs.style == .text || prefs.style == .both { image = Self.peak(s, tone, awake.isHolding) }
            title = ""
        }

        guard let button = item.button else { return }
        button.image = image
        let font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .medium)
        let attr = NSMutableAttributedString(string: title.isEmpty ? "" : (image == nil ? title : " " + title),
                                             attributes: [.font: font, .foregroundColor: textTone, .baselineOffset: 0.5])
        if prefs.style == .both && !reached && !stale {
            for letter in ["S ", "W "] {
                let r = (attr.string as NSString).range(of: letter)
                if r.location != NSNotFound { attr.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, range: r) }
            }
        }
        button.attributedTitle = attr
        let sText = s.map { "\(Int($0.rounded())) percent" } ?? "unknown"
        button.setAccessibilityLabel("Alpine. Session \(sText) used. Resets in \(countdown).\(awake.isHolding ? " Keeping Mac awake." : "")")
    }

    // MARK: Glyphs

    private static func make(_ w: CGFloat, _ h: CGFloat = 16, _ draw: @escaping (NSRect) -> Void) -> NSImage {
        let img = NSImage(size: NSSize(width: w, height: h), flipped: false) { r in draw(r); return true }
        img.isTemplate = false
        return img
    }

    private static func awakeDot(in r: NSRect) {
        let d: CGFloat = 5
        let p = NSBezierPath(ovalIn: NSRect(x: r.maxX - d, y: r.maxY - d - 1, width: d, height: d))
        NSColor.alpineAwake.setFill(); p.fill()
    }

    static func dot() -> NSImage { make(6) { r in awakeDot(in: r) } }

    static func bars(_ s: Double?, _ w: Double?, _ tone: NSColor, _ wTone: NSColor, _ awake: Bool) -> NSImage {
        make(awake ? 22 : 18) { r in
            let width: CGFloat = 18, h: CGFloat = 4
            func bar(y: CGFloat, value: Double?, color: NSColor) {
                let track = NSRect(x: 0, y: y, width: width, height: h)
                NSColor.labelColor.withAlphaComponent(0.22).setFill()
                NSBezierPath(roundedRect: track, xRadius: 2, yRadius: 2).fill()
                guard let v = value else { return }
                let fw = max(h, width * CGFloat(min(100, v)) / 100)
                color.setFill()
                NSBezierPath(roundedRect: NSRect(x: 0, y: y, width: v <= 0 ? 0 : fw, height: h), xRadius: 2, yRadius: 2).fill()
            }
            bar(y: 9, value: s, color: tone)
            bar(y: 3, value: w, color: wTone)
            if awake { awakeDot(in: r) }
        }
    }

    static func ring(_ s: Double?, _ tone: NSColor, _ awake: Bool) -> NSImage {
        make(awake ? 19 : 16) { _ in
            let c = NSPoint(x: 8, y: 8), radius: CGFloat = 5.8
            let track = NSBezierPath()
            track.appendArc(withCenter: c, radius: radius, startAngle: 0, endAngle: 360)
            track.lineWidth = 2.4
            NSColor.labelColor.withAlphaComponent(0.22).setStroke(); track.stroke()
            if let s, s > 0 {
                let arc = NSBezierPath()
                arc.appendArc(withCenter: c, radius: radius, startAngle: 90, endAngle: 90 - 360 * CGFloat(min(100, s)) / 100, clockwise: true)
                arc.lineWidth = 2.4; arc.lineCapStyle = .round
                tone.setStroke(); arc.stroke()
            }
            if awake { awakeDot(in: NSRect(x: 0, y: 0, width: 19, height: 16)) }
        }
    }

    static func peak(_ s: Double?, _ tone: NSColor, _ awake: Bool) -> NSImage {
        make(awake ? 25 : 22) { _ in
            let m = NSBezierPath()
            m.move(to: NSPoint(x: 1, y: 2)); m.line(to: NSPoint(x: 8, y: 14)); m.line(to: NSPoint(x: 11.5, y: 8.5))
            m.line(to: NSPoint(x: 14, y: 11)); m.line(to: NSPoint(x: 21, y: 2)); m.close()
            m.lineJoinStyle = .round
            if let s, s > 0 {
                NSGraphicsContext.saveGraphicsState()
                m.addClip()
                tone.setFill()
                NSRect(x: 0, y: 2, width: 22, height: 12 * CGFloat(min(100, s)) / 100).fill()
                NSGraphicsContext.restoreGraphicsState()
            }
            m.lineWidth = 1.4
            NSColor.labelColor.setStroke(); m.stroke()
            if awake { awakeDot(in: NSRect(x: 0, y: 0, width: 25, height: 16)) }
        }
    }
}
