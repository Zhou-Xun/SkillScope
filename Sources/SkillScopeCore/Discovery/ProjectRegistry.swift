import Foundation

private struct ProjectRegistryStoreModel: Codable, Sendable {
    var savedPaths: [String]
    var excludedAutoPaths: [String]
}

public final class ProjectRegistry: Sendable {
    private let storageURL: URL
    private let homeDirectory: URL

    public init(
        storageURL: URL? = nil,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) {
        self.homeDirectory = homeDirectory
        if let storageURL {
            self.storageURL = storageURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? homeDirectory.appendingPathComponent("Library/Application Support")
            self.storageURL = appSupport
                .appendingPathComponent("SkillScope", isDirectory: true)
                .appendingPathComponent("projects.json")
        }
    }

    public func loadProjects(includeAutoDiscovered: Bool = true) -> [ProjectReference] {
        let state = loadState()
        let excluded = Set(state.excludedAutoPaths.map { URL(fileURLWithPath: $0).standardizedFileURL.path })
        var seen = Set<String>()
        var result: [ProjectReference] = []

        func appendIfValid(_ rawPath: String) {
            let standardized = URL(fileURLWithPath: rawPath).standardizedFileURL.path
            guard !seen.contains(standardized) else { return }
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: standardized, isDirectory: &isDir), isDir.boolValue else {
                return
            }
            seen.insert(standardized)
            let url = URL(fileURLWithPath: standardized)
            let isGit = GitIgnoreChecker.resolveGitDirectory(projectRoot: standardized) != nil
            result.append(ProjectReference(name: url.lastPathComponent, rootPath: standardized, isGitRepository: isGit))
        }

        for saved in state.savedPaths {
            appendIfValid(saved)
        }

        if includeAutoDiscovered {
            for discovered in discoverRecentCodexProjects(limit: 40) {
                let std = URL(fileURLWithPath: discovered).standardizedFileURL.path
                if !excluded.contains(std) {
                    appendIfValid(std)
                }
            }
        }

        return result.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    public func loadSavedPaths() -> [String] {
        loadState().savedPaths
    }

    public func addProject(path: String) throws -> [ProjectReference] {
        let standardized = URL(fileURLWithPath: path).standardizedFileURL.path
        var state = loadState()
        if !state.savedPaths.contains(standardized) {
            state.savedPaths.append(standardized)
        }
        state.excludedAutoPaths.removeAll {
            URL(fileURLWithPath: $0).standardizedFileURL.path == standardized
        }
        try persist(state: state)
        return loadProjects()
    }

    public func removeProject(path: String) throws -> [ProjectReference] {
        let standardized = URL(fileURLWithPath: path).standardizedFileURL.path
        var state = loadState()
        state.savedPaths.removeAll {
            URL(fileURLWithPath: $0).standardizedFileURL.path == standardized
        }
        if !state.excludedAutoPaths.contains(standardized) {
            state.excludedAutoPaths.append(standardized)
        }
        try persist(state: state)
        return loadProjects(includeAutoDiscovered: true)
    }

    private func loadState() -> ProjectRegistryStoreModel {
        guard let data = try? Data(contentsOf: storageURL) else {
            return ProjectRegistryStoreModel(savedPaths: [], excludedAutoPaths: [])
        }
        if let decoded = try? JSONDecoder().decode(ProjectRegistryStoreModel.self, from: data) {
            return decoded
        }
        if let legacy = try? JSONDecoder().decode([String].self, from: data) {
            return ProjectRegistryStoreModel(savedPaths: legacy, excludedAutoPaths: [])
        }
        return ProjectRegistryStoreModel(savedPaths: [], excludedAutoPaths: [])
    }

    private func persist(state: ProjectRegistryStoreModel) throws {
        let dir = storageURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(state)
        try data.write(to: storageURL, options: .atomic)
    }

    /// Reads line 1 (`session_meta`) of the most recent Codex rollout files to discover active project roots.
    public func discoverRecentCodexProjects(limit: Int = 40) -> [String] {
        let sessionsRoot = homeDirectory.appendingPathComponent(".codex/sessions")
        guard FileManager.default.fileExists(atPath: sessionsRoot.path) else {
            return []
        }
        var jsonlFiles: [(URL, Date)] = []
        if let enumerator = FileManager.default.enumerator(
            at: sessionsRoot,
            includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) {
            for case let fileURL as URL in enumerator {
                guard fileURL.pathExtension == "jsonl" else { continue }
                let mtime = (try? fileURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                jsonlFiles.append((fileURL, mtime))
            }
        }
        jsonlFiles.sort { $0.1 > $1.1 }

        var discovered: [String] = []
        var seen = Set<String>()
        for (fileURL, _) in jsonlFiles.prefix(limit) {
            guard let cwd = extractCodexCwd(from: fileURL), !cwd.isEmpty else {
                continue
            }
            let std = URL(fileURLWithPath: cwd).standardizedFileURL.path
            if std == homeDirectory.path
                || std == "/"
                || std.hasPrefix("/tmp")
                || std.hasPrefix("/private/tmp")
                || std.contains("/.worktrees/")
                || std.contains("/Documents/Codex/") {
                continue
            }
            if !seen.contains(std) && FileManager.default.fileExists(atPath: std) {
                seen.insert(std)
                discovered.append(std)
            }
        }
        return discovered
    }

    private func extractCodexCwd(from url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        let chunk = handle.readData(ofLength: 131_072)
        guard !chunk.isEmpty else { return nil }
        let lineData: Data
        if let newlineIdx = chunk.firstIndex(of: 0x0A) {
            lineData = chunk[..<newlineIdx]
        } else {
            lineData = chunk
        }
        if let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any],
           let payload = obj["payload"] as? [String: Any],
           let cwd = payload["cwd"] as? String {
            return cwd
        }
        if let text = String(data: lineData, encoding: .utf8),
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
}
