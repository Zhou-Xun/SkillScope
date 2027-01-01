import Foundation

public struct UsageIndexConfiguration: Sendable {
    public let homeDirectory: URL
    public let cacheFileURL: URL
    public let maxFilesPerSource: Int

    public init(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        cacheFileURL: URL? = nil,
        maxFilesPerSource: Int = 2000
    ) {
        self.homeDirectory = homeDirectory
        if let cacheFileURL {
            self.cacheFileURL = cacheFileURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? homeDirectory.appendingPathComponent("Library/Application Support")
            self.cacheFileURL = appSupport
                .appendingPathComponent("SkillScope", isDirectory: true)
                .appendingPathComponent("usage-cache-v1.json")
        }
        self.maxFilesPerSource = maxFilesPerSource
    }
}

private struct CachedTranscriptEntry: Codable, Sendable {
    let fileSize: Int64
    let mtimeEpoch: Int64
    let events: [UsageEvent]
}

private struct UsageCacheDiskModel: Codable, Sendable {
    let version: Int
    let entries: [String: CachedTranscriptEntry]
}

private struct TranscriptCandidate: Sendable {
    let url: URL
    let source: UsageSourceKind
    let fileSize: Int64
    let mtimeEpoch: Int64
}

public actor UsageIndexEngine {
    private let configuration: UsageIndexConfiguration
    private var cache: [String: CachedTranscriptEntry] = [:]
    private var cacheLoaded = false

    public init(configuration: UsageIndexConfiguration = UsageIndexConfiguration()) {
        self.configuration = configuration
    }

    public func buildIndex(
        knownSkillNames: Set<String>,
        now: Date = Date(),
        onProgress: (@Sendable (UsageScanProgress) -> Void)? = nil
    ) async -> UsageIndexSnapshot {
        let start = Date()
        loadCacheIfNeeded()

        let candidates = discoverTranscriptFiles()
        let total = candidates.count
        var allEvents: [UsageEvent] = []
        var cacheHits = 0
        var filesParsed = 0
        var toParse: [TranscriptCandidate] = []

        for item in candidates {
            let key = item.url.path
            if let existing = cache[key],
               existing.fileSize == item.fileSize,
               existing.mtimeEpoch == item.mtimeEpoch {
                cacheHits += 1
                allEvents.append(contentsOf: existing.events)
            } else {
                toParse.append(item)
            }
        }

        if let onProgress {
            onProgress(UsageScanProgress(scannedFiles: cacheHits, totalFiles: total, cachedFiles: cacheHits))
        }

        // Parallel bounded scan across CPU cores for uncached/changed files
        let concurrency = max(2, min(8, ProcessInfo.processInfo.activeProcessorCount))
        var completed = cacheHits

        var index = 0
        while index < toParse.count {
            if Task.isCancelled {
                break
            }
            let batchEnd = min(index + concurrency * 4, toParse.count)
            let batch = Array(toParse[index..<batchEnd])

            let batchResults = await withTaskGroup(of: (TranscriptCandidate, [UsageEvent]).self) { group in
                for candidate in batch {
                    group.addTask {
                        let events = TranscriptParsers.parseFile(
                            url: candidate.url,
                            source: candidate.source,
                            knownSkillNames: knownSkillNames
                        )
                        return (candidate, events)
                    }
                }
                var collected: [(TranscriptCandidate, [UsageEvent])] = []
                for await pair in group {
                    collected.append(pair)
                }
                return collected
            }

            for (candidate, events) in batchResults {
                cache[candidate.url.path] = CachedTranscriptEntry(
                    fileSize: candidate.fileSize,
                    mtimeEpoch: candidate.mtimeEpoch,
                    events: events
                )
                allEvents.append(contentsOf: events)
                filesParsed += 1
                completed += 1
            }

            if let onProgress {
                onProgress(UsageScanProgress(scannedFiles: completed, totalFiles: total, cachedFiles: cacheHits))
            }
            index = batchEnd
        }

        // Prune deleted files from cache and save if dirty (skip pruning on cancelled partial run)
        if !Task.isCancelled {
            let livePaths = Set(candidates.map(\.url.path))
            let previousCount = cache.count
            cache = cache.filter { livePaths.contains($0.key) }
            if filesParsed > 0 || cache.count != previousCount {
                saveCache()
            }
        }

        let (byKey, byPath, pathlessByKey) = Self.aggregate(events: allEvents, now: now)
        let durationMs = Int(Date().timeIntervalSince(start) * 1000)

        return UsageIndexSnapshot(
            statsBySkillKey: byKey,
            statsByCanonicalPath: byPath,
            pathlessStatsBySkillKey: pathlessByKey,
            totalFilesScanned: total,
            cacheHits: cacheHits,
            filesParsed: filesParsed,
            totalEvents: allEvents.count,
            scanDurationMs: durationMs,
            indexedAt: now
        )
    }

    public static func aggregate(
        events: [UsageEvent],
        now: Date = Date()
    ) -> (byKey: [String: SkillUsageStats], byPath: [String: SkillUsageStats], pathlessByKey: [String: SkillUsageStats]) {
        var groupedByKey: [String: [UsageEvent]] = [:]
        var groupedByPath: [String: [UsageEvent]] = [:]
        var pathlessByKey: [String: [UsageEvent]] = [:]

        for ev in events {
            let key = ev.skillName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !key.isEmpty {
                groupedByKey[key, default: []].append(ev)
                if ev.skillPath == nil || ev.skillPath?.isEmpty == true {
                    pathlessByKey[key, default: []].append(ev)
                }
            }
            if let path = ev.skillPath, !path.isEmpty {
                groupedByPath[path, default: []].append(ev)
            }
        }

        // Merge pathless slash/tool invocations into every canonical path that shares the same skill name
        var mergedByPath: [String: [UsageEvent]] = groupedByPath
        for (path, pathEvents) in groupedByPath {
            if let first = pathEvents.first {
                let key = first.skillName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if let extras = pathlessByKey[key], !extras.isEmpty {
                    mergedByPath[path, default: []].append(contentsOf: extras)
                }
            }
        }

        let statsByKey = groupedByKey.mapValues { buildStats(for: $0, now: now) }
        let statsByPath = mergedByPath.mapValues { buildStats(for: $0, now: now) }
        let statsPathless = pathlessByKey.mapValues { buildStats(for: $0, now: now) }
        return (statsByKey, statsByPath, statsPathless)
    }

    private static func buildStats(for events: [UsageEvent], now: Date) -> SkillUsageStats {
        let calendar = Calendar.current
        let todayStart = calendar.startOfDay(for: now)
        let sevenDaysAgo = calendar.date(byAdding: .day, value: -6, to: todayStart) ?? now
        let thirtyDaysAgo = calendar.date(byAdding: .day, value: -29, to: todayStart) ?? now

        let dayFormatter = DateFormatter()
        dayFormatter.calendar = calendar
        dayFormatter.locale = Locale(identifier: "en_US_POSIX")
        dayFormatter.dateFormat = "yyyy-MM-dd"

        var sessions = Set<String>()
        var bySource: [UsageSourceKind: Int] = [:]
        var countsByDayKey: [String: Int] = [:]
        var calls7d = 0
        var calls30d = 0
        var lastUsed: Date?

        for ev in events {
            sessions.insert("\(ev.source.rawValue):\(ev.sessionId)")
            bySource[ev.source, default: 0] += 1
            if lastUsed == nil || ev.timestamp > lastUsed! {
                lastUsed = ev.timestamp
            }
            if ev.timestamp >= sevenDaysAgo {
                calls7d += 1
            }
            if ev.timestamp >= thirtyDaysAgo {
                calls30d += 1
                let dayKey = dayFormatter.string(from: ev.timestamp)
                countsByDayKey[dayKey, default: 0] += 1
            }
        }

        var dailyPoints: [DailyUsagePoint] = []
        dailyPoints.reserveCapacity(30)
        for offset in stride(from: -29, through: 0, by: 1) {
            if let dayDate = calendar.date(byAdding: .day, value: offset, to: todayStart) {
                let key = dayFormatter.string(from: dayDate)
                dailyPoints.append(DailyUsagePoint(dayKey: key, date: dayDate, count: countsByDayKey[key] ?? 0))
            }
        }

        let sortedRecent = Array(events.sorted { $0.timestamp > $1.timestamp }.prefix(25))
        let weeklyRate = Double(calls30d) / (30.0 / 7.0)
        let tier = FrequencyTier.classify(callsLast30Days: calls30d, totalCalls: events.count)

        return SkillUsageStats(
            totalInvocations: events.count,
            distinctSessions: sessions.count,
            callsLast7Days: calls7d,
            callsLast30Days: calls30d,
            callsPerWeek30d: weeklyRate,
            lastUsedAt: lastUsed,
            bySource: bySource,
            daily30d: dailyPoints,
            recentEvents: sortedRecent,
            tier: tier
        )
    }

    private func discoverTranscriptFiles() -> [TranscriptCandidate] {
        var result: [TranscriptCandidate] = []
        let home = configuration.homeDirectory

        // 1. Cursor transcripts: jump directly into ~/.cursor/projects/<proj>/agent-transcripts
        let cursorRoot = home.appendingPathComponent(".cursor/projects")
        result.append(contentsOf: collectCursorTranscripts(under: cursorRoot, limit: configuration.maxFilesPerSource))

        // 2. Antigravity transcripts: ~/.gemini/antigravity/brain/*/.system_generated/logs/transcript.jsonl
        let agRoot = home.appendingPathComponent(".gemini/antigravity/brain")
        result.append(contentsOf: collectAntigravityTranscripts(under: agRoot, limit: configuration.maxFilesPerSource))

        // 3. Codex sessions: ~/.codex/sessions/**/*.jsonl
        let codexRoot = home.appendingPathComponent(".codex/sessions")
        result.append(contentsOf: collectJSONLFiles(
            under: codexRoot,
            source: .codex,
            requirePathSubstring: nil,
            limit: configuration.maxFilesPerSource
        ))

        // 4. Claude Code sessions: ~/.claude/projects/**/*.jsonl
        let claudeRoot = home.appendingPathComponent(".claude/projects")
        result.append(contentsOf: collectJSONLFiles(
            under: claudeRoot,
            source: .claude,
            requirePathSubstring: nil,
            limit: configuration.maxFilesPerSource
        ))

        return result
    }

    private func collectCursorTranscripts(under root: URL, limit: Int) -> [TranscriptCandidate] {
        let fm = FileManager.default
        guard let projDirs = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else {
            return []
        }
        var items: [TranscriptCandidate] = []
        for proj in projDirs {
            let transcriptsDir = proj.appendingPathComponent("agent-transcripts")
            guard fm.fileExists(atPath: transcriptsDir.path) else { continue }
            if let enumerator = fm.enumerator(
                at: transcriptsDir,
                includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey],
                options: [.skipsHiddenFiles]
            ) {
                for case let fileURL as URL in enumerator {
                    guard fileURL.pathExtension == "jsonl" else { continue }
                    if let candidate = makeCandidate(url: fileURL, source: .cursor) {
                        items.append(candidate)
                    }
                }
            }
        }
        items.sort { $0.mtimeEpoch > $1.mtimeEpoch }
        return Array(items.prefix(limit))
    }

    private func collectAntigravityTranscripts(under root: URL, limit: Int) -> [TranscriptCandidate] {
        let fm = FileManager.default
        guard let convDirs = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else {
            return []
        }
        var items: [TranscriptCandidate] = []
        for dir in convDirs {
            let fileURL = dir.appendingPathComponent(".system_generated/logs/transcript.jsonl")
            guard let candidate = makeCandidate(url: fileURL, source: .antigravity) else { continue }
            items.append(candidate)
        }
        items.sort { $0.mtimeEpoch > $1.mtimeEpoch }
        return Array(items.prefix(limit))
    }

    private func collectJSONLFiles(
        under root: URL,
        source: UsageSourceKind,
        requirePathSubstring: String?,
        limit: Int
    ) -> [TranscriptCandidate] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: root.path) else { return [] }
        var items: [TranscriptCandidate] = []
        if let enumerator = fm.enumerator(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) {
            for case let fileURL as URL in enumerator {
                guard fileURL.pathExtension == "jsonl" else { continue }
                if let required = requirePathSubstring, !fileURL.path.contains(required) {
                    continue
                }
                if let candidate = makeCandidate(url: fileURL, source: source) {
                    items.append(candidate)
                }
            }
        }
        items.sort { $0.mtimeEpoch > $1.mtimeEpoch }
        return Array(items.prefix(limit))
    }

    private func makeCandidate(url: URL, source: UsageSourceKind) -> TranscriptCandidate? {
        guard let vals = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]),
              vals.isRegularFile == true else {
            return nil
        }
        let size = Int64(vals.fileSize ?? 0)
        guard size > 0 else { return nil }
        let mtime = Int64((vals.contentModificationDate ?? .distantPast).timeIntervalSince1970)
        return TranscriptCandidate(url: url, source: source, fileSize: size, mtimeEpoch: mtime)
    }

    private static let cacheFormatVersion = 2

    private func loadCacheIfNeeded() {
        guard !cacheLoaded else { return }
        cacheLoaded = true
        guard let data = try? Data(contentsOf: configuration.cacheFileURL),
              let decoded = try? JSONDecoder().decode(UsageCacheDiskModel.self, from: data),
              decoded.version == Self.cacheFormatVersion else {
            return
        }
        self.cache = decoded.entries
    }

    private func saveCache() {
        let dir = configuration.cacheFileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let model = UsageCacheDiskModel(version: Self.cacheFormatVersion, entries: cache)
        if let data = try? JSONEncoder().encode(model) {
            try? data.write(to: configuration.cacheFileURL, options: .atomic)
        }
    }
}
