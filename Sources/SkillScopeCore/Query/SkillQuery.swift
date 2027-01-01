import Foundation

public enum SkillQueryParseError: LocalizedError, Equatable, Sendable {
    case unknownArgument(String)
    case missingValue(String)
    case invalidScope(String)
    case readOnlyUnsupported(String)

    public var errorDescription: String? {
        switch self {
        case .unknownArgument(let arg):
            return "Unknown argument: \(arg)"
        case .missingValue(let flag):
            return "Missing value for \(flag)"
        case .invalidScope(let value):
            let allowed = ScopeCategory.allCases.map(\.rawValue).joined(separator: ", ")
            return "Invalid scope '\(value)'. Expected one of: \(allowed)"
        case .readOnlyUnsupported(let verb):
            return "Command '\(verb)' is not supported. skillscope is strictly read-only; use the SkillScope app to modify skills."
        }
    }
}

public struct SkillQueryOptions: Equatable, Sendable {
    public var outputJSON: Bool
    public var includeUsage: Bool
    public var scopes: Set<ScopeCategory>
    public var unusedOnly: Bool
    public var duplicatesOnly: Bool
    public var excludeBuiltIn: Bool
    public var extraProjectPaths: [String]
    public var showHelp: Bool

    public init(
        outputJSON: Bool = false,
        includeUsage: Bool = false,
        scopes: Set<ScopeCategory> = [],
        unusedOnly: Bool = false,
        duplicatesOnly: Bool = false,
        excludeBuiltIn: Bool = false,
        extraProjectPaths: [String] = [],
        showHelp: Bool = false
    ) {
        self.outputJSON = outputJSON
        self.includeUsage = includeUsage
        self.scopes = scopes
        self.unusedOnly = unusedOnly
        self.duplicatesOnly = duplicatesOnly
        self.excludeBuiltIn = excludeBuiltIn
        self.extraProjectPaths = extraProjectPaths
        self.showHelp = showHelp
    }

    public var requiresUsageScan: Bool {
        includeUsage || unusedOnly
    }

    private static let readOnlyVerbs: Set<String> = [
        "delete", "trash", "remove", "rm",
        "move", "mv", "transfer", "copy", "cp",
        "disable", "enable", "toggle",
        "create", "new", "import", "edit",
        "write", "rename", "clean", "prune",
        "install", "uninstall"
    ]

    public static func parse(arguments: [String]) throws -> SkillQueryOptions {
        var options = SkillQueryOptions()
        var index = 0

        while index < arguments.count {
            let arg = arguments[index]
            switch arg {
            case "-h", "--help":
                options.showHelp = true
                index += 1

            case "--json":
                options.outputJSON = true
                index += 1

            case "--usage":
                options.includeUsage = true
                index += 1

            case "--unused":
                options.unusedOnly = true
                index += 1

            case "--duplicates":
                options.duplicatesOnly = true
                index += 1

            case "--no-builtin":
                options.excludeBuiltIn = true
                index += 1

            case "--scope":
                guard index + 1 < arguments.count else {
                    throw SkillQueryParseError.missingValue("--scope")
                }
                let next = arguments[index + 1]
                guard !next.isEmpty, !next.hasPrefix("-") else {
                    throw SkillQueryParseError.missingValue("--scope")
                }
                try parseScopes(next, into: &options.scopes)
                index += 2

            case "--project":
                guard index + 1 < arguments.count else {
                    throw SkillQueryParseError.missingValue("--project")
                }
                let next = arguments[index + 1]
                guard !next.isEmpty, !next.hasPrefix("-") else {
                    throw SkillQueryParseError.missingValue("--project")
                }
                options.extraProjectPaths.append(next)
                index += 2

            default:
                if arg.hasPrefix("--scope=") {
                    let raw = String(arg.dropFirst("--scope=".count))
                    guard !raw.isEmpty else {
                        throw SkillQueryParseError.missingValue("--scope")
                    }
                    try parseScopes(raw, into: &options.scopes)
                    index += 1
                } else if arg.hasPrefix("--project=") {
                    let raw = String(arg.dropFirst("--project=".count))
                    guard !raw.isEmpty else {
                        throw SkillQueryParseError.missingValue("--project")
                    }
                    options.extraProjectPaths.append(raw)
                    index += 1
                } else if readOnlyVerbs.contains(arg.lowercased()) {
                    throw SkillQueryParseError.readOnlyUnsupported(arg)
                } else {
                    throw SkillQueryParseError.unknownArgument(arg)
                }
            }
        }

        return options
    }

    private static func parseScopes(_ rawValue: String, into target: inout Set<ScopeCategory>) throws {
        let parts = rawValue.split(separator: ",", omittingEmptySubsequences: false)
        for part in parts {
            let trimmed = part.trimmingCharacters(in: .whitespaces)
            guard let category = ScopeCategory(rawValue: trimmed) else {
                throw SkillQueryParseError.invalidScope(trimmed)
            }
            target.insert(category)
        }
    }

    public static var helpText: String {
        """
        skillscope - Read-only query CLI for installed AI coding agent skills

        USAGE:
          skillscope [OPTIONS]

        OPTIONS:
          --json                 Emit structured JSON (schemaVersion 1)
          --scope <scopes>       Filter by scope: projectUser, projectGroup, allUsers
                                 Repeatable or comma-separated (default: all scopes)
          --usage                Include transcript usage statistics
          --unused               Show only skills with 0 recorded invocations (implies --usage)
          --duplicates           Show only skills installed in multiple locations
          --no-builtin           Exclude read-only built-in system skills
          --project <path>       Add a project directory to scan (repeatable)
          -h, --help             Show this help message

        READ-ONLY GUARANTEE:
          skillscope never creates, edits, moves, disables, or deletes skills.
          Use the SkillScope macOS app for any write operation.

        EXAMPLES:
          skillscope --json --unused
          skillscope --json --scope allUsers --duplicates --usage
          skillscope --scope projectUser,projectGroup --project /path/to/repo
        """
    }
}

public struct SkillQueryUsageDTO: Codable, Equatable, Sendable {
    public let totalInvocations: Int
    public let directInvocations: Int
    public let combinedInvocations: Int
    public let distinctSessions: Int
    public let callsLast7Days: Int
    public let callsLast30Days: Int
    public let callsPerWeek30d: Double
    public let lastUsedAt: Date?
    public let tier: FrequencyTier
    public let bySource: [String: Int]

    public init(
        totalInvocations: Int,
        directInvocations: Int,
        combinedInvocations: Int,
        distinctSessions: Int,
        callsLast7Days: Int,
        callsLast30Days: Int,
        callsPerWeek30d: Double,
        lastUsedAt: Date?,
        tier: FrequencyTier,
        bySource: [String: Int]
    ) {
        self.totalInvocations = totalInvocations
        self.directInvocations = directInvocations
        self.combinedInvocations = combinedInvocations
        self.distinctSessions = distinctSessions
        self.callsLast7Days = callsLast7Days
        self.callsLast30Days = callsLast30Days
        self.callsPerWeek30d = callsPerWeek30d
        self.lastUsedAt = lastUsedAt
        self.tier = tier
        self.bySource = bySource
    }
}

public struct SkillQueryItem: Codable, Equatable, Sendable {
    public let name: String
    public let folderName: String
    public let slashCommand: String
    public let description: String
    public let scope: ScopeCategory
    public let scopeDetail: String
    public let projectName: String?
    public let projectRoot: String?
    public let agent: SkillAgent
    public let lifecycle: SkillLifecycle
    public let mutability: String
    public let symlinkTarget: String?
    public let path: String
    public let canonicalDirectory: String
    public let definitionFile: String
    public let disableModelInvocation: Bool
    public let fileCount: Int
    public let totalBytes: Int64
    public let modifiedAt: Date?
    public let pluginName: String?
    public let usage: SkillQueryUsageDTO?

    public init(
        name: String,
        folderName: String,
        slashCommand: String,
        description: String,
        scope: ScopeCategory,
        scopeDetail: String,
        projectName: String?,
        projectRoot: String?,
        agent: SkillAgent,
        lifecycle: SkillLifecycle,
        mutability: String,
        symlinkTarget: String?,
        path: String,
        canonicalDirectory: String,
        definitionFile: String,
        disableModelInvocation: Bool,
        fileCount: Int,
        totalBytes: Int64,
        modifiedAt: Date?,
        pluginName: String?,
        usage: SkillQueryUsageDTO?
    ) {
        self.name = name
        self.folderName = folderName
        self.slashCommand = slashCommand
        self.description = description
        self.scope = scope
        self.scopeDetail = scopeDetail
        self.projectName = projectName
        self.projectRoot = projectRoot
        self.agent = agent
        self.lifecycle = lifecycle
        self.mutability = mutability
        self.symlinkTarget = symlinkTarget
        self.path = path
        self.canonicalDirectory = canonicalDirectory
        self.definitionFile = definitionFile
        self.disableModelInvocation = disableModelInvocation
        self.fileCount = fileCount
        self.totalBytes = totalBytes
        self.modifiedAt = modifiedAt
        self.pluginName = pluginName
        self.usage = usage
    }
}

public struct DuplicateSkillGroup: Codable, Equatable, Sendable {
    public let skillKey: String
    public let displayName: String
    public let installationCount: Int
    public let distinctCanonicalTargets: Int
    public let hasRedundantCopies: Bool
    public let installations: [SkillQueryItem]

    public init(
        skillKey: String,
        displayName: String,
        installationCount: Int,
        distinctCanonicalTargets: Int,
        hasRedundantCopies: Bool,
        installations: [SkillQueryItem]
    ) {
        self.skillKey = skillKey
        self.displayName = displayName
        self.installationCount = installationCount
        self.distinctCanonicalTargets = distinctCanonicalTargets
        self.hasRedundantCopies = hasRedundantCopies
        self.installations = installations
    }
}

public struct SkillQueryFiltersDTO: Codable, Equatable, Sendable {
    public let scopes: [ScopeCategory]
    public let unusedOnly: Bool
    public let duplicatesOnly: Bool
    public let usageIncluded: Bool
    public let excludeBuiltIn: Bool

    public init(
        scopes: [ScopeCategory],
        unusedOnly: Bool,
        duplicatesOnly: Bool,
        usageIncluded: Bool,
        excludeBuiltIn: Bool
    ) {
        self.scopes = scopes
        self.unusedOnly = unusedOnly
        self.duplicatesOnly = duplicatesOnly
        self.usageIncluded = usageIncluded
        self.excludeBuiltIn = excludeBuiltIn
    }
}

public struct SkillQuerySummary: Codable, Equatable, Sendable {
    public let totalScanned: Int
    public let matchedCount: Int
    public let byScope: [String: Int]
    public let duplicateGroupCount: Int
    public let redundantCopyGroupCount: Int
    public let projectsMonitored: Int
    public let usageIncluded: Bool
    public let usageFilesScanned: Int?
    public let usageCacheHits: Int?
    public let usageScanDurationMs: Int?
    public let inventoryScanDurationMs: Int

    public init(
        totalScanned: Int,
        matchedCount: Int,
        byScope: [String: Int],
        duplicateGroupCount: Int,
        redundantCopyGroupCount: Int,
        projectsMonitored: Int,
        usageIncluded: Bool,
        usageFilesScanned: Int?,
        usageCacheHits: Int?,
        usageScanDurationMs: Int?,
        inventoryScanDurationMs: Int
    ) {
        self.totalScanned = totalScanned
        self.matchedCount = matchedCount
        self.byScope = byScope
        self.duplicateGroupCount = duplicateGroupCount
        self.redundantCopyGroupCount = redundantCopyGroupCount
        self.projectsMonitored = projectsMonitored
        self.usageIncluded = usageIncluded
        self.usageFilesScanned = usageFilesScanned
        self.usageCacheHits = usageCacheHits
        self.usageScanDurationMs = usageScanDurationMs
        self.inventoryScanDurationMs = inventoryScanDurationMs
    }
}

public struct SkillQueryResult: Codable, Equatable, Sendable {
    public let schemaVersion: Int
    public let readOnly: Bool
    public let generatedAt: Date
    public let filters: SkillQueryFiltersDTO
    public let summary: SkillQuerySummary
    public let skills: [SkillQueryItem]
    public let duplicates: [DuplicateSkillGroup]

    public init(
        schemaVersion: Int = 1,
        readOnly: Bool = true,
        generatedAt: Date,
        filters: SkillQueryFiltersDTO,
        summary: SkillQuerySummary,
        skills: [SkillQueryItem],
        duplicates: [DuplicateSkillGroup]
    ) {
        self.schemaVersion = schemaVersion
        self.readOnly = readOnly
        self.generatedAt = generatedAt
        self.filters = filters
        self.summary = summary
        self.skills = skills
        self.duplicates = duplicates
    }
}

public enum SkillQueryEngine {
    public static func execute(
        inventory: SkillInventorySnapshot,
        usage: UsageIndexSnapshot?,
        options: SkillQueryOptions,
        generatedAt: Date = Date()
    ) -> SkillQueryResult {
        let activeScopes: [ScopeCategory] = options.scopes.isEmpty
            ? ScopeCategory.allCases
            : ScopeCategory.allCases.filter { options.scopes.contains($0) }

        let scopedSkills = inventory.skills.filter { skill in
            if options.excludeBuiltIn, isBuiltIn(skill) {
                return false
            }
            if !options.scopes.isEmpty, !options.scopes.contains(skill.scope.category) {
                return false
            }
            return true
        }

        let groupedByKey = Dictionary(grouping: scopedSkills, by: \.normalizedKey)
        let duplicateKeys = Set(groupedByKey.filter { $0.value.count > 1 }.keys)

        func invocations(for skill: SkillRecord) -> Int {
            usage?.stats(for: skill).totalInvocations ?? 0
        }

        func callsLast30Days(for skill: SkillRecord) -> Int {
            usage?.stats(for: skill).callsLast30Days ?? 0
        }

        var matchedSkills = scopedSkills.filter { skill in
            if options.duplicatesOnly, !duplicateKeys.contains(skill.normalizedKey) {
                return false
            }
            if options.unusedOnly, invocations(for: skill) != 0 {
                return false
            }
            return true
        }

        matchedSkills.sort { lhs, rhs in
            if options.duplicatesOnly {
                if lhs.normalizedKey != rhs.normalizedKey {
                    return lhs.normalizedKey < rhs.normalizedKey
                }
                let lhsCalls = invocations(for: lhs)
                let rhsCalls = invocations(for: rhs)
                if lhsCalls != rhsCalls {
                    return lhsCalls > rhsCalls
                }
                return lhs.skillDirectory.rawPath < rhs.skillDirectory.rawPath
            }

            if usage != nil {
                let lhsCalls = invocations(for: lhs)
                let rhsCalls = invocations(for: rhs)
                if lhsCalls != rhsCalls {
                    return lhsCalls > rhsCalls
                }
                let lhs30 = callsLast30Days(for: lhs)
                let rhs30 = callsLast30Days(for: rhs)
                if lhs30 != rhs30 {
                    return lhs30 > rhs30
                }
            }

            return compareByNameThenPath(lhs, rhs)
        }

        let matchedPaths = Set(matchedSkills.map(\.skillDirectory.rawPath))
        var duplicateGroups: [DuplicateSkillGroup] = []

        for (skillKey, members) in groupedByKey where members.count > 1 {
            guard members.contains(where: { matchedPaths.contains($0.skillDirectory.rawPath) }) else {
                continue
            }
            let sortedMembers = members.sorted { lhs, rhs in
                let lhsCalls = invocations(for: lhs)
                let rhsCalls = invocations(for: rhs)
                if lhsCalls != rhsCalls {
                    return lhsCalls > rhsCalls
                }
                return lhs.skillDirectory.rawPath < rhs.skillDirectory.rawPath
            }
            let items = sortedMembers.map { makeItem(for: $0, usage: usage) }
            let distinctTargets = Set(sortedMembers.map(\.resolvedCanonicalDirectory)).count
            duplicateGroups.append(DuplicateSkillGroup(
                skillKey: skillKey,
                displayName: sortedMembers.first?.name ?? skillKey,
                installationCount: items.count,
                distinctCanonicalTargets: distinctTargets,
                hasRedundantCopies: distinctTargets > 1,
                installations: items
            ))
        }

        duplicateGroups.sort { lhs, rhs in
            if lhs.hasRedundantCopies != rhs.hasRedundantCopies {
                return lhs.hasRedundantCopies && !rhs.hasRedundantCopies
            }
            return lhs.skillKey < rhs.skillKey
        }

        var byScope: [String: Int] = [:]
        for category in ScopeCategory.allCases {
            byScope[category.rawValue] = 0
        }
        for skill in matchedSkills {
            byScope[skill.scope.category.rawValue, default: 0] += 1
        }

        let filters = SkillQueryFiltersDTO(
            scopes: activeScopes,
            unusedOnly: options.unusedOnly,
            duplicatesOnly: options.duplicatesOnly,
            usageIncluded: usage != nil,
            excludeBuiltIn: options.excludeBuiltIn
        )

        let summary = SkillQuerySummary(
            totalScanned: inventory.skills.count,
            matchedCount: matchedSkills.count,
            byScope: byScope,
            duplicateGroupCount: duplicateGroups.count,
            redundantCopyGroupCount: duplicateGroups.filter(\.hasRedundantCopies).count,
            projectsMonitored: inventory.projects.count,
            usageIncluded: usage != nil,
            usageFilesScanned: usage?.totalFilesScanned,
            usageCacheHits: usage?.cacheHits,
            usageScanDurationMs: usage?.scanDurationMs,
            inventoryScanDurationMs: inventory.scanDurationMs
        )

        return SkillQueryResult(
            schemaVersion: 1,
            readOnly: true,
            generatedAt: generatedAt,
            filters: filters,
            summary: summary,
            skills: matchedSkills.map { makeItem(for: $0, usage: usage) },
            duplicates: duplicateGroups
        )
    }

    public static func encodeJSON(_ result: SkillQueryResult) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(result)
    }

    public static func renderHumanText(_ result: SkillQueryResult) -> String {
        var lines: [String] = []
        let summary = result.summary
        lines.append("SkillScope (read-only)")
        lines.append("  Scanned: \(summary.totalScanned) skills in \(summary.inventoryScanDurationMs)ms | Matched: \(summary.matchedCount) | Projects: \(summary.projectsMonitored)")

        let scopeCounts = ScopeCategory.allCases.map { category in
            "\(category.rawValue)=\(summary.byScope[category.rawValue] ?? 0)"
        }.joined(separator: ", ")
        lines.append("  Scopes: \(scopeCounts)")

        var activeFlags: [String] = []
        if result.filters.scopes.count < ScopeCategory.allCases.count {
            activeFlags.append("scope=\(result.filters.scopes.map(\.rawValue).joined(separator: ","))")
        }
        if result.filters.unusedOnly { activeFlags.append("unused") }
        if result.filters.duplicatesOnly { activeFlags.append("duplicates") }
        if result.filters.excludeBuiltIn { activeFlags.append("no-builtin") }
        if !activeFlags.isEmpty {
            lines.append("  Filters: \(activeFlags.joined(separator: ", "))")
        }

        if summary.usageIncluded {
            let files = summary.usageFilesScanned ?? 0
            let cached = summary.usageCacheHits ?? 0
            let duration = summary.usageScanDurationMs ?? 0
            lines.append("  Usage: \(files) files (\(cached) cached) in \(duration)ms")
        }

        if summary.duplicateGroupCount > 0 {
            lines.append("  Duplicates: \(summary.duplicateGroupCount) groups (\(summary.redundantCopyGroupCount) with redundant copies)")
        }

        if result.filters.duplicatesOnly {
            if result.duplicates.isEmpty {
                lines.append("")
                lines.append("No duplicate skills found.")
            } else {
                lines.append("")
                lines.append("Duplicate groups (\(result.duplicates.count)):")
                for group in result.duplicates {
                    let kind = group.hasRedundantCopies ? "redundant copies" : "symlinked"
                    lines.append("  - \(group.displayName) (\(group.installationCount) installations, \(group.distinctCanonicalTargets) targets, \(kind))")
                    for item in group.installations {
                        lines.append("      \(formatItemLine(item))")
                    }
                }
            }
            return lines.joined(separator: "\n")
        }

        lines.append("")
        if result.skills.isEmpty {
            lines.append("No matching skills.")
        } else {
            lines.append("Skills (\(result.skills.count)):")
            for item in result.skills {
                lines.append("  - \(formatItemLine(item))")
            }
        }

        return lines.joined(separator: "\n")
    }

    private static func isBuiltIn(_ skill: SkillRecord) -> Bool {
        if case .allUsers(.builtInSystem) = skill.scope {
            return true
        }
        return false
    }

    private static func compareByNameThenPath(_ lhs: SkillRecord, _ rhs: SkillRecord) -> Bool {
        let lhsLower = lhs.name.lowercased()
        let rhsLower = rhs.name.lowercased()
        if lhsLower != rhsLower {
            return lhsLower < rhsLower
        }
        if lhs.name != rhs.name {
            return lhs.name < rhs.name
        }
        return lhs.skillDirectory.rawPath < rhs.skillDirectory.rawPath
    }

    private static func makeItem(for skill: SkillRecord, usage: UsageIndexSnapshot?) -> SkillQueryItem {
        let mutabilityLabel: String
        let symlinkTarget: String?
        switch skill.mutability {
        case .mutable:
            mutabilityLabel = "mutable"
            symlinkTarget = nil
        case .symlink(let targetPath):
            mutabilityLabel = "symlink"
            symlinkTarget = targetPath
        case .readOnlySystem:
            mutabilityLabel = "readOnlySystem"
            symlinkTarget = nil
        }

        let usageDTO: SkillQueryUsageDTO?
        if let usage {
            let primary = usage.stats(for: skill)
            let direct = usage.directStats(for: skill)
            let combined = usage.combinedStats(for: skill)
            let bySource = Dictionary(uniqueKeysWithValues: primary.bySource.map { ($0.key.rawValue, $0.value) })
            usageDTO = SkillQueryUsageDTO(
                totalInvocations: primary.totalInvocations,
                directInvocations: direct.totalInvocations,
                combinedInvocations: combined.totalInvocations,
                distinctSessions: primary.distinctSessions,
                callsLast7Days: primary.callsLast7Days,
                callsLast30Days: primary.callsLast30Days,
                callsPerWeek30d: primary.callsPerWeek30d,
                lastUsedAt: primary.lastUsedAt,
                tier: primary.tier,
                bySource: bySource
            )
        } else {
            usageDTO = nil
        }

        return SkillQueryItem(
            name: skill.name,
            folderName: skill.folderName,
            slashCommand: skill.slashCommand,
            description: skill.description,
            scope: skill.scope.category,
            scopeDetail: skill.scope.detailLabel,
            projectName: skill.scope.project?.name,
            projectRoot: skill.scope.project?.rootPath,
            agent: skill.agent,
            lifecycle: skill.lifecycle,
            mutability: mutabilityLabel,
            symlinkTarget: symlinkTarget,
            path: skill.skillDirectory.rawPath,
            canonicalDirectory: skill.resolvedCanonicalDirectory,
            definitionFile: skill.definitionFile.rawPath,
            disableModelInvocation: skill.frontmatter.disableModelInvocation,
            fileCount: skill.fileCount,
            totalBytes: skill.totalBytes,
            modifiedAt: skill.modifiedAt,
            pluginName: skill.pluginName,
            usage: usageDTO
        )
    }

    private static func formatItemLine(_ item: SkillQueryItem) -> String {
        var tags = [item.scope.rawValue, item.agent.rawValue]
        if item.lifecycle == .disabled {
            tags.append("disabled")
        }
        if item.mutability != "mutable" {
            tags.append(item.mutability)
        }
        var parts = ["\(item.name) [\(tags.joined(separator: " / "))]"]
        if let usage = item.usage {
            parts.append("calls=\(usage.totalInvocations) (30d=\(usage.callsLast30Days), \(usage.tier.rawValue))")
        }
        parts.append(item.path)
        if let target = item.symlinkTarget {
            parts.append("-> \(target)")
        }
        return parts.joined(separator: " | ")
    }
}
