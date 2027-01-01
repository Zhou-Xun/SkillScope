import Foundation

public struct GitIgnoreChecker: Sendable {
    private let patterns: [String]

    public init(projectRoot: String) {
        var collected: [String] = []
        let rootURL = URL(fileURLWithPath: projectRoot)
        let candidateFiles = [
            rootURL.appendingPathComponent(".gitignore"),
            rootURL.appendingPathComponent(".git/info/exclude")
        ]
        for fileURL in candidateFiles {
            if let content = try? String(contentsOf: fileURL, encoding: .utf8) {
                for rawLine in content.components(separatedBy: .newlines) {
                    let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
                    if trimmed.isEmpty || trimmed.hasPrefix("#") || trimmed.hasPrefix("!") {
                        continue
                    }
                    collected.append(trimmed)
                }
            }
        }
        self.patterns = collected
    }

    public init(patterns: [String]) {
        self.patterns = patterns
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") && !$0.hasPrefix("!") }
    }

    /// Returns true if a project-relative path (e.g. ".claude/skills/my-skill") is excluded by git rules.
    public func isExcluded(relativePath: String) -> Bool {
        let normalized = relativePath
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            .replacingOccurrences(of: "//", with: "/")
        guard !normalized.isEmpty else { return false }

        let segments = normalized.split(separator: "/").map(String.init)
        var prefixes: [String] = []
        var acc = ""
        for seg in segments {
            acc = acc.isEmpty ? seg : "\(acc)/\(seg)"
            prefixes.append(acc)
        }

        for rawPattern in patterns {
            let pattern = rawPattern.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            if pattern.isEmpty { continue }

            // Direct prefix or exact path match (covers ".claude/skills/foo", ".claude/skills/", ".agents/skills.local")
            if prefixes.contains(pattern) || normalized == pattern || normalized.hasPrefix(pattern + "/") {
                return true
            }

            // Basename / single-segment match (e.g. "*.local", "skills.local")
            if !pattern.contains("/") {
                for seg in segments {
                    if wildcardMatch(pattern: pattern, text: seg) {
                        return true
                    }
                }
            } else {
                // Path glob match against full path or any directory prefix
                for prefix in prefixes {
                    if wildcardMatch(pattern: pattern, text: prefix) {
                        return true
                    }
                }
            }
        }
        return false
    }

    private func wildcardMatch(pattern: String, text: String) -> Bool {
        let p = Array(pattern)
        let t = Array(text)
        var pi = 0
        var ti = 0
        var starIdx = -1
        var matchIdx = 0

        while ti < t.count {
            if pi < p.count && (p[pi] == "?" || p[pi] == t[ti]) {
                pi += 1
                ti += 1
            } else if pi < p.count && p[pi] == "*" {
                starIdx = pi
                matchIdx = ti
                pi += 1
            } else if starIdx != -1 {
                pi = starIdx + 1
                matchIdx += 1
                ti = matchIdx
            } else {
                return false
            }
        }

        while pi < p.count && p[pi] == "*" {
            pi += 1
        }
        return pi == p.count
    }

    public static func ensureGitExclude(projectRoot: String, relativePath: String) throws {
        let gitDir = URL(fileURLWithPath: projectRoot).appendingPathComponent(".git")
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: gitDir.path, isDirectory: &isDir), isDir.boolValue else {
            return
        }
        let infoDir = gitDir.appendingPathComponent("info")
        try FileManager.default.createDirectory(at: infoDir, withIntermediateDirectories: true)
        let excludeFile = infoDir.appendingPathComponent("exclude")
        let entry = relativePath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let existing = (try? String(contentsOf: excludeFile, encoding: .utf8)) ?? ""
        let lines = existing.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
        if lines.contains(entry) || lines.contains(entry + "/") {
            return
        }
        var updated = existing
        if !updated.isEmpty && !updated.hasSuffix("\n") {
            updated.append("\n")
        }
        updated.append("# Added by SkillScope (项目用户)\n\(entry)/\n")
        try updated.write(to: excludeFile, atomically: true, encoding: .utf8)
    }

    public static func removeGitExclude(projectRoot: String, relativePath: String) throws {
        let excludeFile = URL(fileURLWithPath: projectRoot)
            .appendingPathComponent(".git/info/exclude")
        guard let existing = try? String(contentsOf: excludeFile, encoding: .utf8) else {
            return
        }
        let entry = relativePath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let filtered = existing
            .components(separatedBy: .newlines)
            .filter { line in
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                return trimmed != entry && trimmed != entry + "/"
            }
        let output = filtered.joined(separator: "\n")
        try output.write(to: excludeFile, atomically: true, encoding: .utf8)
    }
}
