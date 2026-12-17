import AppKit

/// `Alpine --selftest` fetches usage once and prints the parsed numbers (never the token), then exits.
if CommandLine.arguments.contains("--selftest") {
    do {
        let login = try ClaudeLogin.load()
        print("login: found · plan \(login.plan ?? "unknown") · expires \(login.expiresAt.map { "\($0)" } ?? "unknown")")
        var req = URLRequest(url: URL(string: "https://api.anthropic.com/api/oauth/usage")!)
        req.setValue("Bearer \(login.accessToken)", forHTTPHeaderField: "Authorization")
        req.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
        req.setValue("Alpine/\(AppInfo.version) (macOS menu bar)", forHTTPHeaderField: "User-Agent")
        let sem = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var output = ""
        URLSession.shared.dataTask(with: req) { data, resp, err in
            let code = (resp as? HTTPURLResponse)?.statusCode ?? -1
            if let data, let s = UsageStore.parse(data) {
                func f(_ w: UsageWindow?) -> String { w.map { "\($0.utilization)% resets \($0.resetsAt.map { "\($0)" } ?? "—")" } ?? "none" }
                output = "http \(code)\nsession: \(f(s.session))\nweekly:  \(f(s.weekly))\nopus:    \(f(s.opus))\nsonnet:  \(f(s.sonnet))"
            } else {
                output = "http \(code) retry-after \((resp as? HTTPURLResponse)?.value(forHTTPHeaderField: "retry-after") ?? "none") · could not parse · body: \(data.flatMap { String(data: $0.prefix(400), encoding: .utf8) } ?? "none") \(err.map { "· \($0.localizedDescription)" } ?? "")"
            }
            sem.signal()
        }.resume()
        sem.wait()
        print(output)
        exit(0)
    } catch {
        print("login: not found (\(error))")
        exit(1)
    }
}

#if DEBUG
if let i = CommandLine.arguments.firstIndex(of: "--snapshot"), i + 1 < CommandLine.arguments.count {
    MainActor.assumeIsolated { DevSnapshot.run(dir: CommandLine.arguments[i + 1]) }
}
if let i = CommandLine.arguments.firstIndex(of: "--parse-statusline"), i + 1 < CommandLine.arguments.count {
    let r = (try? Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[i + 1]))).flatMap(UsageStore.parseStatusLine)
    print("session: \(r?.session.map { "\($0.utilization)% resets \($0.resetsAt.map { "\($0)" } ?? "—")" } ?? "none")")
    print("weekly:  \(r?.weekly.map { "\($0.utilization)% resets \($0.resetsAt.map { "\($0)" } ?? "—")" } ?? "none")")
    exit(0)
}
if let i = CommandLine.arguments.firstIndex(of: "--test-install"), i + 1 < CommandLine.arguments.count {
    MainActor.assumeIsolated { DevSnapshot.testInstall(dmg: CommandLine.arguments[i + 1]) }
}
#endif

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    withExtendedLifetime(delegate) { app.run() }
}
