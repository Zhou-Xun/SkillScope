import Foundation

public enum FrontmatterParser {
    public struct ParsedDocument: Equatable, Sendable {
        public let frontmatter: SkillFrontmatter
        public let body: String

        public init(frontmatter: SkillFrontmatter, body: String) {
            self.frontmatter = frontmatter
            self.body = body
        }
    }

    public static func parse(markdown: String) -> ParsedDocument {
        let normalized = markdown.replacingOccurrences(of: "\r\n", with: "\n")
        let lines = normalized.components(separatedBy: "\n")
        guard let first = lines.first?.trimmingCharacters(in: .whitespaces), first == "---" else {
            return ParsedDocument(frontmatter: SkillFrontmatter(), body: normalized)
        }

        var closingIndex: Int?
        for idx in 1..<lines.count {
            let trimmed = lines[idx].trimmingCharacters(in: .whitespaces)
            if trimmed == "---" || trimmed == "..." {
                closingIndex = idx
                break
            }
        }

        guard let endIdx = closingIndex else {
            return ParsedDocument(frontmatter: SkillFrontmatter(), body: normalized)
        }

        let yamlLines = Array(lines[1..<endIdx])
        let body = lines[(endIdx + 1)...].joined(separator: "\n")
        let fields = parseSimpleYAML(lines: yamlLines)

        let name = fields["name"]?.trimmingCharacters(in: .whitespacesAndNewlines)
        let description = fields["description"]?.trimmingCharacters(in: .whitespacesAndNewlines)
        let disableVal = fields["disable-model-invocation"]?.lowercased()
        let disableModelInvocation = (disableVal == "true" || disableVal == "yes")

        return ParsedDocument(
            frontmatter: SkillFrontmatter(
                name: (name?.isEmpty == false) ? name : nil,
                description: (description?.isEmpty == false) ? description : nil,
                disableModelInvocation: disableModelInvocation,
                rawFields: fields
            ),
            body: body
        )
    }

    public static func renderTemplate(
        name: String,
        description: String,
        disableModelInvocation: Bool = false,
        instructions: String = ""
    ) -> String {
        let safeDesc = quoteYAMLStringIfNeeded(description)
        var lines = [
            "---",
            "name: \(name)",
            "description: \(safeDesc)"
        ]
        if disableModelInvocation {
            lines.append("disable-model-invocation: true")
        }
        lines.append("---")
        lines.append("")
        lines.append("# \(name)")
        lines.append("")
        let trimmedBody = instructions.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedBody.isEmpty {
            lines.append("Describe when and how the agent should execute this skill.")
        } else {
            lines.append(trimmedBody)
        }
        lines.append("")
        return lines.joined(separator: "\n")
    }

    private static func quoteYAMLStringIfNeeded(_ value: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let needsQuotes = trimmed.contains(":") || trimmed.contains("#") || trimmed.contains("\"") || trimmed.contains("\n") || trimmed.hasPrefix("-") || trimmed.hasPrefix("[") || trimmed.hasPrefix("{")
        if !needsQuotes {
            return trimmed
        }
        let escaped = trimmed
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: " ")
        return "\"\(escaped)\""
    }

    private static func parseSimpleYAML(lines: [String]) -> [String: String] {
        var result: [String: String] = [:]
        var idx = 0

        while idx < lines.count {
            let line = lines[idx]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") {
                idx += 1
                continue
            }
            // Only parse top-level keys (no leading indent)
            if line.first == " " || line.first == "\t" {
                idx += 1
                continue
            }
            guard let colonIndex = line.firstIndex(of: ":") else {
                idx += 1
                continue
            }

            let key = String(line[..<colonIndex]).trimmingCharacters(in: .whitespaces)
            let rawValue = String(line[line.index(after: colonIndex)...]).trimmingCharacters(in: .whitespaces)

            if rawValue == "|" || rawValue == "|-" || rawValue == ">" || rawValue == ">-" {
                let fold = rawValue.hasPrefix(">")
                var blockLines: [String] = []
                idx += 1
                while idx < lines.count {
                    let sub = lines[idx]
                    if sub.trimmingCharacters(in: .whitespaces).isEmpty {
                        blockLines.append("")
                        idx += 1
                        continue
                    }
                    if sub.first == " " || sub.first == "\t" {
                        blockLines.append(sub.trimmingCharacters(in: .whitespaces))
                        idx += 1
                    } else {
                        break
                    }
                }
                let joined = fold
                    ? blockLines.filter { !$0.isEmpty }.joined(separator: " ")
                    : blockLines.joined(separator: "\n")
                result[key] = joined.trimmingCharacters(in: .whitespacesAndNewlines)
            } else if rawValue.isEmpty {
                // Skip nested map or array lines gracefully
                idx += 1
                var nested: [String] = []
                while idx < lines.count {
                    let sub = lines[idx]
                    if sub.first == " " || sub.first == "\t" {
                        nested.append(sub.trimmingCharacters(in: .whitespaces))
                        idx += 1
                    } else {
                        break
                    }
                }
                if !nested.isEmpty {
                    result[key] = nested.joined(separator: "; ")
                }
            } else {
                result[key] = unquoteYAML(rawValue)
                idx += 1
            }
        }
        return result
    }

    private static func unquoteYAML(_ raw: String) -> String {
        if raw.count >= 2 && ((raw.hasPrefix("\"") && raw.hasSuffix("\"")) || (raw.hasPrefix("'") && raw.hasSuffix("'"))) {
            let inner = String(raw.dropFirst().dropLast())
            if raw.hasPrefix("\"") {
                return inner
                    .replacingOccurrences(of: "\\\"", with: "\"")
                    .replacingOccurrences(of: "\\\\", with: "\\")
            }
            return inner.replacingOccurrences(of: "''", with: "'")
        }
        return raw
    }
}
