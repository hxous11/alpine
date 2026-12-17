import Foundation

/// Claude Code passes live rate-limit numbers to its status line command on every update.
/// One line in that script copies them to a file Alpine reads, so while Claude Code is open
/// Alpine needs no requests to Anthropic at all (and can't be rate limited).
enum StatusLineBridge {
    static let marker = "# alpine-bridge"
    static let dataURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Alpine/statusline.json")

    /// The line added right after `input=$(cat)`. It runs silently and never changes the status line.
    static let line = #"{ d="$HOME/Library/Application Support/Alpine"; mkdir -p "$d" && printf '%s' "$input" > "$d/statusline.json.tmp" && mv -f "$d/statusline.json.tmp" "$d/statusline.json"; } 2>/dev/null & "# + marker

    enum Status: Equatable {
        case installed(String)
        case available(String)       // a script we can add the line to
        case manual(String)          // a script we can't safely edit automatically
        case noStatusLine
    }

    private static let inputPattern = #"^\s*input=\$\(cat\)\s*$"#

    static func status() -> Status {
        guard let path = scriptPath() else { return .noStatusLine }
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return .manual(path) }
        if text.contains(marker) { return .installed(path) }
        let canEdit = FileManager.default.isWritableFile(atPath: path)
            && text.components(separatedBy: "\n").contains { $0.range(of: inputPattern, options: .regularExpression) != nil }
        return canEdit ? .available(path) : .manual(path)
    }

    static func install() throws {
        guard case .available(let path) = status() else { return }
        var lines = try String(contentsOfFile: path, encoding: .utf8).components(separatedBy: "\n")
        guard let i = lines.firstIndex(where: { $0.range(of: inputPattern, options: .regularExpression) != nil }) else { return }
        lines.insert(line, at: i + 1)
        try lines.joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8)
    }

    static func uninstall() throws {
        guard case .installed(let path) = status() else { return }
        let lines = try String(contentsOfFile: path, encoding: .utf8).components(separatedBy: "\n")
        try lines.filter { !$0.contains(marker) }.joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8)
        try? FileManager.default.removeItem(at: dataURL)
    }

    /// Finds the script file in `statusLine.command` of ~/.claude/settings.json.
    static func scriptPath() -> String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let settings = URL(fileURLWithPath: home + "/.claude/settings.json")
        guard let data = try? Data(contentsOf: settings),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let sl = json["statusLine"] as? [String: Any],
              let command = sl["command"] as? String else { return nil }
        for raw in command.split(separator: " ") {
            var token = String(raw).trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            token = token.replacingOccurrences(of: "$HOME", with: home)
            if token.hasPrefix("~/") { token = home + token.dropFirst(1) }
            if token.hasPrefix("/"), FileManager.default.fileExists(atPath: token),
               !token.hasPrefix("/bin/"), !token.hasPrefix("/usr/") { return token }
        }
        return nil
    }
}
