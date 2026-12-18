import Foundation
import Observation

// MARK: - Model

struct UsageWindow: Equatable, Codable {
    var utilization: Double      // 0...100
    var resetsAt: Date?
}

struct UsageSnapshot: Equatable, Codable {
    var session: UsageWindow?    // five_hour
    var weekly: UsageWindow?     // seven_day
    var opus: UsageWindow?       // seven_day_opus
    var sonnet: UsageWindow?     // seven_day_sonnet
    var fetchedAt: Date
}

// MARK: - Credentials

/// Reads the OAuth login Claude Code already keeps. Alpine never writes, refreshes or stores it.
struct ClaudeLogin {
    let accessToken: String
    let expiresAt: Date?
    let plan: String?

    enum Failure: Error { case notSignedIn, unreadable }

    static func load() throws -> ClaudeLogin {
        guard let data = keychainItem() ?? credentialsFile() else { throw Failure.notSignedIn }
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let oauth = root["claudeAiOauth"] as? [String: Any],
              let token = oauth["accessToken"] as? String, !token.isEmpty
        else { throw Failure.unreadable }
        var expires: Date?
        if let ms = oauth["expiresAt"] as? Double { expires = Date(timeIntervalSince1970: ms / 1000) }
        return ClaudeLogin(accessToken: token, expiresAt: expires,
                           plan: planName(sub: oauth["subscriptionType"] as? String, tier: oauth["rateLimitTier"] as? String))
    }

    /// Claude Code stores its login with /usr/bin/security, so reading through the same tool
    /// avoids a Keychain prompt on every launch of an ad-hoc-signed app.
    private static func keychainItem() -> Data? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        p.arguments = ["find-generic-password", "-s", "Claude Code-credentials", "-w"]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0, !data.isEmpty else { return nil }
        return data
    }

    private static func credentialsFile() -> Data? {
        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/.credentials.json")
        return try? Data(contentsOf: url)
    }

    static func planName(sub: String?, tier: String?) -> String? {
        let t = tier?.lowercased() ?? ""
        if t.contains("20x") { return "Max 20×" }
        if t.contains("5x") { return "Max 5×" }
        guard let s = sub?.lowercased(), !s.isEmpty else { return nil }
        return s.prefix(1).uppercased() + s.dropFirst()
    }
}

// MARK: - Store

@Observable @MainActor
final class UsageStore {
    enum Connection: Equatable {
        case checking
        case connected
        case rateLimited(until: Date)
        case signedOut(String)
        case offline
        case error(String)
    }

    /// Where the numbers on screen came from.
    enum Source: String, Codable { case api, claudeCode }

    private(set) var snapshot: UsageSnapshot?
    private(set) var plan: String?
    private(set) var connection: Connection = .checking
    private(set) var source: Source = .api
    private(set) var isRefreshing = false
    private(set) var lastAttempt: Date?
    /// When Claude Code last handed its live usage to Alpine through the status line bridge.
    private(set) var bridgeLastSeen: Date?

    /// Called with (old, new) after every update, from either source.
    @ObservationIgnored var onUpdate: ((UsageSnapshot?, UsageSnapshot) -> Void)?

    @ObservationIgnored private var login: ClaudeLogin?
    @ObservationIgnored private var backoffUntil: Date?
    @ObservationIgnored private var rateLimitStreak = 0
    @ObservationIgnored private var bridgeMTime: Date?
    @ObservationIgnored private let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.urlCache = nil
        c.timeoutIntervalForRequest = 15
        c.httpMaximumConnectionsPerHost = 1
        return URLSession(configuration: c)
    }()

    init() {
        if let data = UserDefaults.standard.data(forKey: "lastSnapshot"),
           let snap = try? JSONDecoder().decode(UsageSnapshot.self, from: data) {
            snapshot = snap
        }
        // Remember Anthropic's "slow down" across relaunches so a restart doesn't hit it again.
        let d = UserDefaults.standard
        if let b = d.object(forKey: "backoffUntil") as? Date, b > Date() {
            backoffUntil = b
            rateLimitStreak = d.integer(forKey: "rateLimitStreak")
            connection = .rateLimited(until: b)
        }
    }

    /// Reached Anthropic with a valid login (even if it is currently asking us to slow down).
    var connected: Bool {
        switch connection { case .connected, .rateLimited: return true; default: return false }
    }

    /// Claude Code updated its status line in the last 10 minutes, so its numbers are live.
    var bridgeIsLive: Bool { bridgeLastSeen.map { Date().timeIntervalSince($0) < 600 } ?? false }

    /// A short, human message for the popover, or nil when there's nothing worth saying.
    var errorMessage: String? {
        switch connection {
        case .signedOut(let m), .error(let m): return m
        case .offline: return snapshot == nil ? "You're offline." : "Offline — showing the last known values."
        case .rateLimited(let until):
            // The last numbers stay on screen with their age; a wait isn't worth an alert.
            if snapshot != nil { return nil }
            return "Waiting for Anthropic. Next try in \(Fmt.countdown(to: until))."
        case .checking, .connected: return nil
        }
    }

    var isSignedOut: Bool { if case .signedOut = connection { return true }; return false }

    var isStale: Bool {
        guard let s = snapshot else { return true }
        // A failed refresh alone doesn't grey things out: the last numbers stay valid for a while.
        return Date().timeIntervalSince(s.fetchedAt) > 3600
    }

    /// The saved numbers as they stand now: a window whose reset time has passed shows 0%
    /// until fresh numbers arrive, instead of the old, already-reset value.
    var display: UsageSnapshot? {
        guard var s = snapshot else { return nil }
        let now = Date()
        func roll(_ w: UsageWindow?, period: TimeInterval?) -> UsageWindow? {
            guard let w, let r = w.resetsAt, r <= now else { return w }
            var next: Date?
            if let period { next = r; while next! <= now { next = next!.addingTimeInterval(period) } }
            return UsageWindow(utilization: 0, resetsAt: next)
        }
        s.session = roll(s.session, period: nil) // a new 5-hour window starts with your next message
        s.weekly = roll(s.weekly, period: 7 * 86400)
        s.opus = roll(s.opus, period: 7 * 86400)
        s.sonnet = roll(s.sonnet, period: 7 * 86400)
        return s
    }

    var inBackoff: Bool { backoffUntil.map { $0 > Date() } ?? false }

    /// How long to wait between requests. Smart (interval 0): 5 min while Claude is in use,
    /// 20 min otherwise. While Claude Code feeds live numbers, every 30 min at most.
    func gap(interval: TimeInterval, active: Bool) -> TimeInterval {
        let base = interval > 0 ? interval : (active ? 300 : 1200)
        return bridgeIsLive ? max(base, 1800) : base
    }

    func shouldRefresh(interval: TimeInterval, active: Bool) -> Bool {
        if isRefreshing || inBackoff { return false }
        guard let last = lastAttempt ?? snapshot?.fetchedAt else { return true }
        return Date().timeIntervalSince(last) >= gap(interval: interval, active: active) - 1
    }

    /// For on-demand checks (opening the popover, launch): only when the numbers are older
    /// than `maxAge`, we haven't just asked, and Anthropic hasn't asked us to wait.
    func canRefreshNow(maxAge: TimeInterval) -> Bool {
        if isRefreshing || inBackoff { return false }
        if let last = lastAttempt, Date().timeIntervalSince(last) < 60 { return false }
        guard let s = snapshot else { return true }
        return Date().timeIntervalSince(s.fetchedAt) > maxAge
    }

    /// Full resync: forget the cached login, clear any backoff or error, re-read the Claude Code
    /// login from the Keychain, pick up the latest status line data and fetch fresh numbers.
    func resync() async {
        while isRefreshing { try? await Task.sleep(for: .milliseconds(100)) }
        login = nil
        plan = nil
        bridgeMTime = nil
        ingestBridge()
        // Keep Anthropic's wait: asking again during it only extends the limit.
        if inBackoff { return }
        connection = .checking
        await refresh(force: true)
    }

    // MARK: Claude Code status line bridge (no network)

    func ingestBridge() {
        let path = StatusLineBridge.dataURL.path
        guard let m = (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date,
              m != bridgeMTime else { return }
        bridgeMTime = m
        guard let data = try? Data(contentsOf: StatusLineBridge.dataURL),
              let live = UsageStore.parseStatusLine(data) else { return }
        bridgeLastSeen = m
        if let cur = snapshot, cur.fetchedAt >= m { return }
        apply(UsageSnapshot(session: live.session ?? snapshot?.session, weekly: live.weekly ?? snapshot?.weekly,
                            opus: snapshot?.opus, sonnet: snapshot?.sonnet, fetchedAt: m), from: .claudeCode)
    }

    /// Claude Code's status line input carries `rate_limits.five_hour` / `seven_day` with
    /// `used_percentage` and `resets_at` (Unix seconds).
    nonisolated static func parseStatusLine(_ data: Data) -> (session: UsageWindow?, weekly: UsageWindow?)? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let limits = root["rate_limits"] as? [String: Any] ?? root
        func window(_ key: String) -> UsageWindow? {
            guard let w = limits[key] as? [String: Any],
                  let pct = (w["used_percentage"] as? NSNumber ?? w["utilization"] as? NSNumber)?.doubleValue else { return nil }
            var reset: Date?
            if let n = (w["resets_at"] as? NSNumber)?.doubleValue { reset = Date(timeIntervalSince1970: n > 1e12 ? n / 1000 : n) }
            else if let str = w["resets_at"] as? String { reset = parseDate(str) }
            return UsageWindow(utilization: max(0, pct), resetsAt: reset)
        }
        let s = window("five_hour"), w = window("seven_day")
        return (s == nil && w == nil) ? nil : (s, w)
    }

    private func apply(_ snap: UsageSnapshot, from src: Source) {
        let old = snapshot
        snapshot = snap
        source = src
        if let data = try? JSONEncoder().encode(snap) { UserDefaults.standard.set(data, forKey: "lastSnapshot") }
        onUpdate?(old, snap)
    }

    // MARK: Anthropic usage endpoint

    func refresh(force: Bool = false) async {
        // `force` skips the schedule, never Anthropic's wait.
        if isRefreshing || inBackoff { return }
        isRefreshing = true
        lastAttempt = Date()
        defer { isRefreshing = false }

        for attempt in 0..<2 {
            if login == nil || attempt > 0 || (login?.expiresAt.map { $0 < Date() } ?? false) {
                do { login = try ClaudeLogin.load() } catch {
                    login = nil
                    connection = .signedOut("Sign in to Claude Code to see your usage.")
                    return
                }
            }
            guard let login else { return }
            plan = login.plan
            switch await fetch(token: login.accessToken) {
            case .success(let snap):
                connection = .connected
                setBackoff(nil)
                rateLimitStreak = 0
                apply(snap, from: .api)
                return
            case .failure(let e):
                switch e {
                case .unauthorized where attempt == 0:
                    continue // Claude Code may have rotated the token; reload it once.
                case .unauthorized:
                    connection = .signedOut("Your Claude Code login has expired. Open Claude Code to sign in again.")
                case .rateLimited(let retry):
                    // Wait 5 min, doubling on repeated limits (max 1 h), plus a little jitter.
                    rateLimitStreak += 1
                    let wait = max(retry ?? 0, min(3600, 300 * pow(2, Double(rateLimitStreak - 1)))) + Double.random(in: 0...30)
                    let until = Date().addingTimeInterval(wait)
                    setBackoff(until)
                    connection = .rateLimited(until: until)
                case .network:
                    connection = .offline
                case .badResponse(let code):
                    setBackoff(Date().addingTimeInterval(300))
                    connection = .error("Usage service returned an error (\(code)).")
                }
                return
            }
        }
    }

    private func setBackoff(_ until: Date?) {
        backoffUntil = until
        let d = UserDefaults.standard
        if let until { d.set(until, forKey: "backoffUntil"); d.set(rateLimitStreak, forKey: "rateLimitStreak") }
        else { d.removeObject(forKey: "backoffUntil"); d.removeObject(forKey: "rateLimitStreak") }
    }

    enum FetchError: Error { case unauthorized, rateLimited(TimeInterval?), network(String), badResponse(Int) }

    private func fetch(token: String) async -> Result<UsageSnapshot, FetchError> {
        var req = URLRequest(url: URL(string: "https://api.anthropic.com/api/oauth/usage")!)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("Alpine/\(AppInfo.version) (macOS menu bar)", forHTTPHeaderField: "User-Agent")
        do {
            let (data, resp) = try await session.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            switch code {
            case 200:
                guard let snap = UsageStore.parse(data) else { return .failure(.badResponse(code)) }
                return .success(snap)
            case 401, 403: return .failure(.unauthorized)
            case 429:
                let retry = (resp as? HTTPURLResponse)?.value(forHTTPHeaderField: "retry-after").flatMap(TimeInterval.init)
                return .failure(.rateLimited(retry))
            default: return .failure(.badResponse(code))
            }
        } catch {
            return .failure(.network("Offline — showing the last known values."))
        }
    }

    nonisolated static func parse(_ data: Data) -> UsageSnapshot? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        func window(_ key: String) -> UsageWindow? {
            guard let w = root[key] as? [String: Any], let u = (w["utilization"] as? NSNumber)?.doubleValue else { return nil }
            return UsageWindow(utilization: max(0, u), resetsAt: (w["resets_at"] as? String).flatMap(parseDate))
        }
        let snap = UsageSnapshot(session: window("five_hour"), weekly: window("seven_day"),
                                 opus: window("seven_day_opus"), sonnet: window("seven_day_sonnet"), fetchedAt: Date())
        return (snap.session == nil && snap.weekly == nil) ? nil : snap
    }

    nonisolated static func parseDate(_ s: String) -> Date? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime]
        if let d = f.date(from: s) { return d }
        // Fractional seconds with more digits than the formatter accepts: drop them.
        if let r = s.range(of: #"\.\d+"#, options: .regularExpression) {
            return f.date(from: s.replacingCharacters(in: r, with: ""))
        }
        return nil
    }
}

// MARK: - Formatting helpers

enum AppInfo {
    static var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev" }
}

enum Fmt {
    static func countdown(to date: Date?, now: Date = Date()) -> String {
        guard let date else { return "—" }
        let s = max(0, Int(date.timeIntervalSince(now)))
        let d = s / 86400, h = (s % 86400) / 3600, m = (s % 3600) / 60
        if d > 0 { return "\(d)d \(h)h" }
        if h > 0 { return "\(h)h \(m)m" }
        return "\(max(m, s > 0 ? 1 : 0))m"
    }

    static func time(_ date: Date?, use24h: Bool) -> String {
        guard let date else { return "—" }
        let f = DateFormatter()
        f.locale = Locale.current
        f.dateFormat = use24h ? "HH:mm" : "h:mm a"
        return f.string(from: date)
    }

    /// "9:12 PM" today, "Mon 9:00 AM" otherwise.
    static func dayTime(_ date: Date?, use24h: Bool) -> String {
        guard let date else { return "—" }
        if Calendar.current.isDateInToday(date) { return time(date, use24h: use24h) }
        let f = DateFormatter()
        f.locale = Locale.current
        f.dateFormat = use24h ? "EEE HH:mm" : "EEE h:mm a"
        return f.string(from: date)
    }

    static func ago(_ date: Date?, now: Date = Date()) -> String {
        guard let date else { return "never" }
        let s = Int(now.timeIntervalSince(date))
        if s < 10 { return "just now" }
        if s < 60 { return "\(s) s ago" }
        if s < 3600 { return "\(s / 60) min ago" }
        return "\(s / 3600) h ago"
    }
}

/// Projects where the current session window will land, assuming the pace so far continues.
struct Pace {
    enum Kind { case onPace, ahead, reached, unknown }
    let kind: Kind
    let projectedPercent: Int
    let hitAt: Date?

    static let sessionLength: TimeInterval = 5 * 3600

    init(window: UsageWindow?, now: Date = Date()) {
        guard let w = window, let reset = w.resetsAt else { kind = .unknown; projectedPercent = 0; hitAt = nil; return }
        if w.utilization >= 100 { kind = .reached; projectedPercent = 100; hitAt = nil; return }
        let remaining = max(0, reset.timeIntervalSince(now))
        let elapsed = max(1, Pace.sessionLength - remaining)
        guard w.utilization > 0, elapsed > 60 else { kind = .onPace; projectedPercent = Int(w.utilization.rounded()); hitAt = nil; return }
        let rate = w.utilization / elapsed // percent per second
        let projected = w.utilization + rate * remaining
        projectedPercent = Int(projected.rounded())
        if projected >= 100 {
            kind = .ahead
            hitAt = now.addingTimeInterval((100 - w.utilization) / rate)
        } else {
            kind = .onPace
            hitAt = nil
        }
    }

    static func elapsedFraction(_ window: UsageWindow?, now: Date = Date()) -> Double? {
        guard let reset = window?.resetsAt else { return nil }
        let remaining = reset.timeIntervalSince(now)
        return min(1, max(0, 1 - remaining / sessionLength))
    }
}
