import Foundation

public struct GitIgnoreChecker: Sendable {
    private struct Rule: Sendable {
        let pattern: String
        let negated: Bool
    }

    private let rules: [Rule]

    public init(projectRoot: String) {
        var collected: [Rule] = []
        let rootURL = URL(fileURLWithPath: projectRoot)
        var candidateFiles = [rootURL.appendingPathComponent(".gitignore")]
        if let gitDir = Self.resolveGitDirectory(projectRoot: projectRoot) {
            candidateFiles.append(gitDir.appendingPathComponent("info/exclude"))
        }
        for fileURL in candidateFiles {
            if let content = try? String(contentsOf: fileURL, encoding: .utf8) {
                for rawLine in content.components(separatedBy: .newlines) {
                    let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
                    if trimmed.isEmpty || trimmed.hasPrefix("#") {
                        continue
                    }
                    if trimmed.hasPrefix("!") {
                        let p = String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces)
                        if !p.isEmpty {
                            collected.append(Rule(pattern: p, negated: true))
                        }
                    } else {
                        collected.append(Rule(pattern: trimmed, negated: false))
                    }
                }
            }
        }
        self.rules = collected
    }

    public init(patterns: [String]) {
        self.rules = patterns.compactMap { raw in
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { return nil }
            if trimmed.hasPrefix("!") {
                let p = String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces)
                return p.isEmpty ? nil : Rule(pattern: p, negated: true)
            }
            return Rule(pattern: trimmed, negated: false)
        }
    }

    /// Resolves `.git` whether it is a standard directory or a worktree/submodule pointer file (`gitdir: ...`).
    public static func resolveGitDirectory(projectRoot: String) -> URL? {
        let rootURL = URL(fileURLWithPath: projectRoot).standardizedFileURL
        let dotGit = rootURL.appendingPathComponent(".git")
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: dotGit.path, isDirectory: &isDir) else {
            return nil
        }
        if isDir.boolValue {
            return dotGit
        }
        guard let content = try? String(contentsOf: dotGit, encoding: .utf8) else {
            return nil
        }
        for line in content.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.lowercased().hasPrefix("gitdir:") {
                let rawPath = trimmed.dropFirst("gitdir:".count).trimmingCharacters(in: .whitespaces)
                guard !rawPath.isEmpty else { return nil }
                let resolved: URL
                if rawPath.hasPrefix("/") {
                    resolved = URL(fileURLWithPath: rawPath).standardizedFileURL
                } else {
                    resolved = rootURL.appendingPathComponent(rawPath).standardizedFileURL
                }
                // Worktrees share info/exclude under commondir when present
                let commonDirFile = resolved.appendingPathComponent("commondir")
                if let commonRaw = try? String(contentsOf: commonDirFile, encoding: .utf8)
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                   !commonRaw.isEmpty {
                    let commonURL = commonRaw.hasPrefix("/")
                        ? URL(fileURLWithPath: commonRaw).standardizedFileURL
                        : resolved.appendingPathComponent(commonRaw).standardizedFileURL
                    if FileManager.default.fileExists(atPath: commonURL.path) {
                        return commonURL
                    }
                }
                return resolved
            }
        }
        return nil
    }

    /// Returns true if a project-relative path (e.g. ".claude/skills/my-skill") is excluded by git rules.
    /// Evaluates rules in order so later `!` negation rules override earlier ignores.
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

        var excluded = false
        for rule in rules {
            let pattern = rule.pattern.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            if pattern.isEmpty { continue }

            let matched: Bool
            if prefixes.contains(pattern) || normalized == pattern || normalized.hasPrefix(pattern + "/") {
                matched = true
            } else if !pattern.contains("/") {
                matched = segments.contains { wildcardMatch(pattern: pattern, text: $0) }
            } else {
                matched = prefixes.contains { wildcardMatch(pattern: pattern, text: $0) }
            }

            if matched {
                excluded = !rule.negated
            }
        }
        return excluded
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

    private static let markerComment = "# Added by SkillScope (项目用户)"

    public static func ensureGitExclude(projectRoot: String, relativePath: String) throws {
        guard let gitDir = resolveGitDirectory(projectRoot: projectRoot) else {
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
        updated.append("\(markerComment)\n\(entry)/\n")
        try updated.write(to: excludeFile, atomically: true, encoding: .utf8)
    }

    public static func removeGitExclude(projectRoot: String, relativePath: String) throws {
        guard let gitDir = resolveGitDirectory(projectRoot: projectRoot) else {
            return
        }
        let excludeFile = gitDir.appendingPathComponent("info/exclude")
        guard let existing = try? String(contentsOf: excludeFile, encoding: .utf8) else {
            return
        }
        let entry = relativePath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let rawLines = existing.components(separatedBy: "\n")
        var result: [String] = []
        var changed = false
        var idx = 0

        while idx < rawLines.count {
            let trimmed = rawLines[idx].trimmingCharacters(in: .whitespaces)
            // Drop paired SkillScope comment right before the matching entry
            if trimmed == markerComment, idx + 1 < rawLines.count {
                let nextTrimmed = rawLines[idx + 1].trimmingCharacters(in: .whitespaces)
                if nextTrimmed == entry || nextTrimmed == entry + "/" {
                    changed = true
                    idx += 2
                    continue
                }
            }
            if trimmed == entry || trimmed == entry + "/" {
                changed = true
                idx += 1
                continue
            }
            result.append(rawLines[idx])
            idx += 1
        }

        guard changed else { return }
        var output = result.joined(separator: "\n")
        if !output.isEmpty && !output.hasSuffix("\n") {
            output.append("\n")
        }
        try output.write(to: excludeFile, atomically: true, encoding: .utf8)
    }
}
