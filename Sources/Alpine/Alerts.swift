import Carbon.HIToolbox
import Foundation
import UserNotifications

// MARK: - Notifications

@MainActor
final class Notifier {
    private let prefs = Prefs.shared
    private var sent: Set<String>
    private var available: Bool { Bundle.main.bundleIdentifier != nil }

    init() {
        sent = Set(UserDefaults.standard.stringArray(forKey: "sentAlerts") ?? [])
    }

    func requestPermission() {
        guard available else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    /// Compares two snapshots and fires any alerts that newly apply. Each alert fires once per window.
    func process(old: UsageSnapshot?, new: UsageSnapshot) {
        let t24 = prefs.use24h
        if let s = new.session {
            let key = s.resetsAt.map { String(Int($0.timeIntervalSince1970 / 60)) } ?? "none"
            for th in prefs.sessionAlerts.sorted(by: >) where s.utilization >= Double(th) {
                if fireOnce("s-\(key)-\(th)") {
                    let body = th >= 100
                        ? "You've hit the session limit. Back at \(Fmt.time(s.resetsAt, use24h: t24))."
                        : paceLine(s) + " Window resets at \(Fmt.time(s.resetsAt, use24h: t24))."
                    post(th >= 100 ? "Session limit reached" : "Session at \(th)%", body)
                }
                break // only the highest crossed threshold
            }
            if prefs.paceWarning, s.utilization < 100, s.utilization >= 20 {
                let pace = Pace(window: s)
                if pace.kind == .ahead, let hit = pace.hitAt, fireOnce("p-\(key)") {
                    post("Ahead of pace", "At this rate you'll reach the session limit around \(Fmt.time(hit, use24h: t24)), before it resets at \(Fmt.time(s.resetsAt, use24h: t24)).")
                }
            }
            if prefs.freshSessionAlert, let o = old?.session, let oldReset = o.resetsAt, oldReset <= Date(),
               o.utilization > 0, s.resetsAt != oldReset {
                post("Fresh session", "Your 5-hour window has reset." + (new.weekly.map { " Weekly: \(Int($0.utilization.rounded()))% used." } ?? ""))
            }
        }
        if let w = new.weekly {
            let key = w.resetsAt.map { String(Int($0.timeIntervalSince1970 / 3600)) } ?? "none"
            for th in prefs.weeklyAlerts.sorted(by: >) where w.utilization >= Double(th) {
                if fireOnce("w-\(key)-\(th)") {
                    post(th >= 100 ? "Weekly limit reached" : "Weekly limit at \(th)%",
                         "Resets \(Fmt.dayTime(w.resetsAt, use24h: t24)).")
                }
                break
            }
            if prefs.weeklyResetAlert, let o = old?.weekly, let oldReset = o.resetsAt, oldReset <= Date(), w.resetsAt != oldReset {
                post("Weekly limit reset", "A fresh week of usage starts now.")
            }
        }
    }

    func updateAvailable(_ version: String) {
        post("Alpine \(version) is available", "Open Alpine to install it. It takes a few seconds and relaunches automatically.")
    }

    func awakeReleased() {
        guard prefs.awakeReleasedAlert else { return }
        post("Keep awake released", "Work finished. Your Mac can sleep normally.")
    }

    private func paceLine(_ s: UsageWindow) -> String {
        let p = Pace(window: s)
        if p.kind == .ahead, let hit = p.hitAt { return "Ahead of pace — limit around \(Fmt.time(hit, use24h: prefs.use24h))." }
        return "On pace — about \(min(p.projectedPercent, 100))% by reset."
    }

    private func fireOnce(_ key: String) -> Bool {
        guard !sent.contains(key) else { return false }
        sent.insert(key)
        if sent.count > 200 { sent = Set(sent.suffix(100)) }
        UserDefaults.standard.set(Array(sent), forKey: "sentAlerts")
        return true
    }

    private func post(_ title: String, _ body: String) {
        guard available else { return }
        let c = UNMutableNotificationContent()
        c.title = title
        c.body = body
        if prefs.alertSound { c.sound = .default }
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: nil))
    }
}

// MARK: - 7-day history

/// Stores the highest weekly utilisation seen each day, so the popover can show how much of the
/// week each day used. Tiny: at most 14 numbers in UserDefaults.
@MainActor
enum History {
    private static let key = "weeklyHistory"

    private static func dayKey(_ d: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    static func record(_ weekly: UsageWindow?) {
        guard let w = weekly else { return }
        var h = UserDefaults.standard.dictionary(forKey: key) as? [String: [Double]] ?? [:]
        let k = dayKey(Date())
        let reset = w.resetsAt?.timeIntervalSince1970 ?? 0
        if let cur = h[k], cur.count == 2, cur[1] == reset { h[k] = [max(cur[0], w.utilization), reset] }
        else { h[k] = [w.utilization, reset] }
        if h.count > 14 { for old in h.keys.sorted().prefix(h.count - 14) { h[old] = nil } }
        UserDefaults.standard.set(h, forKey: key)
    }

    /// Last 7 days, oldest first: (weekday letter, percent of the weekly limit used that day, isToday).
    static func lastSevenDays() -> [(String, Double, Bool)] {
        let h = UserDefaults.standard.dictionary(forKey: key) as? [String: [Double]] ?? [:]
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let letters = cal.veryShortWeekdaySymbols
        var out: [(String, Double, Bool)] = []
        for offset in stride(from: 6, through: 0, by: -1) {
            guard let day = cal.date(byAdding: .day, value: -offset, to: today) else { continue }
            let letter = letters[cal.component(.weekday, from: day) - 1]
            var used = 0.0
            if let cur = h[dayKey(day)], cur.count == 2 {
                if let prevDay = cal.date(byAdding: .day, value: -1, to: day), let prev = h[dayKey(prevDay)], prev.count == 2, prev[1] == cur[1] {
                    used = max(0, cur[0] - prev[0])
                } else {
                    used = cur[0] // first day of a weekly window, or no record of yesterday
                }
            }
            out.append((letter, used, offset == 0))
        }
        return out
    }
}

// MARK: - Global shortcut (⌥⌘A) via Carbon: needs no Accessibility permission

@MainActor
final class Hotkey {
    private var ref: EventHotKeyRef?
    private var handler: EventHandlerRef?
    static var action: (() -> Void)?

    func setEnabled(_ on: Bool) {
        if on { register() } else { unregister() }
    }

    private func register() {
        guard ref == nil else { return }
        if handler == nil {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
                DispatchQueue.main.async { MainActor.assumeIsolated { Hotkey.action?() } }
                return noErr
            }, 1, &spec, nil, &handler)
        }
        let id = EventHotKeyID(signature: OSType(0x414C504E), id: 1) // 'ALPN'
        RegisterEventHotKey(UInt32(kVK_ANSI_A), UInt32(cmdKey | optionKey), id, GetApplicationEventTarget(), 0, &ref)
    }

    private func unregister() {
        if let ref { UnregisterEventHotKey(ref) }
        ref = nil
    }
}
