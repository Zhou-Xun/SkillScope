import Foundation
import Darwin

public enum TranscriptParsers {
    private static let skillMdNeedle = Array("SKILL.md".utf8)
    private static let skillToolNeedle = Array("\"Skill\"".utf8)
    private static let commandNameNeedle = Array("<command-name>".utf8)

    public static func parseFile(
        url: URL,
        source: UsageSourceKind,
        knownSkillNames: Set<String>
    ) -> [UsageEvent] {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe), !data.isEmpty else {
            return []
        }

        let hasCandidate = data.withUnsafeBytes { rawBuf -> Bool in
            guard let base = rawBuf.baseAddress else { return false }
            let len = rawBuf.count
            if containsBytes(haystack: base, haystackLen: len, needle: skillMdNeedle) {
                return true
            }
            if source == .claude {
                if containsBytes(haystack: base, haystackLen: len, needle: skillToolNeedle) {
                    return true
                }
                if containsBytes(haystack: base, haystackLen: len, needle: commandNameNeedle) {
                    return true
                }
            }
            return false
        }

        guard hasCandidate else { return [] }

        let fileMtime = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date()
        let sessionId = deriveSessionId(url: url, source: source)
        var sessionCwd: String?
        var projectHint = deriveInitialProjectHint(url: url, source: source)

        var rawEvents: [UsageEvent] = []
        let isoFrac = ISO8601DateFormatter()
        isoFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let isoBasic = ISO8601DateFormatter()

        data.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return }
            let bytes = rawBuf.bindMemory(to: UInt8.self)
            let total = bytes.count
            var lineStart = 0
            var lineIndex = 0

            while lineStart < total {
                var lineEnd = lineStart
                while lineEnd < total && bytes[lineEnd] != 0x0A {
                    lineEnd += 1
                }
                let lineLen = lineEnd - lineStart
                let linePtr = base.advanced(by: lineStart)

                // Extract full Codex cwd from session_meta on line 0 (up to 131 KB)
                if source == .codex && lineIndex == 0 && lineLen > 0 {
                    let probeLen = min(lineLen, 131_072)
                    let lineData = Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: linePtr), count: probeLen, deallocator: .none)
                    if let cwd = extractCwdFromSessionMeta(data: lineData) {
                        sessionCwd = cwd
                        projectHint = URL(fileURLWithPath: cwd).lastPathComponent
                    }
                }

                if lineLen > 0 && lineLen < 2_000_000 {
                    let lineHasSkillMd = containsBytes(haystack: linePtr, haystackLen: lineLen, needle: skillMdNeedle)
                    let lineHasClaudeTool = source == .claude && (
                        containsBytes(haystack: linePtr, haystackLen: lineLen, needle: skillToolNeedle) ||
                        containsBytes(haystack: linePtr, haystackLen: lineLen, needle: commandNameNeedle)
                    )

                    if lineHasSkillMd || lineHasClaudeTool {
                        let lineData = Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: linePtr), count: lineLen, deallocator: .none)
                        switch source {
                        case .cursor:
                            parseCursorLine(
                                data: lineData,
                                sessionId: sessionId,
                                projectHint: projectHint,
                                fallbackDate: fileMtime,
                                isoFrac: isoFrac,
                                isoBasic: isoBasic,
                                into: &rawEvents
                            )
                        case .antigravity:
                            parseAntigravityLine(
                                data: lineData,
                                sessionId: sessionId,
                                projectHint: projectHint,
                                fallbackDate: fileMtime,
                                isoFrac: isoFrac,
                                isoBasic: isoBasic,
                                into: &rawEvents
                            )
                        case .codex:
                            parseCodexLine(
                                data: lineData,
                                sessionId: sessionId,
                                sessionCwd: sessionCwd,
                                projectHint: projectHint,
                                fallbackDate: fileMtime,
                                isoFrac: isoFrac,
                                isoBasic: isoBasic,
                                into: &rawEvents
                            )
                        case .claude:
                            parseClaudeLine(
                                data: lineData,
                                sessionId: sessionId,
                                projectHint: projectHint,
                                fallbackDate: fileMtime,
                                knownSkillNames: knownSkillNames,
                                isoFrac: isoFrac,
                                isoBasic: isoBasic,
                                into: &rawEvents
                            )
                        }
                    }
                }

                lineStart = lineEnd + 1
                lineIndex += 1
            }
        }

        return deduplicateSessionEvents(rawEvents)
    }

    // MARK: - Cursor JSONL

    private static func parseCursorLine(
        data: Data,
        sessionId: String,
        projectHint: String?,
        fallbackDate: Date,
        isoFrac: ISO8601DateFormatter,
        isoBasic: ISO8601DateFormatter,
        into out: inout [UsageEvent]
    ) {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (obj["role"] as? String) == "assistant",
              let message = obj["message"] as? [String: Any],
              let content = message["content"] as? [[String: Any]] else {
            return
        }
        let ts = parseTimestamp(obj["timestamp"] as? String, isoFrac: isoFrac, isoBasic: isoBasic) ?? fallbackDate
        for block in content {
            guard (block["type"] as? String) == "tool_use",
                  let toolName = block["name"] as? String,
                  let input = block["input"] as? [String: Any] else {
                continue
            }
            if toolName == "Read" || toolName == "read_file" {
                if let rawPath = (input["path"] as? String) ?? (input["file_path"] as? String),
                   let extracted = extractSkillFromPath(rawPath, relativeTo: nil) {
                    out.append(UsageEvent(
                        skillName: extracted.skillName,
                        skillPath: extracted.canonicalDir,
                        source: .cursor,
                        matchKind: .definitionRead,
                        sessionId: sessionId,
                        projectHint: projectHint,
                        timestamp: ts
                    ))
                }
            } else if toolName == "Skill", let skill = (input["skill"] as? String) ?? (input["name"] as? String) {
                let clean = skill.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
                if !clean.isEmpty {
                    out.append(UsageEvent(
                        skillName: clean,
                        skillPath: nil,
                        source: .cursor,
                        matchKind: .toolInvocation,
                        sessionId: sessionId,
                        projectHint: projectHint,
                        timestamp: ts
                    ))
                }
            }
        }
    }

    // MARK: - Antigravity JSONL

    private static func parseAntigravityLine(
        data: Data,
        sessionId: String,
        projectHint: String?,
        fallbackDate: Date,
        isoFrac: ISO8601DateFormatter,
        isoBasic: ISO8601DateFormatter,
        into out: inout [UsageEvent]
    ) {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let toolCalls = obj["tool_calls"] as? [[String: Any]] else {
            return
        }
        let ts = parseTimestamp(obj["created_at"] as? String, isoFrac: isoFrac, isoBasic: isoBasic) ?? fallbackDate
        for call in toolCalls {
            guard let name = call["name"] as? String,
                  (name == "read_file" || name == "view_file"),
                  let args = call["args"] as? [String: Any],
                  let rawPathVal = (args["Path"] as? String) ?? (args["AbsolutePath"] as? String) else {
                continue
            }
            let unquoted = unwrapNestedJSONQuotes(rawPathVal)
            if let extracted = extractSkillFromPath(unquoted, relativeTo: nil) {
                out.append(UsageEvent(
                    skillName: extracted.skillName,
                    skillPath: extracted.canonicalDir,
                    source: .antigravity,
                    matchKind: .definitionRead,
                    sessionId: sessionId,
                    projectHint: projectHint,
                    timestamp: ts
                ))
            }
        }
    }

    // MARK: - Codex JSONL

    private static func parseCodexLine(
        data: Data,
        sessionId: String,
        sessionCwd: String?,
        projectHint: String?,
        fallbackDate: Date,
        isoFrac: ISO8601DateFormatter,
        isoBasic: ISO8601DateFormatter,
        into out: inout [UsageEvent]
    ) {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (obj["type"] as? String) == "response_item",
              let payload = obj["payload"] as? [String: Any],
              let payloadType = payload["type"] as? String,
              (payloadType == "function_call" || payloadType == "custom_tool_call") else {
            return
        }

        let ts = parseTimestamp(obj["timestamp"] as? String, isoFrac: isoFrac, isoBasic: isoBasic) ?? fallbackDate
        let rawArgs = (payload["arguments"] as? String) ?? (payload["input"] as? String) ?? ""
        guard rawArgs.contains("SKILL.md") else { return }

        // Ignore commands that are clearly writing/deleting/renaming SKILL.md rather than loading it
        if isLikelyWriteOrMaintenanceCommand(rawArgs) {
            return
        }

        for candidatePath in extractSkillPathsFromText(rawArgs) {
            if let extracted = extractSkillFromPath(candidatePath, relativeTo: sessionCwd) {
                out.append(UsageEvent(
                    skillName: extracted.skillName,
                    skillPath: extracted.canonicalDir,
                    source: .codex,
                    matchKind: .definitionRead,
                    sessionId: sessionId,
                    projectHint: projectHint,
                    timestamp: ts
                ))
            }
        }
    }

    private static func isLikelyWriteOrMaintenanceCommand(_ rawArgs: String) -> Bool {
        let lower = rawArgs.lowercased()
        let writeSignals = [
            "cat >", "cat >>", "tee ", "rm -", "mv ", "write_text(", ".write("
        ]
        for sig in writeSignals {
            if lower.contains(sig) {
                return true
            }
        }
        return false
    }

    // MARK: - Claude Code JSONL

    private static func parseClaudeLine(
        data: Data,
        sessionId: String,
        projectHint: String?,
        fallbackDate: Date,
        knownSkillNames: Set<String>,
        isoFrac: ISO8601DateFormatter,
        isoBasic: ISO8601DateFormatter,
        into out: inout [UsageEvent]
    ) {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return
        }
        let ts = parseTimestamp(obj["timestamp"] as? String, isoFrac: isoFrac, isoBasic: isoBasic) ?? fallbackDate
        let recordType = (obj["type"] as? String) ?? (obj["role"] as? String) ?? ""

        if recordType == "assistant",
           let message = obj["message"] as? [String: Any],
           let content = message["content"] as? [[String: Any]] {
            for block in content {
                guard (block["type"] as? String) == "tool_use",
                      let name = block["name"] as? String,
                      let input = block["input"] as? [String: Any] else {
                    continue
                }
                if name == "Skill", let skill = (input["skill"] as? String) ?? (input["name"] as? String) {
                    let clean = skill.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
                    if !clean.isEmpty {
                        out.append(UsageEvent(
                            skillName: clean,
                            skillPath: nil,
                            source: .claude,
                            matchKind: .toolInvocation,
                            sessionId: sessionId,
                            projectHint: projectHint,
                            timestamp: ts
                        ))
                    }
                } else if name == "Read",
                          let rawPath = (input["file_path"] as? String) ?? (input["path"] as? String),
                          let extracted = extractSkillFromPath(rawPath, relativeTo: nil) {
                    out.append(UsageEvent(
                        skillName: extracted.skillName,
                        skillPath: extracted.canonicalDir,
                        source: .claude,
                        matchKind: .definitionRead,
                        sessionId: sessionId,
                        projectHint: projectHint,
                        timestamp: ts
                    ))
                }
            }
        } else if recordType == "user",
                  let message = obj["message"] as? [String: Any] {
            var userTexts: [String] = []
            if let text = message["content"] as? String {
                userTexts.append(text)
            } else if let blocks = message["content"] as? [[String: Any]] {
                for block in blocks {
                    if let text = block["text"] as? String {
                        userTexts.append(text)
                    }
                }
            }
            for text in userTexts {
                if let start = text.range(of: "<command-name>"),
                   let end = text.range(of: "</command-name>", range: start.upperBound..<text.endIndex) {
                    let cmd = String(text[start.upperBound..<end.lowerBound])
                        .trimmingCharacters(in: CharacterSet(charactersIn: "/ \n\t"))
                    if !cmd.isEmpty && (knownSkillNames.isEmpty || knownSkillNames.contains(cmd.lowercased())) {
                        out.append(UsageEvent(
                            skillName: cmd,
                            skillPath: nil,
                            source: .claude,
                            matchKind: .slashCommand,
                            sessionId: sessionId,
                            projectHint: projectHint,
                            timestamp: ts
                        ))
                    }
                }
            }
        }
    }

    // MARK: - Helpers

    private static func deduplicateSessionEvents(_ events: [UsageEvent]) -> [UsageEvent] {
        guard events.count > 1 else { return events }
        var kept: [UsageEvent] = []
        var lastSeenByKey: [String: Date] = [:]

        for ev in events.sorted(by: { $0.timestamp < $1.timestamp }) {
            let dedupKey = "\(ev.source.rawValue)|\(ev.sessionId)|\(ev.skillName.lowercased())|\(ev.skillPath ?? "")"
            if let prev = lastSeenByKey[dedupKey], abs(ev.timestamp.timeIntervalSince(prev)) < 300 {
                continue
            }
            lastSeenByKey[dedupKey] = ev.timestamp
            kept.append(ev)
        }
        return kept
    }

    public static func extractSkillFromPath(
        _ rawPath: String,
        relativeTo baseDirectory: String? = nil,
        homeDirectory: String = FileManager.default.homeDirectoryForCurrentUser.path
    ) -> (skillName: String, canonicalDir: String)? {
        var cleaned = rawPath
            .trimmingCharacters(in: CharacterSet(charactersIn: "\"'` \n\t§•·"))
            .replacingOccurrences(of: "\\/", with: "/")

        guard cleaned.hasSuffix("/SKILL.md") else {
            return nil
        }

        // Reject shell globs, template fragments, or malformed code tokens
        let forbiddenChars = CharacterSet(charactersIn: "*?{}()[]<>|;\\")
        if cleaned.rangeOfCharacter(from: forbiddenChars) != nil {
            return nil
        }

        // Expand ~/, $HOME/, ${HOME}/
        if cleaned.hasPrefix("~/") {
            cleaned = homeDirectory + String(cleaned.dropFirst())
        } else if cleaned.hasPrefix("$HOME/") {
            cleaned = homeDirectory + String(cleaned.dropFirst("$HOME".count))
        } else if cleaned.hasPrefix("${HOME}/") {
            cleaned = homeDirectory + String(cleaned.dropFirst("${HOME}".count))
        }

        // Reject unexpanded shell variables like $S/SKILL.md
        if cleaned.contains("$") {
            return nil
        }

        let resolvedURL: URL
        if cleaned.hasPrefix("/") {
            resolvedURL = URL(fileURLWithPath: cleaned).standardizedFileURL
        } else if let base = baseDirectory, !base.isEmpty {
            resolvedURL = URL(fileURLWithPath: base)
                .appendingPathComponent(cleaned)
                .standardizedFileURL
        } else {
            return nil
        }

        let dirURL = resolvedURL.deletingLastPathComponent()
        let folderName = dirURL.lastPathComponent
        guard !folderName.isEmpty,
              folderName != "/",
              folderName != ".",
              folderName != "..",
              folderName != "skills",
              folderName != "drafts" else {
            return nil
        }
        let canonicalDir = dirURL.resolvingSymlinksInPath().standardizedFileURL.path
        return (folderName, canonicalDir)
    }

    public static func extractSkillPathsFromText(_ text: String) -> [String] {
        // Normalize escaped quotes/newlines inside JSON-encoded argument strings
        let normalized = text
            .replacingOccurrences(of: "\\n", with: "\n")
            .replacingOccurrences(of: "\\t", with: "\t")
            .replacingOccurrences(of: "\\\"", with: "\"")

        var found: [String] = []
        let chars = Array(normalized)
        let needle = Array("SKILL.md")
        guard chars.count >= needle.count else { return [] }

        let delimiters: Set<Character> = [
            "\"", "'", "`", " ", "\n", "\r", "\t",
            "(", ")", "[", "]", "{", "}", "<", ">",
            "=", ",", ";", "|", ":", "\\", "§"
        ]

        var idx = 0
        while idx <= chars.count - needle.count {
            var matched = true
            for j in 0..<needle.count {
                if chars[idx + j] != needle[j] {
                    matched = false
                    break
                }
            }
            if matched {
                var start = idx
                while start > 0 {
                    let c = chars[start - 1]
                    if delimiters.contains(c) {
                        // Allow ${HOME} braces if immediately preceded by $
                        if c == "{" && start >= 2 && chars[start - 2] == "$" {
                            start -= 1
                            continue
                        }
                        if c == "}" {
                            // Check if this closes ${HOME}
                            if start >= 6 && String(chars[(start - 6)..<start]) == "${HOME}" {
                                start -= 1
                                continue
                            }
                        }
                        break
                    }
                    start -= 1
                }
                let candidate = String(chars[start..<(idx + needle.count)])
                if candidate.contains("/") {
                    found.append(candidate)
                }
                idx += needle.count
            } else {
                idx += 1
            }
        }
        return found
    }

    private static func extractCwdFromSessionMeta(data: Data) -> String? {
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let payload = obj["payload"] as? [String: Any],
           let cwd = payload["cwd"] as? String,
           !cwd.isEmpty {
            return cwd
        }
        if let text = String(data: data, encoding: .utf8),
           let keyRange = text.range(of: "\"cwd\"") {
            let afterKey = text[keyRange.upperBound...]
            if let colon = afterKey.firstIndex(of: ":") {
                let afterColon = afterKey[afterKey.index(after: colon)...].drop(while: { $0 == " " || $0 == "\t" })
                if afterColon.first == "\"" {
                    let body = afterColon.dropFirst()
                    if let endQuote = body.firstIndex(of: "\"") {
                        return String(body[..<endQuote]).replacingOccurrences(of: "\\/", with: "/")
                    }
                }
            }
        }
        return nil
    }

    private static func unwrapNestedJSONQuotes(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("\"") && s.hasSuffix("\"") && s.count >= 2 {
            s = String(s.dropFirst().dropLast())
        }
        return s.replacingOccurrences(of: "\\\"", with: "")
    }

    private static func parseTimestamp(
        _ raw: String?,
        isoFrac: ISO8601DateFormatter,
        isoBasic: ISO8601DateFormatter
    ) -> Date? {
        guard let raw, !raw.isEmpty else { return nil }
        return isoFrac.date(from: raw) ?? isoBasic.date(from: raw)
    }

    private static func deriveSessionId(url: URL, source: UsageSourceKind) -> String {
        switch source {
        case .antigravity:
            return url
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .lastPathComponent
        case .cursor, .codex, .claude:
            return url.deletingPathExtension().lastPathComponent
        }
    }

    private static func deriveInitialProjectHint(url: URL, source: UsageSourceKind) -> String? {
        switch source {
        case .cursor:
            let components = url.pathComponents
            if let idx = components.firstIndex(of: "projects"), idx + 1 < components.count {
                let raw = components[idx + 1]
                let parts = raw.split(separator: "-").map(String.init)
                return parts.suffix(2).joined(separator: "/")
            }
            return nil
        case .claude:
            let components = url.pathComponents
            if let idx = components.firstIndex(of: "projects"), idx + 1 < components.count {
                return components[idx + 1]
            }
            return nil
        case .codex, .antigravity:
            return nil
        }
    }

    private static func containsBytes(haystack: UnsafeRawPointer, haystackLen: Int, needle: [UInt8]) -> Bool {
        guard haystackLen >= needle.count, !needle.isEmpty else { return false }
        return needle.withUnsafeBytes { needleBuf in
            guard let needleBase = needleBuf.baseAddress else { return false }
            return memmem(haystack, haystackLen, needleBase, needleBuf.count) != nil
        }
    }
}
