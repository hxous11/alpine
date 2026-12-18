import AppKit
import CoreServices
import Darwin
import IOKit.ps
import IOKit.pwr_mgt
import Observation

/// Holds a power assertion only while work is happening, then lets the Mac sleep normally.
@Observable @MainActor
final class KeepAwake {
    private(set) var isHolding = false
    private(set) var claudeCount = 0
    private(set) var buildToolsRunning: [String] = []
    private(set) var statusText = "Not holding — your Mac can sleep normally"
    private(set) var blockedReason: String?

    /// Called when a hold is released (for the optional notification).
    @ObservationIgnored var onRelease: (() -> Void)?

    @ObservationIgnored private var assertionID: IOPMAssertionID = 0
    @ObservationIgnored private var assertionPreventsDisplay = false
    @ObservationIgnored private var holdStarted: Date?
    @ObservationIgnored private var lastWanted: Date?
    @ObservationIgnored private var maxedOut = false
    @ObservationIgnored private var lastActivity: Date = .distantPast
    /// Claude Code wrote to a transcript in the last 10 minutes.
    var recentlyActive: Bool { Date().timeIntervalSince(lastActivity) < 600 }
    @ObservationIgnored private var stream: FSEventStreamRef?
    private let prefs = Prefs.shared

    init() { startWatchingClaudeLogs() }

    // MARK: Evaluation (called on the app's shared tick)

    func evaluate(now: Date = Date()) {
        let scan = scanProcesses(buildNames: prefs.trigBuildTools ? prefs.buildToolNames : [])
        claudeCount = scan.claude
        buildToolsRunning = scan.build

        var active = false
        var reason = ""
        switch prefs.awakeMode {
        case .off:
            break
        case .always:
            active = true; reason = "Always on"
        case .smart:
            let working = scan.claude > 0 && now.timeIntervalSince(lastActivity) < 120
            if prefs.trigClaudeWorking && working {
                active = true; reason = "Claude Code active in \(scan.claude) \(scan.claude == 1 ? "session" : "sessions")"
            } else if prefs.trigClaudeAny && scan.claude > 0 {
                active = true; reason = "Claude Code running (\(scan.claude))"
            }
            if !scan.build.isEmpty {
                active = true
                let tools = scan.build.prefix(2).joined(separator: ", ")
                reason = reason.isEmpty ? "Running \(tools)" : reason + " · \(tools)"
            }
        }

        if active { lastWanted = now } else { maxedOut = false }
        // Keep holding through short pauses between tool calls (the idle grace period).
        let withinGrace = prefs.awakeMode == .smart && lastWanted.map { now.timeIntervalSince($0) < prefs.grace } ?? false
        var want = active || withinGrace

        blockedReason = nil
        if want, let floor = batteryBlock() {
            want = false; blockedReason = "Paused — battery below \(floor)%"
        }
        if want, let max = prefs.maxHold, let start = holdStarted, now.timeIntervalSince(start) > max {
            maxedOut = true
        }
        if want && maxedOut {
            want = false; blockedReason = "Paused — reached the maximum hold time"
        }

        apply(want)

        if prefs.awakeMode == .off {
            statusText = "Off — your Mac sleeps normally"
        } else if let b = blockedReason {
            statusText = b
        } else if isHolding {
            statusText = active ? "Awake — \(reason)" : "Awake — releasing after idle period"
        } else {
            statusText = "Not holding — your Mac can sleep normally"
        }
    }

    private func apply(_ want: Bool) {
        let preventDisplay = !prefs.letDisplaySleep
        if want && isHolding && preventDisplay != assertionPreventsDisplay { release(notify: false) }
        if want && !isHolding {
            let type = (preventDisplay ? kIOPMAssertPreventUserIdleDisplaySleep : kIOPMAssertPreventUserIdleSystemSleep) as CFString
            var id: IOPMAssertionID = 0
            if IOPMAssertionCreateWithName(type, IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                           "Alpine: Claude or build tools are working" as CFString, &id) == kIOReturnSuccess {
                assertionID = id
                assertionPreventsDisplay = preventDisplay
                isHolding = true
                if holdStarted == nil { holdStarted = Date() }
            }
        } else if !want && isHolding {
            release(notify: true)
        }
        if !want { holdStarted = nil }
    }

    private func release(notify: Bool) {
        IOPMAssertionRelease(assertionID)
        assertionID = 0
        isHolding = false
        if notify { onRelease?() }
    }

    func shutdown() { if isHolding { release(notify: false) } }

    // MARK: Battery

    private func batteryBlock() -> Int? {
        let floor = prefs.batteryFloor
        guard floor > 0,
              let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let type = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String?,
              type == kIOPMBatteryPowerKey,
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef]
        else { return nil }
        for src in list {
            guard let d = IOPSGetPowerSourceDescription(info, src)?.takeUnretainedValue() as? [String: Any],
                  let cur = d[kIOPSCurrentCapacityKey] as? Int, let max = d[kIOPSMaxCapacityKey] as? Int, max > 0
            else { continue }
            if cur * 100 / max < floor { return floor }
        }
        return nil
    }

    // MARK: Processes

    private func scanProcesses(buildNames: Set<String>) -> (claude: Int, build: [String]) {
        let n = proc_listallpids(nil, 0)
        guard n > 0 else { return (0, []) }
        var pids = [pid_t](repeating: 0, count: Int(n) + 32)
        let got = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        var claude = 0
        var build = Set<String>()
        var path = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let me = getpid()
        for pid in pids.prefix(Int(max(0, got))) where pid > 0 && pid != me {
            guard proc_pidpath(pid, &path, UInt32(path.count)) > 0 else { continue }
            let full = String(cString: path)
            let base = (full as NSString).lastPathComponent
            if base == "claude" || full.contains("/claude/versions/") || full.contains("/claude-code/") {
                claude += 1
            } else if !buildNames.isEmpty, buildNames.contains(base.lowercased()) {
                build.insert(base)
            }
        }
        return (claude, build.sorted())
    }

    // MARK: Claude Code activity (FSEvents on ~/.claude/projects, no polling)

    private func startWatchingClaudeLogs() {
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/projects").path
        var ctx = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                       retain: nil, release: nil, copyDescription: nil)
        let cb: FSEventStreamCallback = { _, info, _, _, _, _ in
            guard let info else { return }
            let me = Unmanaged<KeepAwake>.fromOpaque(info).takeUnretainedValue()
            MainActor.assumeIsolated { me.lastActivity = Date() }
        }
        guard let s = FSEventStreamCreate(nil, cb, &ctx, [dir] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
                                          5.0, FSEventStreamCreateFlags(kFSEventStreamCreateFlagNone)) else { return }
        FSEventStreamSetDispatchQueue(s, DispatchQueue.main)
        FSEventStreamStart(s)
        stream = s
    }
}
