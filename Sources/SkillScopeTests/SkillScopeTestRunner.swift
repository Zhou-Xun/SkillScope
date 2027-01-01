import Foundation
import SkillScopeCore

@main
struct SkillScopeTestMain {
    static func main() async {
        let runner = TestRunner()
        print("Running SkillScopeCore behavioral tests...")

        await runner.test("FrontmatterParser parses folded YAML, quotes, and disable-model-invocation") {
            let md = """
            ---
            name: release-helper
            description: >-
              Prepares release notes
              from git commits.
            disable-model-invocation: true
            license: "MIT"
            ---

            # Release Helper
            Body line.
            """
            let parsed = FrontmatterParser.parse(markdown: md)
            try runner.expectEqual(parsed.frontmatter.name, "release-helper")
            try runner.expectEqual(parsed.frontmatter.description, "Prepares release notes from git commits.")
            try runner.expectEqual(parsed.frontmatter.disableModelInvocation, true)
            try runner.expectEqual(parsed.frontmatter.rawFields["license"], "MIT")
            try runner.expect(parsed.body.contains("# Release Helper"))
        }

        await runner.test("GitIgnoreChecker classifies excluded project skills as projectUser") {
            try await withTempDirectory { temp in
                let repo = temp.appendingPathComponent("my-repo")
                try writeFixtureFile(at: repo.appendingPathComponent(".git/info/exclude"), content: """
                # local only
                .claude/skills/my-personal-skill/
                .cursor/skills.local
                """)
                try writeFixtureFile(at: repo.appendingPathComponent(".gitignore"), content: "*.local\n")
                let checker = GitIgnoreChecker(projectRoot: repo.path)
                try runner.expect(checker.isExcluded(relativePath: ".claude/skills/my-personal-skill"), "git/info/exclude entry should match")
                try runner.expect(!checker.isExcluded(relativePath: ".claude/skills/team-review"), "unlisted team skill should not be excluded")
                try runner.expect(checker.isExcluded(relativePath: ".cursor/skills.local/foo"), "skills.local should match")
                try runner.expect(checker.isExcluded(relativePath: ".agents/skills/scratch.local"), "*.local should match")
            }
        }

        await runner.test("SkillScanner discovers all three scopes, symlinks, disabled skills, and built-in read-only skills") {
            try await withTempDirectory { temp in
                let home = temp.appendingPathComponent("home")
                let projectDir = temp.appendingPathComponent("workspace/alpha")

                // 1. All-users global skill + symlink
                let agentsSkill = home.appendingPathComponent(".agents/skills/shared-linter")
                try writeFixtureFile(at: agentsSkill.appendingPathComponent("SKILL.md"), content: """
                ---
                name: shared-linter
                description: Global linter skill
                ---
                # Shared Linter
                """)
                let claudeSkillsDir = home.appendingPathComponent(".claude/skills")
                try FileManager.default.createDirectory(at: claudeSkillsDir, withIntermediateDirectories: true)
                try FileManager.default.createSymbolicLink(
                    at: claudeSkillsDir.appendingPathComponent("shared-linter"),
                    withDestinationURL: agentsSkill
                )

                // 2. Built-in read-only system skill
                try writeFixtureFile(at: home.appendingPathComponent(".cursor/skills-cursor/builtin-tool/SKILL.md"), content: """
                ---
                name: builtin-tool
                description: Built-in tool
                ---
                """)

                // 3. Disabled global skill
                try writeFixtureFile(at: home.appendingPathComponent(".codex/skills/paused-skill/SKILL.md.disabled"), content: """
                ---
                name: paused-skill
                description: Temporarily disabled
                ---
                """)

                // 4. Project-group (shared) vs Project-user (git-excluded + skills.local)
                try FileManager.default.createDirectory(at: projectDir.appendingPathComponent(".git/info"), withIntermediateDirectories: true)
                try writeFixtureFile(at: projectDir.appendingPathComponent(".git/info/exclude"), content: ".claude/skills/my-secret-helper/\n")
                try writeFixtureFile(at: projectDir.appendingPathComponent(".claude/skills/my-secret-helper/SKILL.md"), content: """
                ---
                name: my-secret-helper
                description: Personal helper in alpha
                ---
                """)
                try writeFixtureFile(at: projectDir.appendingPathComponent(".cursor/skills.local/local-notes/SKILL.md"), content: """
                ---
                name: local-notes
                description: Explicit local skill
                ---
                """)
                try writeFixtureFile(at: projectDir.appendingPathComponent(".claude/skills/team-deploy/SKILL.md"), content: """
                ---
                name: team-deploy
                description: Shared team deploy workflow
                ---
                """)

                let projectRef = ProjectReference(name: "alpha", rootPath: projectDir.path, isGitRepository: true)
                let config = ScanConfiguration(
                    homeDirectory: home,
                    systemRoots: [],
                    projects: [projectRef],
                    includeBuiltInSystem: true,
                    includePluginSkills: true
                )
                let snapshot = SkillScanner().scan(configuration: config)

                let byPath = Dictionary(uniqueKeysWithValues: snapshot.skills.map { ($0.skillDirectory.rawPath, $0) })
                try runner.expectEqual(snapshot.skills.count, 7, "should discover all 7 skills")

                let shared = try runner.unwrap(byPath[agentsSkill.standardizedFileURL.path])
                try runner.expectEqual(shared.scope.category, .allUsers)
                try runner.expectEqual(shared.mutability, .mutable)

                let symlinked = try runner.unwrap(byPath[claudeSkillsDir.appendingPathComponent("shared-linter").standardizedFileURL.path])
                try runner.expect(symlinked.mutability.isSymlink, "claude symlink should be detected")
                try runner.expectEqual(symlinked.resolvedCanonicalDirectory, shared.resolvedCanonicalDirectory)

                let builtin = try runner.unwrap(snapshot.skills.first { $0.name == "builtin-tool" })
                try runner.expectEqual(builtin.scope.category, .allUsers)
                try runner.expect(builtin.mutability.isReadOnly, "skills-cursor must be readOnlySystem")
                try runner.expect(!builtin.mutability.canDelete)

                let paused = try runner.unwrap(snapshot.skills.first { $0.name == "paused-skill" })
                try runner.expectEqual(paused.lifecycle, .disabled)

                let projectUser1 = try runner.unwrap(snapshot.skills.first { $0.name == "my-secret-helper" })
                try runner.expectEqual(projectUser1.scope.category, .projectUser)

                let projectUser2 = try runner.unwrap(snapshot.skills.first { $0.name == "local-notes" })
                try runner.expectEqual(projectUser2.scope.category, .projectUser)

                let projectGroup = try runner.unwrap(snapshot.skills.first { $0.name == "team-deploy" })
                try runner.expectEqual(projectGroup.scope.category, .projectGroup)
            }
        }

        await runner.test("TranscriptParsers extracts Cursor, Antigravity, Codex, and Claude invocations and deduplicates chunked reads") {
            try await withTempDirectory { temp in
                let nowISO = ISO8601DateFormatter().string(from: Date())

                // Cursor transcript with two chunked reads of the same skill + one distinct skill
                let cursorFile = temp.appendingPathComponent(".cursor/projects/Users-dev-proj/agent-transcripts/sess-1/sess-1.jsonl")
                let cursorLines = [
                    #"{"role":"assistant","timestamp":"\#(nowISO)","message":{"content":[{"type":"tool_use","name":"Read","input":{"path":"/Users/dev/.cursor/skills/find-skills/SKILL.md","limit":80}}]}}"#,
                    #"{"role":"assistant","timestamp":"\#(nowISO)","message":{"content":[{"type":"tool_use","name":"Read","input":{"path":"/Users/dev/.cursor/skills/find-skills/SKILL.md","offset":70}}]}}"#,
                    #"{"role":"assistant","timestamp":"\#(nowISO)","message":{"content":[{"type":"tool_use","name":"Read","input":{"path":"/Users/dev/.agents/skills/ardia/SKILL.md"}}]}}"#
                ].joined(separator: "\n")
                try writeFixtureFile(at: cursorFile, content: cursorLines)

                // Antigravity transcript with nested JSON quotes around Path
                let agFile = temp.appendingPathComponent(".gemini/antigravity/brain/conv-42/.system_generated/logs/transcript.jsonl")
                let agLine = #"{"step_index":3,"created_at":"\#(nowISO)","tool_calls":[{"name":"read_file","args":{"Path":"\"/Users/dev/.agents/skills/ardia/SKILL.md\""}}]}"#
                try writeFixtureFile(at: agFile, content: agLine)

                // Codex session: one real read + one cat > authoring write (ignored) + one developer prompt listing (ignored)
                let codexFile = temp.appendingPathComponent(".codex/sessions/2027/01/01/rollout-1.jsonl")
                let codexLines = [
                    #"{"timestamp":"\#(nowISO)","type":"session_meta","payload":{"cwd":"/Users/dev/work/demo"}}"#,
                    ####"{"timestamp":"\####(nowISO)","type":"response_item","payload":{"type":"message","role":"developer","content":"### Available skills\n- find-skills (/Users/dev/.agents/skills/find-skills/SKILL.md)"}}"####,
                    #"{"timestamp":"\#(nowISO)","type":"response_item","payload":{"type":"function_call","name":"exec_command","arguments":"{\"cmd\":\"cat > /Users/dev/work/demo/SKILL.md <<EOF\"}"}}"#,
                    #"{"timestamp":"\#(nowISO)","type":"response_item","payload":{"type":"function_call","name":"exec_command","arguments":"{\"cmd\":\"sed -n '1,40p' /Users/dev/.agents/skills/playwright/SKILL.md\"}"}}"#
                ].joined(separator: "\n")
                try writeFixtureFile(at: codexFile, content: codexLines)

                // Claude Code transcript with Skill tool and slash command
                let claudeFile = temp.appendingPathComponent(".claude/projects/demo/session-a.jsonl")
                let claudeLines = [
                    #"{"type":"assistant","timestamp":"\#(nowISO)","message":{"content":[{"type":"tool_use","name":"Skill","input":{"skill":"ardia"}}]}}"#,
                    #"{"type":"user","timestamp":"\#(nowISO)","message":{"content":"<command-name>/find-skills</command-name>"}}"#
                ].joined(separator: "\n")
                try writeFixtureFile(at: claudeFile, content: claudeLines)

                let cacheURL = temp.appendingPathComponent("cache/usage.json")
                let engine = UsageIndexEngine(configuration: UsageIndexConfiguration(
                    homeDirectory: temp,
                    cacheFileURL: cacheURL
                ))

                let firstRun = await engine.buildIndex(knownSkillNames: ["find-skills", "ardia", "playwright"])
                try runner.expectEqual(firstRun.filesParsed, 4)
                try runner.expectEqual(firstRun.cacheHits, 0)

                let ardia = try runner.unwrap(firstRun.statsBySkillKey["ardia"])
                try runner.expectEqual(ardia.totalInvocations, 3, "ardia should have 1 cursor + 1 antigravity + 1 claude")
                try runner.expectEqual(ardia.distinctSessions, 3)

                let findSkills = try runner.unwrap(firstRun.statsBySkillKey["find-skills"])
                try runner.expectEqual(findSkills.totalInvocations, 2, "chunked cursor reads deduplicated to 1 + 1 claude slash")

                let playwright = try runner.unwrap(firstRun.statsBySkillKey["playwright"])
                try runner.expectEqual(playwright.totalInvocations, 1, "codex read counted once")

                // Second run should hit cache for all 4 files
                let secondRun = await engine.buildIndex(knownSkillNames: ["find-skills", "ardia", "playwright"])
                try runner.expectEqual(secondRun.cacheHits, 4)
                try runner.expectEqual(secondRun.filesParsed, 0)
            }
        }

        await runner.test("SkillManager creates, toggles disable/enable, moves across all 3 scopes with git exclude sync, and protects read-only skills") {
            try await withTempDirectory { temp in
                let home = temp.appendingPathComponent("home")
                let repoDir = temp.appendingPathComponent("repo")
                try FileManager.default.createDirectory(at: repoDir.appendingPathComponent(".git/info"), withIntermediateDirectories: true)
                let project = ProjectReference(name: "repo", rootPath: repoDir.path, isGitRepository: true)
                let manager = SkillManager(homeDirectory: home)
                let scanner = SkillScanner()

                // 1. Create in 项目用户 (should write .git/info/exclude)
                let createdURL = try manager.createSkill(
                    name: "api-audit",
                    description: "Audits API schemas",
                    instructions: "Check every endpoint.",
                    disableModelInvocation: false,
                    destination: .projectUser(project: project, agent: .claude)
                )
                try runner.expect(FileManager.default.fileExists(atPath: createdURL.appendingPathComponent("SKILL.md").path))

                let scan1 = scanner.scan(configuration: ScanConfiguration(homeDirectory: home, systemRoots: [], projects: [project]))
                let created = try runner.unwrap(scan1.skills.first { $0.name == "api-audit" })
                try runner.expectEqual(created.scope.category, .projectUser, "created skill should scan as projectUser")

                // 2. Toggle disable -> enable
                let afterDisable = try manager.toggleLifecycle(created)
                try runner.expectEqual(afterDisable, .disabled)
                let scanDisabled = scanner.scan(configuration: ScanConfiguration(homeDirectory: home, systemRoots: [], projects: [project]))
                let disabledRec = try runner.unwrap(scanDisabled.skills.first { $0.name == "api-audit" })
                try runner.expectEqual(disabledRec.lifecycle, .disabled)

                let afterEnable = try manager.toggleLifecycle(disabledRec)
                try runner.expectEqual(afterEnable, .enabled)
                let scanEnabled = scanner.scan(configuration: ScanConfiguration(homeDirectory: home, systemRoots: [], projects: [project]))
                let enabledRec = try runner.unwrap(scanEnabled.skills.first { $0.name == "api-audit" })

                // 3. Promote 项目用户 -> 项目组 (removes git exclude in place!)
                _ = try manager.transferSkill(enabledRec, to: .projectGroup(project: project, agent: .claude), mode: .move)
                let scanGroup = scanner.scan(configuration: ScanConfiguration(homeDirectory: home, systemRoots: [], projects: [project]))
                let groupRec = try runner.unwrap(scanGroup.skills.first { $0.name == "api-audit" })
                try runner.expectEqual(groupRec.scope.category, .projectGroup, "promoted skill should now scan as projectGroup")

                // 4. Promote 项目组 -> 全体用户 (~/.agents/skills)
                let globalURL = try manager.transferSkill(groupRec, to: .allUsers(agent: .agents), mode: .move)
                try runner.expect(!FileManager.default.fileExists(atPath: createdURL.path), "old path removed after move")
                try runner.expect(FileManager.default.fileExists(atPath: globalURL.appendingPathComponent("SKILL.md").path))
                let scanGlobal = scanner.scan(configuration: ScanConfiguration(homeDirectory: home, systemRoots: [], projects: [project]))
                let globalRec = try runner.unwrap(scanGlobal.skills.first { $0.name == "api-audit" })
                try runner.expectEqual(globalRec.scope.category, .allUsers)

                // 5. Reject invalid name
                try runner.expectThrows(SkillManagementError.invalidSkillName("Bad Name!")) {
                    try manager.createSkill(
                        name: "Bad Name!",
                        description: "bad",
                        instructions: "",
                        disableModelInvocation: false,
                        destination: .allUsers(agent: .agents)
                    )
                }

                // 6. Reject deleting read-only system skill
                let readOnlyRec = SkillRecord(
                    name: "sys",
                    folderName: "sys",
                    description: "sys",
                    scope: .allUsers(.builtInSystem),
                    agent: .cursor,
                    lifecycle: .enabled,
                    mutability: .readOnlySystem(reason: "locked"),
                    skillDirectory: SkillPath(temp.appendingPathComponent("sys").path),
                    definitionFile: SkillPath(temp.appendingPathComponent("sys/SKILL.md").path),
                    resolvedCanonicalDirectory: temp.appendingPathComponent("sys").path,
                    frontmatter: SkillFrontmatter(),
                    fileCount: 1,
                    totalBytes: 10,
                    modifiedAt: nil
                )
                try runner.expectThrows(SkillManagementError.readOnlyProtected("locked")) {
                    try manager.deleteSkill(readOnlyRec)
                }

                // 7. Deleting a symlink removes only the symlink, preserving target folder
                let symlinkURL = home.appendingPathComponent(".claude/skills/api-audit")
                try FileManager.default.createDirectory(at: symlinkURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                try FileManager.default.createSymbolicLink(at: symlinkURL, withDestinationURL: globalURL)
                let scanWithLink = scanner.scan(configuration: ScanConfiguration(homeDirectory: home, systemRoots: [], projects: [project]))
                let linkRec = try runner.unwrap(scanWithLink.skills.first { $0.mutability.isSymlink })
                _ = try manager.deleteSkill(linkRec)
                try runner.expect(!FileManager.default.fileExists(atPath: symlinkURL.path), "symlink should be removed")
                try runner.expect(FileManager.default.fileExists(atPath: globalURL.appendingPathComponent("SKILL.md").path), "target folder must remain intact")
            }
        }

        runner.finish()
    }
}

private extension TestRunner {
    func unwrap<T>(_ optional: T?, _ message: String = "Unexpected nil", file: String = #file, line: Int = #line) throws -> T {
        guard let value = optional else {
            throw TestFailure(message: message, file: file, line: line)
        }
        return value
    }
}
