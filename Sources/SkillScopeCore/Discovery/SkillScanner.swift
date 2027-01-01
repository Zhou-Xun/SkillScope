import Foundation

public struct ScanConfiguration: Sendable {
    public let homeDirectory: URL
    public let systemRoots: [(path: URL, agent: SkillAgent)]
    public let projects: [ProjectReference]
    public let includeBuiltInSystem: Bool
    public let includePluginSkills: Bool

    public init(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        systemRoots: [(path: URL, agent: SkillAgent)]? = nil,
        projects: [ProjectReference] = [],
        includeBuiltInSystem: Bool = true,
        includePluginSkills: Bool = true
    ) {
        self.homeDirectory = homeDirectory
        self.systemRoots = systemRoots ?? [
            (URL(fileURLWithPath: "/Library/Application Support/ClaudeCode/skills"), .claude),
            (URL(fileURLWithPath: "/etc/claude-code/skills"), .claude),
            (URL(fileURLWithPath: "/etc/codex/skills"), .codex),
            (URL(fileURLWithPath: "/usr/local/share/agent-skills"), .agents)
        ]
        self.projects = projects
        self.includeBuiltInSystem = includeBuiltInSystem
        self.includePluginSkills = includePluginSkills
    }
}

public final class SkillScanner: Sendable {
    private static let skippedDirectoryNames: Set<String> = [
        ".git", "node_modules", ".build", ".swiftpm", "dist", "build",
        "__pycache__", ".venv", "venv", ".next", "target", "Pods",
        "skill-backups", ".tmp", "DerivedData"
    ]

    public init() {}

    public func scan(configuration: ScanConfiguration) -> SkillInventorySnapshot {
        let startTime = Date()
        let fm = FileManager.default
        let lockMap = loadAgentsSkillLock(homeDirectory: configuration.homeDirectory)
        var discovered: [SkillRecord] = []
        var seenDirectories = Set<String>()
        var warnings: [String] = []

        func appendUnique(_ record: SkillRecord) {
            if !seenDirectories.contains(record.skillDirectory.rawPath) {
                seenDirectories.insert(record.skillDirectory.rawPath)
                discovered.append(record)
            }
        }

        // 1. All-users global directories (user home)
        let userGlobalRoots: [(relative: String, agent: SkillAgent)] = [
            (".agents/skills", .agents),
            (".claude/skills", .claude),
            (".cursor/skills", .cursor),
            (".codex/skills", .codex),
            (".gemini/antigravity/skills", .antigravity),
            (".gemini/skills", .antigravity),
            (".config/opencode/skills", .opencode),
            (".kiro/skills", .kiro),
            (".codeium/windsurf/skills", .windsurf)
        ]

        for entry in userGlobalRoots {
            let rootURL = configuration.homeDirectory.appendingPathComponent(entry.relative)
            guard fm.fileExists(atPath: rootURL.path) else { continue }
            let records = scanDirectSkillContainer(
                rootURL: rootURL,
                scope: .allUsers(.currentUserGlobal),
                agent: entry.agent,
                isReadOnlySystem: false,
                readOnlyReason: nil,
                pluginName: nil,
                lockMap: lockMap,
                skipHiddenChildren: true
            )
            for r in records { appendUnique(r) }
        }

        // 2. Built-in / system-managed global skills
        if configuration.includeBuiltInSystem {
            let builtInRoots: [(relative: String, agent: SkillAgent, reason: String)] = [
                (".cursor/skills-cursor", .cursor, "Cursor 内置系统技能，受只读保护"),
                (".codex/skills/.system", .codex, "Codex 内置系统技能，受只读保护"),
                (".gemini/antigravity/builtin/skills", .antigravity, "Antigravity 内置系统技能，受只读保护")
            ]
            for entry in builtInRoots {
                let rootURL = configuration.homeDirectory.appendingPathComponent(entry.relative)
                guard fm.fileExists(atPath: rootURL.path) else { continue }
                let records = scanRecursiveSkills(
                    rootURL: rootURL,
                    maxDepth: 3,
                    scope: .allUsers(.builtInSystem),
                    agent: entry.agent,
                    isReadOnlySystem: true,
                    readOnlyReason: entry.reason,
                    pluginName: nil,
                    lockMap: lockMap
                )
                for r in records { appendUnique(r) }
            }
        }

        // 3. Plugin-bundled global skills
        if configuration.includePluginSkills {
            let pluginRoots: [(relative: String, agent: SkillAgent)] = [
                (".cursor/plugins/local", .cursor),
                (".cursor/plugins/cache", .cursor),
                (".codex/plugins/local", .codex),
                (".codex/plugins/cache", .codex),
                (".claude/plugins/local", .claude),
                (".claude/plugins/cache", .claude),
                (".gemini/config/plugins", .antigravity)
            ]
            for entry in pluginRoots {
                let rootURL = configuration.homeDirectory.appendingPathComponent(entry.relative)
                guard fm.fileExists(atPath: rootURL.path) else { continue }
                let records = scanPluginSkills(rootURL: rootURL, agent: entry.agent, lockMap: lockMap)
                for r in records { appendUnique(r) }
            }
        }

        // 4. Machine-wide system roots (all OS users)
        for sys in configuration.systemRoots {
            guard fm.fileExists(atPath: sys.path.path) else { continue }
            let writable = fm.isWritableFile(atPath: sys.path.path)
            let records = scanDirectSkillContainer(
                rootURL: sys.path,
                scope: .allUsers(.systemWideAllUsers),
                agent: sys.agent,
                isReadOnlySystem: !writable,
                readOnlyReason: writable ? nil : "系统级目录需要管理员权限，当前只读",
                pluginName: nil,
                lockMap: lockMap,
                skipHiddenChildren: true
            )
            for r in records { appendUnique(r) }
        }

        // 5. Project-scoped skills (项目用户 vs 项目组)
        for project in configuration.projects {
            let projectURL = URL(fileURLWithPath: project.rootPath)
            guard fm.fileExists(atPath: projectURL.path) else {
                warnings.append("项目目录不存在: \(project.displayPath)")
                continue
            }
            let ignoreChecker = GitIgnoreChecker(projectRoot: project.rootPath)

            // 5a. Explicit project-user local directories
            let localAgentDirs: [(relative: String, agent: SkillAgent)] = [
                (".agents/skills.local", .agents),
                (".claude/skills.local", .claude),
                (".cursor/skills.local", .cursor),
                (".codex/skills.local", .codex),
                (".gemini/skills.local", .antigravity)
            ]
            for entry in localAgentDirs {
                let dirURL = projectURL.appendingPathComponent(entry.relative)
                guard fm.fileExists(atPath: dirURL.path) else { continue }
                let records = scanDirectSkillContainer(
                    rootURL: dirURL,
                    scope: .projectUser(project),
                    agent: entry.agent,
                    isReadOnlySystem: false,
                    readOnlyReason: nil,
                    pluginName: nil,
                    lockMap: lockMap,
                    skipHiddenChildren: true
                )
                for r in records { appendUnique(r) }
            }

            // 5b. Standard project agent directories (classified via gitignore/.git/info/exclude into 项目用户 vs 项目组)
            let standardProjectDirs: [(relative: String, agent: SkillAgent)] = [
                (".agents/skills", .agents),
                (".claude/skills", .claude),
                (".cursor/skills", .cursor),
                (".codex/skills", .codex),
                (".gemini/skills", .antigravity),
                (".github/skills", .custom)
            ]
            for entry in standardProjectDirs {
                let dirURL = projectURL.appendingPathComponent(entry.relative)
                guard fm.fileExists(atPath: dirURL.path) else { continue }
                guard let children = try? fm.contentsOfDirectory(at: dirURL, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else {
                    continue
                }
                for child in children {
                    let relPath = "\(entry.relative)/\(child.lastPathComponent)"
                    let isLocalExcluded = ignoreChecker.isExcluded(relativePath: relPath)
                    let scope: SkillScope = isLocalExcluded ? .projectUser(project) : .projectGroup(project)
                    if let record = buildRecordIfSkillDirectory(
                        child,
                        scope: scope,
                        agent: entry.agent,
                        isReadOnlySystem: false,
                        readOnlyReason: nil,
                        pluginName: nil,
                        lockMap: lockMap
                    ) {
                        appendUnique(record)
                    }
                }
            }

            // 5c. Shared team skill collections inside project (e.g. <project>/skills/... or <project>/*/skills/...)
            let sharedCandidates = scanProjectSharedCollections(
                project: project,
                ignoreChecker: ignoreChecker,
                lockMap: lockMap
            )
            for r in sharedCandidates { appendUnique(r) }
        }

        // 5d. Per-project user-home folders (~/.claude/projects/<encoded>/skills, ~/.cursor/projects/<encoded>/skills)
        let perProjectHomes: [(relative: String, agent: SkillAgent)] = [
            (".claude/projects", .claude),
            (".cursor/projects", .cursor)
        ]
        for entry in perProjectHomes {
            let base = configuration.homeDirectory.appendingPathComponent(entry.relative)
            guard let projectFolders = try? fm.contentsOfDirectory(at: base, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else {
                continue
            }
            for folder in projectFolders {
                let skillsDir = folder.appendingPathComponent("skills")
                guard fm.fileExists(atPath: skillsDir.path) else { continue }
                let projectRef = ProjectReference(
                    name: decodeProjectFolderLabel(folder.lastPathComponent),
                    rootPath: folder.path,
                    isGitRepository: false
                )
                let records = scanDirectSkillContainer(
                    rootURL: skillsDir,
                    scope: .projectUser(projectRef),
                    agent: entry.agent,
                    isReadOnlySystem: false,
                    readOnlyReason: nil,
                    pluginName: nil,
                    lockMap: lockMap,
                    skipHiddenChildren: true
                )
                for r in records { appendUnique(r) }
            }
        }

        discovered.sort { lhs, rhs in
            if lhs.name.caseInsensitiveCompare(rhs.name) != .orderedSame {
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            }
            return lhs.skillDirectory.rawPath < rhs.skillDirectory.rawPath
        }

        let elapsedMs = Int(Date().timeIntervalSince(startTime) * 1000)
        return SkillInventorySnapshot(
            skills: discovered,
            projects: configuration.projects,
            scannedAt: Date(),
            scanDurationMs: elapsedMs,
            warnings: warnings
        )
    }

    private func scanDirectSkillContainer(
        rootURL: URL,
        scope: SkillScope,
        agent: SkillAgent,
        isReadOnlySystem: Bool,
        readOnlyReason: String?,
        pluginName: String?,
        lockMap: [String: SkillSourceLockInfo],
        skipHiddenChildren: Bool
    ) -> [SkillRecord] {
        let fm = FileManager.default
        let options: FileManager.DirectoryEnumerationOptions = skipHiddenChildren ? [.skipsHiddenFiles] : []
        guard let children = try? fm.contentsOfDirectory(at: rootURL, includingPropertiesForKeys: nil, options: options) else {
            return []
        }
        var results: [SkillRecord] = []
        for child in children {
            if let record = buildRecordIfSkillDirectory(
                child,
                scope: scope,
                agent: agent,
                isReadOnlySystem: isReadOnlySystem,
                readOnlyReason: readOnlyReason,
                pluginName: pluginName,
                lockMap: lockMap
            ) {
                results.append(record)
            }
        }
        return results
    }

    private func scanRecursiveSkills(
        rootURL: URL,
        maxDepth: Int,
        scope: SkillScope,
        agent: SkillAgent,
        isReadOnlySystem: Bool,
        readOnlyReason: String?,
        pluginName: String?,
        lockMap: [String: SkillSourceLockInfo]
    ) -> [SkillRecord] {
        var results: [SkillRecord] = []
        walkDirectories(url: rootURL, currentDepth: 0, maxDepth: maxDepth) { dirURL in
            if let record = buildRecordIfSkillDirectory(
                dirURL,
                scope: scope,
                agent: agent,
                isReadOnlySystem: isReadOnlySystem,
                readOnlyReason: readOnlyReason,
                pluginName: pluginName,
                lockMap: lockMap
            ) {
                results.append(record)
                return false // do not descend into a skill's own subfolders
            }
            return true
        }
        return results
    }

    private func scanPluginSkills(
        rootURL: URL,
        agent: SkillAgent,
        lockMap: [String: SkillSourceLockInfo]
    ) -> [SkillRecord] {
        var results: [SkillRecord] = []
        walkDirectories(url: rootURL, currentDepth: 0, maxDepth: 5) { dirURL in
            if let record = buildRecordIfSkillDirectory(
                dirURL,
                scope: .allUsers(.pluginBundle),
                agent: agent,
                isReadOnlySystem: false,
                readOnlyReason: nil,
                pluginName: extractPluginName(from: dirURL, relativeTo: rootURL),
                lockMap: lockMap
            ) {
                results.append(record)
                return false
            }
            return true
        }
        return results
    }

    private func scanProjectSharedCollections(
        project: ProjectReference,
        ignoreChecker: GitIgnoreChecker,
        lockMap: [String: SkillSourceLockInfo]
    ) -> [SkillRecord] {
        let projectURL = URL(fileURLWithPath: project.rootPath)
        var results: [SkillRecord] = []
        walkDirectories(url: projectURL, currentDepth: 0, maxDepth: 4) { dirURL in
            let name = dirURL.lastPathComponent
            if name.hasPrefix(".") {
                return false // hidden agent dirs already scanned in 5a/5b
            }
            if dirURL.path == projectURL.path {
                return true
            }
            let relPath = relativePath(of: dirURL, to: projectURL)
            if let record = buildRecordIfSkillDirectory(
                dirURL,
                scope: ignoreChecker.isExcluded(relativePath: relPath) ? .projectUser(project) : .projectGroup(project),
                agent: .custom,
                isReadOnlySystem: false,
                readOnlyReason: nil,
                pluginName: extractCollectionPackName(relativePath: relPath),
                lockMap: lockMap
            ) {
                results.append(record)
                return false
            }
            return true
        }
        return results
    }

    private func walkDirectories(
        url: URL,
        currentDepth: Int,
        maxDepth: Int,
        visit: (URL) -> Bool
    ) {
        let shouldDescend = visit(url)
        guard shouldDescend, currentDepth < maxDepth else { return }
        let fm = FileManager.default
        guard let children = try? fm.contentsOfDirectory(
            at: url,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ) else {
            return
        }
        for child in children {
            let childName = child.lastPathComponent
            if Self.skippedDirectoryNames.contains(childName) {
                continue
            }
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: child.path, isDirectory: &isDir), isDir.boolValue else {
                continue
            }
            walkDirectories(url: child, currentDepth: currentDepth + 1, maxDepth: maxDepth, visit: visit)
        }
    }

    private func buildRecordIfSkillDirectory(
        _ directoryURL: URL,
        scope: SkillScope,
        agent: SkillAgent,
        isReadOnlySystem: Bool,
        readOnlyReason: String?,
        pluginName: String?,
        lockMap: [String: SkillSourceLockInfo]
    ) -> SkillRecord? {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: directoryURL.path, isDirectory: &isDir), isDir.boolValue else {
            return nil
        }

        let enabledFile = directoryURL.appendingPathComponent("SKILL.md")
        let disabledFile = directoryURL.appendingPathComponent("SKILL.md.disabled")
        let definitionURL: URL
        let lifecycle: SkillLifecycle

        if fm.fileExists(atPath: enabledFile.path) {
            definitionURL = enabledFile
            lifecycle = .enabled
        } else if fm.fileExists(atPath: disabledFile.path) {
            definitionURL = disabledFile
            lifecycle = .disabled
        } else {
            return nil
        }

        let rawMarkdown = (try? String(contentsOf: definitionURL, encoding: .utf8)) ?? ""
        let parsed = FrontmatterParser.parse(markdown: rawMarkdown)
        let folderName = directoryURL.lastPathComponent
        let skillName = parsed.frontmatter.name ?? folderName
        let description = parsed.frontmatter.description ?? firstNonHeadingLine(in: parsed.body) ?? "未提供描述"

        let attrs = try? fm.attributesOfItem(atPath: directoryURL.path)
        let isSymlink = (attrs?[.type] as? FileAttributeType) == .typeSymbolicLink
        let canonicalDir = directoryURL.resolvingSymlinksInPath().standardizedFileURL.path

        let mutability: MutabilityPolicy
        if isReadOnlySystem {
            mutability = .readOnlySystem(reason: readOnlyReason ?? "系统只读技能")
        } else if isSymlink {
            mutability = .symlink(targetPath: canonicalDir)
        } else {
            mutability = .mutable
        }

        let (fileCount, totalBytes, latestModDate) = measureDirectory(url: directoryURL)
        let defModDate = (try? fm.attributesOfItem(atPath: definitionURL.path)[.modificationDate] as? Date)
        let lockInfo = lockMap[skillName.lowercased()] ?? lockMap[folderName.lowercased()]

        return SkillRecord(
            name: skillName,
            folderName: folderName,
            description: description,
            scope: scope,
            agent: agent,
            lifecycle: lifecycle,
            mutability: mutability,
            skillDirectory: SkillPath(directoryURL.path),
            definitionFile: SkillPath(definitionURL.path),
            resolvedCanonicalDirectory: canonicalDir,
            frontmatter: parsed.frontmatter,
            fileCount: fileCount,
            totalBytes: totalBytes,
            modifiedAt: defModDate ?? latestModDate,
            lockInfo: lockInfo,
            pluginName: pluginName
        )
    }

    private func measureDirectory(url: URL) -> (Int, Int64, Date?) {
        let fm = FileManager.default
        let resolved = url.resolvingSymlinksInPath()
        var count = 0
        var bytes: Int64 = 0
        var latest: Date?
        if let enumerator = fm.enumerator(
            at: resolved,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) {
            for case let fileURL as URL in enumerator {
                guard let vals = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]),
                      vals.isRegularFile == true else {
                    continue
                }
                count += 1
                bytes += Int64(vals.fileSize ?? 0)
                if let m = vals.contentModificationDate {
                    if latest == nil || m > latest! {
                        latest = m
                    }
                }
                if count > 500 {
                    break
                }
            }
        }
        return (count, bytes, latest)
    }

    private func loadAgentsSkillLock(homeDirectory: URL) -> [String: SkillSourceLockInfo] {
        let lockURL = homeDirectory.appendingPathComponent(".agents/.skill-lock.json")
        guard let data = try? Data(contentsOf: lockURL),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let skills = json["skills"] as? [String: [String: Any]] else {
            return [:]
        }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let isoFallback = ISO8601DateFormatter()

        var map: [String: SkillSourceLockInfo] = [:]
        for (key, value) in skills {
            guard let source = value["source"] as? String else { continue }
            let sourceUrl = value["sourceUrl"] as? String
            let installed = (value["installedAt"] as? String).flatMap { iso.date(from: $0) ?? isoFallback.date(from: $0) }
            let updated = (value["updatedAt"] as? String).flatMap { iso.date(from: $0) ?? isoFallback.date(from: $0) }
            map[key.lowercased()] = SkillSourceLockInfo(
                source: source,
                sourceUrl: sourceUrl,
                installedAt: installed,
                updatedAt: updated
            )
        }
        return map
    }

    private func firstNonHeadingLine(in body: String) -> String? {
        for raw in body.components(separatedBy: .newlines) {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || trimmed.hasPrefix("#") || trimmed.hasPrefix("```") {
                continue
            }
            return String(trimmed.prefix(160))
        }
        return nil
    }

    private func extractPluginName(from skillDir: URL, relativeTo rootURL: URL) -> String? {
        let rel = relativePath(of: skillDir, to: rootURL)
        let parts = rel.split(separator: "/").map(String.init)
        return parts.first
    }

    private func extractCollectionPackName(relativePath: String) -> String? {
        let parts = relativePath.split(separator: "/").map(String.init)
        if parts.count >= 3 && parts.contains("skills") {
            return parts.first
        }
        return nil
    }

    private func relativePath(of url: URL, to base: URL) -> String {
        let full = url.standardizedFileURL.path
        let prefix = base.standardizedFileURL.path
        if full.hasPrefix(prefix + "/") {
            return String(full.dropFirst(prefix.count + 1))
        }
        return url.lastPathComponent
    }

    private func decodeProjectFolderLabel(_ encoded: String) -> String {
        let parts = encoded.split(separator: "-").map(String.init)
        if parts.count >= 2 {
            return parts.suffix(2).joined(separator: "/")
        }
        return encoded
    }
}
