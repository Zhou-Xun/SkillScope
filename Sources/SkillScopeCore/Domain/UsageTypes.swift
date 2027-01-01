import Foundation

public enum UsageSourceKind: String, CaseIterable, Codable, Hashable, Sendable {
    case cursor
    case codex
    case antigravity
    case claude

    public var displayName: String {
        switch self {
        case .cursor: return "Cursor"
        case .codex: return "Codex"
        case .antigravity: return "Antigravity"
        case .claude: return "Claude Code"
        }
    }
}

public enum UsageMatchKind: String, Codable, Hashable, Sendable {
    case definitionRead
    case slashCommand
    case toolInvocation
}

public struct UsageEvent: Hashable, Codable, Sendable, Identifiable {
    public let id: String
    public let skillName: String
    public let skillPath: String?
    public let source: UsageSourceKind
    public let matchKind: UsageMatchKind
    public let sessionId: String
    public let projectHint: String?
    public let timestamp: Date

    public init(
        skillName: String,
        skillPath: String?,
        source: UsageSourceKind,
        matchKind: UsageMatchKind,
        sessionId: String,
        projectHint: String?,
        timestamp: Date
    ) {
        self.skillName = skillName
        self.skillPath = skillPath
        self.source = source
        self.matchKind = matchKind
        self.sessionId = sessionId
        self.projectHint = projectHint
        self.timestamp = timestamp
        let sec = Int(timestamp.timeIntervalSince1970)
        self.id = "\(source.rawValue):\(sessionId):\(skillName.lowercased()):\(matchKind.rawValue):\(sec)"
    }
}

public struct DailyUsagePoint: Hashable, Codable, Sendable, Identifiable {
    public var id: String { dayKey }
    public let dayKey: String
    public let date: Date
    public let count: Int

    public init(dayKey: String, date: Date, count: Int) {
        self.dayKey = dayKey
        self.date = date
        self.count = count
    }
}

public enum FrequencyTier: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case frequent
    case regular
    case occasional
    case unused

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .frequent: return "高频"
        case .regular: return "常用"
        case .occasional: return "低频"
        case .unused: return "未使用"
        }
    }

    public static func classify(callsLast30Days: Int, totalCalls: Int) -> FrequencyTier {
        if totalCalls == 0 {
            return .unused
        }
        if callsLast30Days >= 10 {
            return .frequent
        }
        if callsLast30Days >= 3 {
            return .regular
        }
        return .occasional
    }
}

public struct SkillUsageStats: Hashable, Codable, Sendable {
    public let totalInvocations: Int
    public let distinctSessions: Int
    public let callsLast7Days: Int
    public let callsLast30Days: Int
    public let callsPerWeek30d: Double
    public let lastUsedAt: Date?
    public let bySource: [UsageSourceKind: Int]
    public let daily30d: [DailyUsagePoint]
    public let recentEvents: [UsageEvent]
    public let tier: FrequencyTier

    public static let empty = SkillUsageStats(
        totalInvocations: 0,
        distinctSessions: 0,
        callsLast7Days: 0,
        callsLast30Days: 0,
        callsPerWeek30d: 0,
        lastUsedAt: nil,
        bySource: [:],
        daily30d: [],
        recentEvents: [],
        tier: .unused
    )

    public init(
        totalInvocations: Int,
        distinctSessions: Int,
        callsLast7Days: Int,
        callsLast30Days: Int,
        callsPerWeek30d: Double,
        lastUsedAt: Date?,
        bySource: [UsageSourceKind: Int],
        daily30d: [DailyUsagePoint],
        recentEvents: [UsageEvent],
        tier: FrequencyTier
    ) {
        self.totalInvocations = totalInvocations
        self.distinctSessions = distinctSessions
        self.callsLast7Days = callsLast7Days
        self.callsLast30Days = callsLast30Days
        self.callsPerWeek30d = callsPerWeek30d
        self.lastUsedAt = lastUsedAt
        self.bySource = bySource
        self.daily30d = daily30d
        self.recentEvents = recentEvents
        self.tier = tier
    }
}

public struct UsageScanProgress: Sendable {
    public let scannedFiles: Int
    public let totalFiles: Int
    public let cachedFiles: Int

    public init(scannedFiles: Int, totalFiles: Int, cachedFiles: Int) {
        self.scannedFiles = scannedFiles
        self.totalFiles = totalFiles
        self.cachedFiles = cachedFiles
    }
}

public struct UsageIndexSnapshot: Sendable {
    public let statsBySkillKey: [String: SkillUsageStats]
    public let statsByCanonicalPath: [String: SkillUsageStats]
    public let totalFilesScanned: Int
    public let cacheHits: Int
    public let filesParsed: Int
    public let totalEvents: Int
    public let scanDurationMs: Int
    public let indexedAt: Date

    public static let empty = UsageIndexSnapshot(
        statsBySkillKey: [:],
        statsByCanonicalPath: [:],
        totalFilesScanned: 0,
        cacheHits: 0,
        filesParsed: 0,
        totalEvents: 0,
        scanDurationMs: 0,
        indexedAt: Date()
    )

    public init(
        statsBySkillKey: [String: SkillUsageStats],
        statsByCanonicalPath: [String: SkillUsageStats],
        totalFilesScanned: Int,
        cacheHits: Int,
        filesParsed: Int,
        totalEvents: Int,
        scanDurationMs: Int,
        indexedAt: Date
    ) {
        self.statsBySkillKey = statsBySkillKey
        self.statsByCanonicalPath = statsByCanonicalPath
        self.totalFilesScanned = totalFilesScanned
        self.cacheHits = cacheHits
        self.filesParsed = filesParsed
        self.totalEvents = totalEvents
        self.scanDurationMs = scanDurationMs
        self.indexedAt = indexedAt
    }

    public func directStats(for skill: SkillRecord) -> SkillUsageStats {
        statsByCanonicalPath[skill.resolvedCanonicalDirectory] ?? .empty
    }

    public func combinedStats(for skill: SkillRecord) -> SkillUsageStats {
        statsBySkillKey[skill.normalizedKey] ?? .empty
    }

    /// Primary display stats: exact canonical path hits if recorded, otherwise falls back to skill-name hits
    /// only when no path-specific hit exists anywhere for that name (e.g. slash commands without paths).
    public func stats(for skill: SkillRecord) -> SkillUsageStats {
        let direct = directStats(for: skill)
        if direct.totalInvocations > 0 {
            return direct
        }
        let combined = combinedStats(for: skill)
        // Include pathless slash/tool invocations (where skillPath == nil) even if another copy has path hits
        let hasPathSpecificEventsElsewhere = combined.recentEvents.contains { $0.skillPath != nil }
        if !hasPathSpecificEventsElsewhere {
            return combined
        }
        return .empty
    }
}
