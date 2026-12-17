import AppKit
import Observation

/// Self-updater with no third-party framework: checks the latest GitHub release, downloads its
/// DMG, swaps the app bundle in place and relaunches.
@Observable @MainActor
final class Updater {
    enum State: Equatable {
        case idle
        case checking
        case upToDate
        case available(version: String)
        case downloading
        case installing
        case failed(String)
    }

    static let repo = "hxous11/alpine"
    static let checkEvery: TimeInterval = 24 * 3600

    private(set) var state: State = .idle
    private(set) var lastChecked: Date?
    private(set) var latestNotes: String?
    @ObservationIgnored private var dmgURL: URL?
    @ObservationIgnored var onFound: ((String) -> Void)?

    private let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.urlCache = nil
        c.timeoutIntervalForRequest = 20
        return URLSession(configuration: c)
    }()

    init() {
        let t = UserDefaults.standard.double(forKey: "updateLastChecked")
        lastChecked = t > 0 ? Date(timeIntervalSince1970: t) : nil
    }

    var availableVersion: String? { if case .available(let v) = state { return v }; return nil }
    var isBusy: Bool { state == .checking || state == .downloading || state == .installing }

    /// Called from the app tick: checks once a day when automatic updates are on.
    func checkIfDue() {
        guard Prefs.shared.autoUpdate, !isBusy, availableVersion == nil else { return }
        if let last = lastChecked, Date().timeIntervalSince(last) < Updater.checkEvery { return }
        Task { await check(userInitiated: false) }
    }

    func check(userInitiated: Bool) async {
        guard !isBusy else { return }
        state = .checking
        var req = URLRequest(url: URL(string: "https://api.github.com/repos/\(Updater.repo)/releases/latest")!)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("Alpine/\(AppInfo.version)", forHTTPHeaderField: "User-Agent")
        do {
            let (data, resp) = try await session.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            markChecked()
            guard code == 200 else {
                state = .failed(code == 404 ? "No public release found. The GitHub repository may be private."
                                            : code == 403 ? "GitHub is rate limiting checks. Try again later."
                                            : "Update server returned \(code).")
                return
            }
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let tag = json["tag_name"] as? String else { state = .failed("Couldn't read the release."); return }
            let latest = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
            let assets = json["assets"] as? [[String: Any]] ?? []
            dmgURL = assets.first { ($0["name"] as? String)?.hasSuffix(".dmg") == true }
                .flatMap { $0["browser_download_url"] as? String }.flatMap(URL.init(string:))
            latestNotes = json["body"] as? String
            if Updater.isNewer(latest, than: AppInfo.version), dmgURL != nil {
                state = .available(version: latest)
                if !userInitiated { onFound?(latest) }
            } else {
                state = .upToDate
            }
        } catch {
            state = .failed("Couldn't reach GitHub. Check your connection.")
        }
    }

    private func markChecked() {
        lastChecked = Date()
        UserDefaults.standard.set(lastChecked!.timeIntervalSince1970, forKey: "updateLastChecked")
    }

    static func isNewer(_ a: String, than b: String) -> Bool {
        let pa = a.split(separator: ".").map { Int($0.prefix { $0.isNumber }) ?? 0 }
        let pb = b.split(separator: ".").map { Int($0.prefix { $0.isNumber }) ?? 0 }
        for i in 0..<max(pa.count, pb.count) {
            let x = i < pa.count ? pa[i] : 0, y = i < pb.count ? pb[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    // MARK: Install

    func installAvailable() async {
        guard let url = dmgURL else { return }
        state = .downloading
        do {
            let (tmp, resp) = try await session.download(from: url)
            guard (resp as? HTTPURLResponse)?.statusCode == 200 else { state = .failed("Download failed."); return }
            let dmg = FileManager.default.temporaryDirectory.appendingPathComponent("Alpine-update-\(UUID().uuidString).dmg")
            try FileManager.default.moveItem(at: tmp, to: dmg)
            try await install(dmg: dmg)
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    enum InstallError: LocalizedError {
        case message(String)
        var errorDescription: String? { if case .message(let m) = self { return m }; return nil }
    }

    /// Mounts the DMG, verifies the app inside, then hands off to a tiny shell script that waits
    /// for Alpine to quit, swaps the bundle and relaunches.
    func install(dmg: URL) async throws {
        state = .installing
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("alpine-update-\(UUID().uuidString)")
        let mount = work.appendingPathComponent("mnt")
        let staged = work.appendingPathComponent("Alpine.app")
        try fm.createDirectory(at: mount, withIntermediateDirectories: true)

        guard await Self.run("/usr/bin/hdiutil", ["attach", dmg.path, "-nobrowse", "-readonly", "-noautoopen", "-mountpoint", mount.path]) == 0 else {
            throw InstallError.message("Couldn't open the downloaded installer.")
        }
        let source = mount.appendingPathComponent("Alpine.app")
        let copied = await Self.run("/usr/bin/ditto", [source.path, staged.path]) == 0
        _ = await Self.run("/usr/bin/hdiutil", ["detach", mount.path, "-quiet", "-force"])
        try? fm.removeItem(at: dmg) // done with the installer either way
        guard copied, let b = Bundle(url: staged), b.bundleIdentifier == Bundle.main.bundleIdentifier else {
            throw InstallError.message("The installer didn't contain Alpine.")
        }
        guard await Self.run("/usr/bin/codesign", ["--verify", "--deep", staged.path]) == 0 else {
            throw InstallError.message("The downloaded app failed its signature check.")
        }
        _ = await Self.run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", staged.path])

        let target = Bundle.main.bundleURL
        guard fm.isWritableFile(atPath: target.deletingLastPathComponent().path) else {
            // Can't replace in place (e.g. installed by another user): reveal the new copy instead.
            NSWorkspace.shared.activateFileViewerSelecting([staged])
            throw InstallError.message("Couldn't replace Alpine in \(target.deletingLastPathComponent().path). Drag the new copy there.")
        }

        let script = """
        while /bin/kill -0 \(ProcessInfo.processInfo.processIdentifier) 2>/dev/null; do /bin/sleep 0.2; done
        /bin/rm -rf "$1" && /usr/bin/ditto "$2" "$1" && /bin/rm -rf "$3"
        /usr/bin/open "$1"
        """
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", script, "sh", target.path, staged.path, work.path]
        try p.run()
        NSApp.terminate(nil)
    }

    nonisolated static func run(_ tool: String, _ args: [String]) async -> Int32 {
        await withCheckedContinuation { cont in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: tool)
            p.arguments = args
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            p.terminationHandler = { cont.resume(returning: $0.terminationStatus) }
            do { try p.run() } catch { cont.resume(returning: -1) }
        }
    }
}
