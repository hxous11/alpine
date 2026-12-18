import AppKit
import Observation

enum BarStyle: Int, CaseIterable, Identifiable {
    case bars, ring, text, peak, both
    var id: Int { rawValue }
    var label: String { ["Bars", "Ring", "Text", "Peak", "Both"][rawValue] }
}

enum AwakeMode: Int, CaseIterable, Identifiable {
    case off, smart, always
    var id: Int { rawValue }
    var label: String { ["Off", "Smart", "Always"][rawValue] }
}

enum AppearanceChoice: Int, CaseIterable, Identifiable {
    case system, light, dark
    var id: Int { rawValue }
    var label: String { ["System", "Light", "Dark"][rawValue] }
    var nsAppearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }
}

/// All user settings, persisted in UserDefaults. Each property writes through on change.
@Observable @MainActor
final class Prefs {
    static let shared = Prefs()

    /// 0 = Smart: every 5 min while Claude is in use, every 20 min otherwise.
    static let refreshOptions: [(String, TimeInterval)] = [("Smart", 0), ("5 min", 300), ("15 min", 900)]
    static let shrinkOptions: [(String, Double?)] = [("Never", nil), ("25%", 25), ("50%", 50)]
    static let graceOptions: [(String, TimeInterval)] = [("2 min", 120), ("5 min", 300), ("15 min", 900)]
    static let batteryOptions: [(String, Int)] = [("Off", 0), ("20%", 20), ("40%", 40)]
    static let maxHoldOptions: [(String, TimeInterval?)] = [("1 h", 3600), ("4 h", 14400), ("8 h", 28800), ("None", nil)]
    static let accentHex: [UInt32] = [0x1E5BFF, 0x0F8C7E, 0x7A4DE8, 0x14161A]
    static let sessionThresholds = [50, 75, 90, 100]
    static let weeklyThresholds = [50, 75, 90, 100]
    static let defaultBuildTools = "xcodebuild, swift-build, cargo, make, ninja, gradle, npm, pnpm, yarn, bun, docker"

    private let d = UserDefaults.standard

    // General
    var showInDock: Bool { didSet { d.set(showInDock, forKey: "showInDock") } }
    var hotkeyEnabled: Bool { didSet { d.set(hotkeyEnabled, forKey: "hotkeyEnabled") } }
    var refreshIndex: Int { didSet { d.set(refreshIndex, forKey: "refreshMode") } }
    var pauseWhenIdle: Bool { didSet { d.set(pauseWhenIdle, forKey: "pauseWhenIdle") } }
    var use24h: Bool { didSet { d.set(use24h, forKey: "use24h") } }

    // Display
    var style: BarStyle { didSet { d.set(style.rawValue, forKey: "style") } }
    var showCountdown: Bool { didSet { d.set(showCountdown, forKey: "showCountdown") } }
    var colorOnlyPastThresholds: Bool { didSet { d.set(colorOnlyPastThresholds, forKey: "colorOnlyPastThresholds") } }
    var shrinkIndex: Int { didSet { d.set(shrinkIndex, forKey: "shrinkIndex") } }
    var showHistory: Bool { didSet { d.set(showHistory, forKey: "showHistory") } }
    var showOpus: Bool { didSet { d.set(showOpus, forKey: "showOpus") } }
    var appearance: AppearanceChoice { didSet { d.set(appearance.rawValue, forKey: "appearance") } }
    var accentIndex: Int { didSet { d.set(accentIndex, forKey: "accentIndex") } }

    // Alerts
    var sessionAlerts: Set<Int> { didSet { d.set(Array(sessionAlerts), forKey: "sessionAlerts") } }
    var weeklyAlerts: Set<Int> { didSet { d.set(Array(weeklyAlerts), forKey: "weeklyAlerts") } }
    var paceWarning: Bool { didSet { d.set(paceWarning, forKey: "paceWarning") } }
    var freshSessionAlert: Bool { didSet { d.set(freshSessionAlert, forKey: "freshSessionAlert") } }
    var weeklyResetAlert: Bool { didSet { d.set(weeklyResetAlert, forKey: "weeklyResetAlert") } }
    var awakeReleasedAlert: Bool { didSet { d.set(awakeReleasedAlert, forKey: "awakeReleasedAlert") } }
    var alertSound: Bool { didSet { d.set(alertSound, forKey: "alertSound") } }

    // Keep awake
    var awakeMode: AwakeMode { didSet { d.set(awakeMode.rawValue, forKey: "awakeMode") } }
    var lastActiveMode: AwakeMode { didSet { d.set(lastActiveMode.rawValue, forKey: "lastActiveMode") } }
    var trigClaudeWorking: Bool { didSet { d.set(trigClaudeWorking, forKey: "trigClaudeWorking") } }
    var trigClaudeAny: Bool { didSet { d.set(trigClaudeAny, forKey: "trigClaudeAny") } }
    var trigBuildTools: Bool { didSet { d.set(trigBuildTools, forKey: "trigBuildTools") } }
    var buildTools: String { didSet { d.set(buildTools, forKey: "buildTools") } }
    var letDisplaySleep: Bool { didSet { d.set(letDisplaySleep, forKey: "letDisplaySleep") } }
    var graceIndex: Int { didSet { d.set(graceIndex, forKey: "graceIndex") } }
    var batteryIndex: Int { didSet { d.set(batteryIndex, forKey: "batteryIndex") } }
    var maxHoldIndex: Int { didSet { d.set(maxHoldIndex, forKey: "maxHoldIndex") } }

    // Updates
    var autoUpdate: Bool { didSet { d.set(autoUpdate, forKey: "autoUpdate") } }

    private init() {
        let d = UserDefaults.standard
        func b(_ k: String, _ def: Bool) -> Bool { d.object(forKey: k) == nil ? def : d.bool(forKey: k) }
        func i(_ k: String, _ def: Int) -> Int { d.object(forKey: k) == nil ? def : d.integer(forKey: k) }
        func set(_ k: String, _ def: [Int]) -> Set<Int> { Set((d.array(forKey: k) as? [Int]) ?? def) }

        showInDock = b("showInDock", false)
        hotkeyEnabled = b("hotkeyEnabled", true)
        refreshIndex = i("refreshMode", 0) // new key: old 1–2 min choices move to Smart
        pauseWhenIdle = b("pauseWhenIdle", true)
        use24h = b("use24h", false)

        style = BarStyle(rawValue: i("style", 0)) ?? .bars
        showCountdown = b("showCountdown", false)
        colorOnlyPastThresholds = b("colorOnlyPastThresholds", false)
        shrinkIndex = i("shrinkIndex", 0)
        showHistory = b("showHistory", true)
        showOpus = b("showOpus", true)
        appearance = AppearanceChoice(rawValue: i("appearance", 1)) ?? .light
        accentIndex = i("accentIndex", 0)

        sessionAlerts = set("sessionAlerts", [75, 90, 100])
        weeklyAlerts = set("weeklyAlerts", [75, 90])
        paceWarning = b("paceWarning", true)
        freshSessionAlert = b("freshSessionAlert", true)
        weeklyResetAlert = b("weeklyResetAlert", false)
        awakeReleasedAlert = b("awakeReleasedAlert", false)
        alertSound = b("alertSound", true)

        awakeMode = AwakeMode(rawValue: i("awakeMode", 1)) ?? .smart
        lastActiveMode = AwakeMode(rawValue: i("lastActiveMode", 1)) ?? .smart
        trigClaudeWorking = b("trigClaudeWorking", true)
        trigClaudeAny = b("trigClaudeAny", false)
        trigBuildTools = b("trigBuildTools", false)
        buildTools = d.string(forKey: "buildTools") ?? Prefs.defaultBuildTools
        letDisplaySleep = b("letDisplaySleep", true)
        graceIndex = i("graceIndex", 1)
        batteryIndex = i("batteryIndex", 1)
        maxHoldIndex = i("maxHoldIndex", 1)
        autoUpdate = b("autoUpdate", true)
    }

    func resetAll() {
        if let id = Bundle.main.bundleIdentifier { d.removePersistentDomain(forName: id) }
        let fresh = Prefs()
        showInDock = fresh.showInDock; hotkeyEnabled = fresh.hotkeyEnabled; refreshIndex = fresh.refreshIndex
        pauseWhenIdle = fresh.pauseWhenIdle; use24h = fresh.use24h; style = fresh.style
        showCountdown = fresh.showCountdown; colorOnlyPastThresholds = fresh.colorOnlyPastThresholds
        shrinkIndex = fresh.shrinkIndex; showHistory = fresh.showHistory; showOpus = fresh.showOpus
        appearance = fresh.appearance; accentIndex = fresh.accentIndex; sessionAlerts = fresh.sessionAlerts
        weeklyAlerts = fresh.weeklyAlerts; paceWarning = fresh.paceWarning; freshSessionAlert = fresh.freshSessionAlert
        weeklyResetAlert = fresh.weeklyResetAlert; awakeReleasedAlert = fresh.awakeReleasedAlert
        alertSound = fresh.alertSound; awakeMode = fresh.awakeMode; lastActiveMode = fresh.lastActiveMode
        trigClaudeWorking = fresh.trigClaudeWorking; trigClaudeAny = fresh.trigClaudeAny
        trigBuildTools = fresh.trigBuildTools; buildTools = fresh.buildTools; letDisplaySleep = fresh.letDisplaySleep
        graceIndex = fresh.graceIndex; batteryIndex = fresh.batteryIndex; maxHoldIndex = fresh.maxHoldIndex
        autoUpdate = fresh.autoUpdate
    }

    // Derived values
    var refreshInterval: TimeInterval { Prefs.refreshOptions[clamp(refreshIndex, Prefs.refreshOptions.count)].1 }
    var shrinkBelow: Double? { Prefs.shrinkOptions[clamp(shrinkIndex, Prefs.shrinkOptions.count)].1 }
    var grace: TimeInterval { Prefs.graceOptions[clamp(graceIndex, Prefs.graceOptions.count)].1 }
    var batteryFloor: Int { Prefs.batteryOptions[clamp(batteryIndex, Prefs.batteryOptions.count)].1 }
    var maxHold: TimeInterval? { Prefs.maxHoldOptions[clamp(maxHoldIndex, Prefs.maxHoldOptions.count)].1 }
    var buildToolNames: Set<String> {
        Set(buildTools.split(whereSeparator: { $0 == "," || $0 == " " || $0 == "\n" }).map { String($0).lowercased() }.filter { !$0.isEmpty })
    }

    var accent: NSColor {
        let idx = clamp(accentIndex, Prefs.accentHex.count)
        // The graphite option follows the label colour so it stays visible in dark mode.
        if idx == 3 { return .labelColor }
        return NSColor(hex: Prefs.accentHex[idx])
    }

    private func clamp(_ i: Int, _ n: Int) -> Int { max(0, min(n - 1, i)) }
}

extension NSColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }
    static let alpineWarning = NSColor(hex: 0xD9731F)
    static let alpineCritical = NSColor(hex: 0xD6362A)
    static let alpineAwake = NSColor(hex: 0xE07A1F)
    static let alpineGood = NSColor(hex: 0x2FA36B)
}
