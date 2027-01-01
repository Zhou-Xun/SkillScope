import Foundation
import SkillScopeCore

@main
struct SkillScopeCLI {
    static func main() async {
        let args = Array(CommandLine.arguments.dropFirst())
        let includeUsage = args.contains("--usage")
        let extraProjects = args.enumerated().compactMap { idx, val -> String? in
            if val == "--project", idx + 1 < args.count {
                return args[idx + 1]
            }
            return nil
        }

        let registry = ProjectRegistry()
        var projects = registry.loadProjects(includeAutoDiscovered: true)
        for p in extraProjects {
            let std = URL(fileURLWithPath: p).standardizedFileURL.path
            if !projects.contains(where: { $0.rootPath == std }) {
                let isGit = FileManager.default.fileExists(atPath: URL(fileURLWithPath: std).appendingPathComponent(".git").path)
                projects.append(ProjectReference(
                    name: URL(fileURLWithPath: std).lastPathComponent,
                    rootPath: std,
                    isGitRepository: isGit
                ))
            }
        }

        let scanner = SkillScanner()
        let inventory = scanner.scan(configuration: ScanConfiguration(projects: projects))

        let byScope = Dictionary(grouping: inventory.skills, by: { $0.scope.category })
        print("SkillScope CLI Probe")
        print("  Scanned skills: \(inventory.skills.count) in \(inventory.scanDurationMs)ms")
        print("  Projects monitored: \(projects.count)")
        for scope in ScopeCategory.allCases {
            print("    - \(scope.title): \(byScope[scope]?.count ?? 0)")
        }

        if includeUsage {
            let knownNames = Set(inventory.skills.map(\.normalizedKey))
            let engine = UsageIndexEngine()
            let usage = await engine.buildIndex(knownSkillNames: knownNames)
            print("  Usage scan: \(usage.totalFilesScanned) files (\(usage.cacheHits) cached, \(usage.filesParsed) parsed) in \(usage.scanDurationMs)ms, \(usage.totalEvents) events")
            let ranked = inventory.skills
                .map { ($0, usage.stats(for: $0)) }
                .filter { $0.1.totalInvocations > 0 }
                .sorted { $0.1.totalInvocations > $1.1.totalInvocations }
            print("  Top used installed skills:")
            var printed = Set<String>()
            for (skill, stats) in ranked {
                if printed.contains(skill.normalizedKey) { continue }
                printed.insert(skill.normalizedKey)
                print("    - \(skill.name) [\(skill.scope.category.title) / \(skill.agent.shortName)]: \(stats.totalInvocations) calls, \(stats.distinctSessions) sessions, 30d=\(stats.callsLast30Days)")
                if printed.count >= 15 { break }
            }
        }
    }
}
