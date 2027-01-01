import Foundation

public struct SkillPath: Hashable, Codable, Sendable {
    public let rawPath: String

    public init(_ path: String) {
        self.rawPath = URL(fileURLWithPath: path).standardizedFileURL.path
    }

    public var url: URL {
        URL(fileURLWithPath: rawPath)
    }

    public var directoryPath: String {
        url.deletingLastPathComponent().path
    }

    public var displayPath: String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if rawPath == home {
            return "~"
        }
        if rawPath.hasPrefix(home + "/") {
            return "~" + rawPath.dropFirst(home.count)
        }
        return rawPath
    }
}

public enum ScopeCategory: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case projectUser
    case projectGroup
    case allUsers

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .projectUser:
            return "项目用户"
        case .projectGroup:
            return "项目组"
        case .allUsers:
            return "全体用户"
        }
    }

    public var subtitle: String {
        switch self {
        case .projectUser:
            return "项目内个人专属（本地隔离 / git 排除）"
        case .projectGroup:
            return "项目仓库共享（团队可见 / 可提交）"
        case .allUsers:
            return "全局或系统级（跨全部项目生效）"
        }
    }

    public var symbolName: String {
        switch self {
        case .projectUser:
            return "person.crop.rectangle"
        case .projectGroup:
            return "person.3"
        case .allUsers:
            return "globe.asia.australia"
        }
    }
}

public struct ProjectReference: Hashable, Codable, Sendable, Identifiable {
    public var id: String { rootPath }
    public let name: String
    public let rootPath: String
    public let isGitRepository: Bool

    public init(name: String, rootPath: String, isGitRepository: Bool) {
        self.name = name
        self.rootPath = URL(fileURLWithPath: rootPath).standardizedFileURL.path
        self.isGitRepository = isGitRepository
    }

    public var displayPath: String {
        SkillPath(rootPath).displayPath
    }
}

public enum GlobalOrigin: String, Codable, Hashable, Sendable {
    case currentUserGlobal
    case systemWideAllUsers
    case pluginBundle
    case builtInSystem

    public var label: String {
        switch self {
        case .currentUserGlobal:
            return "当前用户全局"
        case .systemWideAllUsers:
            return "本机全体用户"
        case .pluginBundle:
            return "插件内置"
        case .builtInSystem:
            return "工具内置"
        }
    }
}

public enum SkillScope: Hashable, Codable, Sendable {
    case projectUser(ProjectReference)
    case projectGroup(ProjectReference)
    case allUsers(GlobalOrigin)

    public var category: ScopeCategory {
        switch self {
        case .projectUser:
            return .projectUser
        case .projectGroup:
            return .projectGroup
        case .allUsers:
            return .allUsers
        }
    }

    public var project: ProjectReference? {
        switch self {
        case .projectUser(let ref), .projectGroup(let ref):
            return ref
        case .allUsers:
            return nil
        }
    }

    public var detailLabel: String {
        switch self {
        case .projectUser(let ref):
            return "\(ref.name) · 个人"
        case .projectGroup(let ref):
            return "\(ref.name) · 团队"
        case .allUsers(let origin):
            return origin.label
        }
    }
}

public enum SkillAgent: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case agents
    case claude
    case cursor
    case codex
    case antigravity
    case opencode
    case kiro
    case windsurf
    case custom

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .agents:
            return "Agents (.agents)"
        case .claude:
            return "Claude Code"
        case .cursor:
            return "Cursor"
        case .codex:
            return "Codex"
        case .antigravity:
            return "Antigravity"
        case .opencode:
            return "OpenCode"
        case .kiro:
            return "Kiro"
        case .windsurf:
            return "Windsurf"
        case .custom:
            return "项目 / 自定义"
        }
    }

    public var shortName: String {
        switch self {
        case .agents: return "Agents"
        case .claude: return "Claude"
        case .cursor: return "Cursor"
        case .codex: return "Codex"
        case .antigravity: return "Antigravity"
        case .opencode: return "OpenCode"
        case .kiro: return "Kiro"
        case .windsurf: return "Windsurf"
        case .custom: return "自定义"
        }
    }

    public var hiddenDirectoryName: String {
        switch self {
        case .agents: return ".agents"
        case .claude: return ".claude"
        case .cursor: return ".cursor"
        case .codex: return ".codex"
        case .antigravity: return ".gemini"
        case .opencode: return ".opencode"
        case .kiro: return ".kiro"
        case .windsurf: return ".windsurf"
        case .custom: return ".agents"
        }
    }

    public var symbolName: String {
        switch self {
        case .agents: return "square.stack.3d.up"
        case .claude: return "sparkles"
        case .cursor: return "cursorarrow.rays"
        case .codex: return "terminal"
        case .antigravity: return "wand.and.stars"
        case .opencode: return "chevron.left.forwardslash.chevron.right"
        case .kiro: return "cpu"
        case .windsurf: return "wind"
        case .custom: return "folder.badge.gearshape"
        }
    }
}

public enum SkillLifecycle: String, Codable, Hashable, Sendable {
    case enabled
    case disabled

    public var label: String {
        switch self {
        case .enabled: return "已启用"
        case .disabled: return "已停用"
        }
    }
}

public enum MutabilityPolicy: Hashable, Codable, Sendable {
    case mutable
    case symlink(targetPath: String)
    case readOnlySystem(reason: String)

    public var canDelete: Bool {
        switch self {
        case .mutable, .symlink:
            return true
        case .readOnlySystem:
            return false
        }
    }

    public var canToggleLifecycle: Bool {
        switch self {
        case .mutable:
            return true
        case .symlink, .readOnlySystem:
            return false
        }
    }

    public var canMoveScope: Bool {
        switch self {
        case .mutable:
            return true
        case .symlink, .readOnlySystem:
            return false
        }
    }

    public var isSymlink: Bool {
        if case .symlink = self { return true }
        return false
    }

    public var isReadOnly: Bool {
        if case .readOnlySystem = self { return true }
        return false
    }
}

public struct SkillFrontmatter: Hashable, Codable, Sendable {
    public let name: String?
    public let description: String?
    public let disableModelInvocation: Bool
    public let rawFields: [String: String]

    public init(
        name: String? = nil,
        description: String? = nil,
        disableModelInvocation: Bool = false,
        rawFields: [String: String] = [:]
    ) {
        self.name = name
        self.description = description
        self.disableModelInvocation = disableModelInvocation
        self.rawFields = rawFields
    }
}

public struct SkillSourceLockInfo: Hashable, Codable, Sendable {
    public let source: String
    public let sourceUrl: String?
    public let installedAt: Date?
    public let updatedAt: Date?

    public init(source: String, sourceUrl: String?, installedAt: Date?, updatedAt: Date?) {
        self.source = source
        self.sourceUrl = sourceUrl
        self.installedAt = installedAt
        self.updatedAt = updatedAt
    }
}

public struct SkillRecord: Identifiable, Hashable, Codable, Sendable {
    public var id: String { skillDirectory.rawPath }
    public let name: String
    public let folderName: String
    public let description: String
    public let scope: SkillScope
    public let agent: SkillAgent
    public let lifecycle: SkillLifecycle
    public let mutability: MutabilityPolicy
    public let skillDirectory: SkillPath
    public let definitionFile: SkillPath
    public let resolvedCanonicalDirectory: String
    public let frontmatter: SkillFrontmatter
    public let fileCount: Int
    public let totalBytes: Int64
    public let modifiedAt: Date?
    public let lockInfo: SkillSourceLockInfo?
    public let pluginName: String?

    public init(
        name: String,
        folderName: String,
        description: String,
        scope: SkillScope,
        agent: SkillAgent,
        lifecycle: SkillLifecycle,
        mutability: MutabilityPolicy,
        skillDirectory: SkillPath,
        definitionFile: SkillPath,
        resolvedCanonicalDirectory: String,
        frontmatter: SkillFrontmatter,
        fileCount: Int,
        totalBytes: Int64,
        modifiedAt: Date?,
        lockInfo: SkillSourceLockInfo? = nil,
        pluginName: String? = nil
    ) {
        self.name = name
        self.folderName = folderName
        self.description = description
        self.scope = scope
        self.agent = agent
        self.lifecycle = lifecycle
        self.mutability = mutability
        self.skillDirectory = skillDirectory
        self.definitionFile = definitionFile
        self.resolvedCanonicalDirectory = resolvedCanonicalDirectory
        self.frontmatter = frontmatter
        self.fileCount = fileCount
        self.totalBytes = totalBytes
        self.modifiedAt = modifiedAt
        self.lockInfo = lockInfo
        self.pluginName = pluginName
    }

    public var normalizedKey: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    public var slashCommand: String {
        "/\(name)"
    }
}

public struct SkillInventorySnapshot: Sendable {
    public let skills: [SkillRecord]
    public let projects: [ProjectReference]
    public let scannedAt: Date
    public let scanDurationMs: Int
    public let warnings: [String]

    public init(
        skills: [SkillRecord],
        projects: [ProjectReference],
        scannedAt: Date = Date(),
        scanDurationMs: Int = 0,
        warnings: [String] = []
    ) {
        self.skills = skills
        self.projects = projects
        self.scannedAt = scannedAt
        self.scanDurationMs = scanDurationMs
        self.warnings = warnings
    }
}
