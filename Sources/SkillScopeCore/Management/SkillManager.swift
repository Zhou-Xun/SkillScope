import Foundation

public enum SkillManagementError: LocalizedError, Equatable, Sendable {
    case readOnlyProtected(String)
    case invalidSkillName(String)
    case destinationAlreadyExists(String)
    case missingProjectReference
    case missingDefinitionFile(String)
    case cannotMoveSymlink(String)
    case filesystemError(String)

    public var errorDescription: String? {
        switch self {
        case .readOnlyProtected(let reason):
            return "受保护的只读技能无法修改或删除：\(reason)"
        case .invalidSkillName(let name):
            return "技能名称无效（仅允许小写字母、数字、连字符和下划线）：\(name)"
        case .destinationAlreadyExists(let path):
            return "目标位置已存在同名技能：\(path)"
        case .missingProjectReference:
            return "请先选择一个目标项目目录。"
        case .missingDefinitionFile(let path):
            return "未找到 SKILL.md 定义文件：\(path)"
        case .cannotMoveSymlink(let path):
            return "软链接技能不能直接迁移，请先定位真实目录或删除链接：\(path)"
        case .filesystemError(let msg):
            return "文件系统操作失败：\(msg)"
        }
    }
}

public enum TransferMode: String, CaseIterable, Sendable, Identifiable {
    case move
    case copy

    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .move: return "移动到目标范围"
        case .copy: return "复制到目标范围"
        }
    }
}

public enum ScopeDestination: Hashable, Sendable {
    case projectUser(project: ProjectReference, agent: SkillAgent)
    case projectGroup(project: ProjectReference, agent: SkillAgent)
    case allUsers(agent: SkillAgent)

    public var category: ScopeCategory {
        switch self {
        case .projectUser: return .projectUser
        case .projectGroup: return .projectGroup
        case .allUsers: return .allUsers
        }
    }

    public func targetDirectory(
        skillFolderName: String,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> URL {
        switch self {
        case .projectUser(let project, let agent):
            let root = URL(fileURLWithPath: project.rootPath)
            if project.isGitRepository {
                return root
                    .appendingPathComponent(agent.hiddenDirectoryName, isDirectory: true)
                    .appendingPathComponent("skills", isDirectory: true)
                    .appendingPathComponent(skillFolderName, isDirectory: true)
            } else {
                return root
                    .appendingPathComponent(agent.hiddenDirectoryName, isDirectory: true)
                    .appendingPathComponent("skills.local", isDirectory: true)
                    .appendingPathComponent(skillFolderName, isDirectory: true)
            }
        case .projectGroup(let project, let agent):
            let root = URL(fileURLWithPath: project.rootPath)
            return root
                .appendingPathComponent(agent.hiddenDirectoryName, isDirectory: true)
                .appendingPathComponent("skills", isDirectory: true)
                .appendingPathComponent(skillFolderName, isDirectory: true)
        case .allUsers(let agent):
            switch agent {
            case .opencode:
                return homeDirectory
                    .appendingPathComponent(".config/opencode/skills", isDirectory: true)
                    .appendingPathComponent(skillFolderName, isDirectory: true)
            case .antigravity:
                return homeDirectory
                    .appendingPathComponent(".gemini/antigravity/skills", isDirectory: true)
                    .appendingPathComponent(skillFolderName, isDirectory: true)
            case .windsurf:
                return homeDirectory
                    .appendingPathComponent(".codeium/windsurf/skills", isDirectory: true)
                    .appendingPathComponent(skillFolderName, isDirectory: true)
            default:
                return homeDirectory
                    .appendingPathComponent(agent.hiddenDirectoryName, isDirectory: true)
                    .appendingPathComponent("skills", isDirectory: true)
                    .appendingPathComponent(skillFolderName, isDirectory: true)
            }
        }
    }
}

public final class SkillManager: Sendable {
    private let homeDirectory: URL

    public init(homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.homeDirectory = homeDirectory
    }

    public static func isValidSkillName(_ name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 64 else { return false }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789-_")
        guard let first = trimmed.unicodeScalars.first,
              CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789").contains(first) else {
            return false
        }
        return trimmed.unicodeScalars.allSatisfy { allowed.contains($0) }
    }

    /// Safely deletes a skill: removes symlink directly without touching target, or moves real folder to macOS Trash.
    @discardableResult
    public func deleteSkill(_ record: SkillRecord) throws -> URL? {
        switch record.mutability {
        case .readOnlySystem(let reason):
            throw SkillManagementError.readOnlyProtected(reason)
        case .symlink:
            do {
                try FileManager.default.removeItem(at: record.skillDirectory.url)
                return nil
            } catch {
                throw SkillManagementError.filesystemError(error.localizedDescription)
            }
        case .mutable:
            do {
                var trashedURL: NSURL?
                try FileManager.default.trashItem(at: record.skillDirectory.url, resultingItemURL: &trashedURL)
                cleanupGitExcludeIfNeeded(for: record)
                return trashedURL as URL?
            } catch {
                throw SkillManagementError.filesystemError(error.localizedDescription)
            }
        }
    }

    /// Atomically toggles `SKILL.md` <-> `SKILL.md.disabled` in place.
    @discardableResult
    public func toggleLifecycle(_ record: SkillRecord) throws -> SkillLifecycle {
        switch record.mutability {
        case .readOnlySystem(let reason):
            throw SkillManagementError.readOnlyProtected(reason)
        case .symlink:
            throw SkillManagementError.cannotMoveSymlink(record.skillDirectory.displayPath)
        case .mutable:
            break
        }

        let dirURL = record.skillDirectory.url
        let enabledURL = dirURL.appendingPathComponent("SKILL.md")
        let disabledURL = dirURL.appendingPathComponent("SKILL.md.disabled")
        let fm = FileManager.default

        do {
            switch record.lifecycle {
            case .enabled:
                guard fm.fileExists(atPath: enabledURL.path) else {
                    throw SkillManagementError.missingDefinitionFile(enabledURL.path)
                }
                try fm.moveItem(at: enabledURL, to: disabledURL)
                return .disabled
            case .disabled:
                guard fm.fileExists(atPath: disabledURL.path) else {
                    throw SkillManagementError.missingDefinitionFile(disabledURL.path)
                }
                try fm.moveItem(at: disabledURL, to: enabledURL)
                return .enabled
            }
        } catch let err as SkillManagementError {
            throw err
        } catch {
            throw SkillManagementError.filesystemError(error.localizedDescription)
        }
    }

    /// Moves or copies a skill across scopes (`项目用户`, `项目组`, `全体用户`) and keeps `.git/info/exclude` in sync.
    @discardableResult
    public func transferSkill(
        _ record: SkillRecord,
        to destination: ScopeDestination,
        mode: TransferMode
    ) throws -> URL {
        if mode == .move {
            switch record.mutability {
            case .readOnlySystem(let reason):
                throw SkillManagementError.readOnlyProtected(reason)
            case .symlink:
                throw SkillManagementError.cannotMoveSymlink(record.skillDirectory.displayPath)
            case .mutable:
                break
            }
        }

        let sourceURL = record.skillDirectory.url.resolvingSymlinksInPath()
        let targetURL = destination.targetDirectory(
            skillFolderName: record.folderName,
            homeDirectory: homeDirectory
        )
        let fm = FileManager.default

        // Special case: switching between 项目用户 <-> 项目组 in the exact same directory inside a git repo
        if mode == .move && sourceURL.standardizedFileURL.path == targetURL.standardizedFileURL.path {
            try syncGitExclude(destination: destination, folderName: record.folderName)
            return targetURL
        }

        if fm.fileExists(atPath: targetURL.path) {
            throw SkillManagementError.destinationAlreadyExists(SkillPath(targetURL.path).displayPath)
        }

        do {
            try fm.createDirectory(at: targetURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            switch mode {
            case .move:
                try fm.moveItem(at: record.skillDirectory.url, to: targetURL)
                cleanupGitExcludeIfNeeded(for: record)
            case .copy:
                try fm.copyItem(at: sourceURL, to: targetURL)
            }
            try syncGitExclude(destination: destination, folderName: record.folderName)
            return targetURL
        } catch let err as SkillManagementError {
            throw err
        } catch {
            throw SkillManagementError.filesystemError(error.localizedDescription)
        }
    }

    /// Creates a new skill directory with SKILL.md inside the selected scope.
    @discardableResult
    public func createSkill(
        name: String,
        description: String,
        instructions: String,
        disableModelInvocation: Bool,
        destination: ScopeDestination
    ) throws -> URL {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isValidSkillName(trimmedName) else {
            throw SkillManagementError.invalidSkillName(trimmedName)
        }

        let targetURL = destination.targetDirectory(
            skillFolderName: trimmedName,
            homeDirectory: homeDirectory
        )
        let fm = FileManager.default
        if fm.fileExists(atPath: targetURL.path) {
            throw SkillManagementError.destinationAlreadyExists(SkillPath(targetURL.path).displayPath)
        }

        do {
            try fm.createDirectory(at: targetURL, withIntermediateDirectories: true)
            let markdown = FrontmatterParser.renderTemplate(
                name: trimmedName,
                description: description.isEmpty ? "Developer skill for \(trimmedName)" : description,
                disableModelInvocation: disableModelInvocation,
                instructions: instructions
            )
            let defURL = targetURL.appendingPathComponent("SKILL.md")
            try markdown.write(to: defURL, atomically: true, encoding: .utf8)
            try syncGitExclude(destination: destination, folderName: trimmedName)
            return targetURL
        } catch {
            try? fm.removeItem(at: targetURL)
            throw SkillManagementError.filesystemError(error.localizedDescription)
        }
    }

    /// Imports an existing local skill directory into the selected scope.
    @discardableResult
    public func importSkill(
        from sourceDirectory: URL,
        destination: ScopeDestination
    ) throws -> URL {
        let fm = FileManager.default
        let enabledFile = sourceDirectory.appendingPathComponent("SKILL.md")
        let disabledFile = sourceDirectory.appendingPathComponent("SKILL.md.disabled")
        guard fm.fileExists(atPath: enabledFile.path) || fm.fileExists(atPath: disabledFile.path) else {
            throw SkillManagementError.missingDefinitionFile(enabledFile.path)
        }

        let folderName = sourceDirectory.lastPathComponent
        guard Self.isValidSkillName(folderName) else {
            throw SkillManagementError.invalidSkillName(folderName)
        }
        let targetURL = destination.targetDirectory(
            skillFolderName: folderName,
            homeDirectory: homeDirectory
        )
        if fm.fileExists(atPath: targetURL.path) {
            throw SkillManagementError.destinationAlreadyExists(SkillPath(targetURL.path).displayPath)
        }

        do {
            try fm.createDirectory(at: targetURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.copyItem(at: sourceDirectory, to: targetURL)
            try syncGitExclude(destination: destination, folderName: folderName)
            return targetURL
        } catch {
            try? fm.removeItem(at: targetURL)
            throw SkillManagementError.filesystemError(error.localizedDescription)
        }
    }

    public func saveSkillMarkdown(_ record: SkillRecord, content: String) throws {
        if case .readOnlySystem(let reason) = record.mutability {
            throw SkillManagementError.readOnlyProtected(reason)
        }
        do {
            try content.write(to: record.definitionFile.url, atomically: true, encoding: .utf8)
        } catch {
            throw SkillManagementError.filesystemError(error.localizedDescription)
        }
    }

    private func syncGitExclude(destination: ScopeDestination, folderName: String) throws {
        switch destination {
        case .projectUser(let project, let agent):
            if project.isGitRepository {
                let rel = "\(agent.hiddenDirectoryName)/skills/\(folderName)"
                try GitIgnoreChecker.ensureGitExclude(projectRoot: project.rootPath, relativePath: rel)
            }
        case .projectGroup(let project, let agent):
            if project.isGitRepository {
                let rel = "\(agent.hiddenDirectoryName)/skills/\(folderName)"
                try GitIgnoreChecker.removeGitExclude(projectRoot: project.rootPath, relativePath: rel)
            }
        case .allUsers:
            break
        }
    }

    private func cleanupGitExcludeIfNeeded(for record: SkillRecord) {
        guard case .projectUser(let project) = record.scope, project.isGitRepository else {
            return
        }
        let prefix = project.rootPath + "/"
        if record.skillDirectory.rawPath.hasPrefix(prefix) {
            let rel = String(record.skillDirectory.rawPath.dropFirst(prefix.count))
            try? GitIgnoreChecker.removeGitExclude(projectRoot: project.rootPath, relativePath: rel)
        }
    }
}
