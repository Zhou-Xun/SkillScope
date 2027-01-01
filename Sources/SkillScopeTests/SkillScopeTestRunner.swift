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

        await runner.test("TranscriptParsers expands $HOME, resolves Codex cwd relative paths, rejects malformed tokens, and preserves pathless hits") {
            try await withTempDirectory { temp in
                let homeDir = temp.appendingPathComponent("fakehome")
                let ardiaDir = homeDir.appendingPathComponent(".agents/skills/ardia")
                let workRepo = temp.appendingPathComponent("work/repo")
                let localSkillDir = workRepo.appendingPathComponent("skills/deploy-check")
                try writeFixtureFile(at: ardiaDir.appendingPathComponent("SKILL.md"), content: "---\nname: ardia\n---\n")
                try writeFixtureFile(at: localSkillDir.appendingPathComponent("SKILL.md"), content: "---\nname: deploy-check\n---\n")

                // Direct path normalization checks
                let expandedHome = TranscriptParsers.extractSkillFromPath(
                    "$HOME/.agents/skills/ardia/SKILL.md",
                    relativeTo: nil,
                    homeDirectory: homeDir.path
                )
                try runner.expectEqual(expandedHome?.skillName, "ardia")
                try runner.expectEqual(expandedHome?.canonicalDir, ardiaDir.resolvingSymlinksInPath().standardizedFileURL.path)

                let strippedPrefix = TranscriptParsers.extractSkillFromPath(
                    "§~/.agents/skills/ardia/SKILL.md",
                    relativeTo: nil,
                    homeDirectory: homeDir.path
                )
                try runner.expectEqual(strippedPrefix?.skillName, "ardia")

                let resolvedRel = TranscriptParsers.extractSkillFromPath(
                    "skills/deploy-check/SKILL.md",
                    relativeTo: workRepo.path,
                    homeDirectory: homeDir.path
                )
                try runner.expectEqual(resolvedRel?.skillName, "deploy-check")
                try runner.expectEqual(resolvedRel?.canonicalDir, localSkillDir.resolvingSymlinksInPath().standardizedFileURL.path)

                // Reject malformed/glob fragments
                try runner.expect(TranscriptParsers.extractSkillFromPath("skills/drafts/*/SKILL.md", relativeTo: workRepo.path) == nil)
                try runner.expect(TranscriptParsers.extractSkillFromPath("spreadsheets}/SKILL.md", relativeTo: workRepo.path) == nil)
                try runner.expect(TranscriptParsers.extractSkillFromPath("$S/SKILL.md", relativeTo: workRepo.path) == nil)

                // Verify pathless slash/tool hits merge cleanly alongside direct path hits
                let now = Date()
                let evPath = UsageEvent(skillName: "ardia", skillPath: ardiaDir.path, source: .codex, matchKind: .definitionRead, sessionId: "s1", projectHint: nil, timestamp: now)
                let evSlash = UsageEvent(skillName: "ardia", skillPath: nil, source: .claude, matchKind: .toolInvocation, sessionId: "s2", projectHint: nil, timestamp: now)
                let agg = UsageIndexEngine.aggregate(events: [evPath, evSlash], now: now)
                let snap = UsageIndexSnapshot(
                    statsBySkillKey: agg.byKey,
                    statsByCanonicalPath: agg.byPath,
                    pathlessStatsBySkillKey: agg.pathlessByKey,
                    totalFilesScanned: 1,
                    cacheHits: 0,
                    filesParsed: 1,
                    totalEvents: 2,
                    scanDurationMs: 1,
                    indexedAt: now
                )
                let ardiaRec = SkillRecord(
                    name: "ardia", folderName: "ardia", description: "", scope: .allUsers(.currentUserGlobal),
                    agent: .agents, lifecycle: .enabled, mutability: .mutable,
                    skillDirectory: SkillPath(ardiaDir.path), definitionFile: SkillPath(ardiaDir.appendingPathComponent("SKILL.md").path),
                    resolvedCanonicalDirectory: ardiaDir.path, frontmatter: SkillFrontmatter(), fileCount: 1, totalBytes: 10, modifiedAt: now
                )
                let otherCopyRec = SkillRecord(
                    name: "ardia", folderName: "ardia", description: "", scope: .allUsers(.currentUserGlobal),
                    agent: .claude, lifecycle: .enabled, mutability: .mutable,
                    skillDirectory: SkillPath(temp.appendingPathComponent("other/ardia").path),
                    definitionFile: SkillPath(temp.appendingPathComponent("other/ardia/SKILL.md").path),
                    resolvedCanonicalDirectory: temp.appendingPathComponent("other/ardia").path,
                    frontmatter: SkillFrontmatter(), fileCount: 1, totalBytes: 10, modifiedAt: now
                )
                try runner.expectEqual(snap.stats(for: ardiaRec).totalInvocations, 2, "canonical copy should include both direct path hit and pathless slash hit")
                try runner.expectEqual(snap.stats(for: otherCopyRec).totalInvocations, 1, "copy without path hits still reflects pathless invocation only, not other copy's path hit")
            }
        }

        await runner.test("GitIgnoreChecker supports worktree .git files, ! negation rules, and clean exclude removal") {
            try await withTempDirectory { temp in
                let commonGit = temp.appendingPathComponent("main-repo/.git")
                let wtGitDir = commonGit.appendingPathComponent("worktrees/wt1")
                let wtRoot = temp.appendingPathComponent("wt1")
                try FileManager.default.createDirectory(at: commonGit.appendingPathComponent("info"), withIntermediateDirectories: true)
                try writeFixtureFile(at: wtGitDir.appendingPathComponent("commondir"), content: "../..\n")
                try writeFixtureFile(at: wtRoot.appendingPathComponent(".git"), content: "gitdir: \(wtGitDir.path)\n")
                try writeFixtureFile(at: wtRoot.appendingPathComponent(".gitignore"), content: """
                .claude/skills/*
                !.claude/skills/team-shared
                """)

                try GitIgnoreChecker.ensureGitExclude(projectRoot: wtRoot.path, relativePath: ".claude/skills/my-local")
                let checker = GitIgnoreChecker(projectRoot: wtRoot.path)
                try runner.expect(checker.isExcluded(relativePath: ".claude/skills/my-local"), "worktree commondir info/exclude should apply")
                try runner.expect(!checker.isExcluded(relativePath: ".claude/skills/team-shared"), "! negation should un-ignore team skill")

                try GitIgnoreChecker.removeGitExclude(projectRoot: wtRoot.path, relativePath: ".claude/skills/my-local")
                let excludeContent = try String(contentsOf: commonGit.appendingPathComponent("info/exclude"), encoding: .utf8)
                try runner.expect(!excludeContent.contains("my-local"), "entry removed cleanly")
                try runner.expect(!excludeContent.contains("Added by SkillScope"), "paired comment removed cleanly")
            }
        }

        await runner.test("ProjectRegistry remembers removed auto-discovered projects and scans Codex plugin caches") {
            try await withTempDirectory { temp in
                let home = temp.appendingPathComponent("home")
                let activeProj = temp.appendingPathComponent("projects/demo-app")
                try FileManager.default.createDirectory(at: activeProj, withIntermediateDirectories: true)
                try writeFixtureFile(
                    at: home.appendingPathComponent(".codex/sessions/2027/01/01/rollout-1.jsonl"),
                    content: #"{"type":"session_meta","payload":{"cwd":"\#(activeProj.path)"}}"# + "\n"
                )
                try writeFixtureFile(
                    at: home.appendingPathComponent(".codex/plugins/cache/openai/gdrive/1.0/skills/google-drive/SKILL.md"),
                    content: "---\nname: google-drive\ndescription: Drive helper\n---\n"
                )

                let registry = ProjectRegistry(
                    storageURL: temp.appendingPathComponent("projects.json"),
                    homeDirectory: home
                )
                let initial = registry.loadProjects(includeAutoDiscovered: true)
                try runner.expectEqual(initial.count, 1, "should auto-discover Codex project")

                let afterRemove = try registry.removeProject(path: activeProj.path)
                try runner.expectEqual(afterRemove.count, 0, "removed auto-discovered project must stay excluded")

                let afterReadd = try registry.addProject(path: activeProj.path)
                try runner.expectEqual(afterReadd.count, 1, "re-adding project clears exclusion")

                let scan = SkillScanner().scan(configuration: ScanConfiguration(homeDirectory: home, systemRoots: [], projects: []))
                try runner.expect(scan.skills.contains { $0.name == "google-drive" && $0.agent == .codex }, "should scan ~/.codex/plugins/cache")
            }
        }

        await runner.test("SkillQueryOptions parses flags, repeatable/comma scopes, projects, help, and rejects write verbs") {
            let defaults = try SkillQueryOptions.parse(arguments: [])
            try runner.expectEqual(defaults, SkillQueryOptions())
            try runner.expectEqual(defaults.requiresUsageScan, false)

            let full = try SkillQueryOptions.parse(arguments: [
                "--json",
                "--scope", "projectUser,projectGroup",
                "--scope", "allUsers",
                "--unused",
                "--duplicates",
                "--no-builtin",
                "--project", "/tmp/repo-a",
                "--project=/tmp/repo-b"
            ])
            try runner.expectEqual(full.outputJSON, true)
            try runner.expectEqual(full.includeUsage, false)
            try runner.expectEqual(full.unusedOnly, true)
            try runner.expectEqual(full.requiresUsageScan, true)
            try runner.expectEqual(full.duplicatesOnly, true)
            try runner.expectEqual(full.excludeBuiltIn, true)
            try runner.expectEqual(full.scopes, [.projectUser, .projectGroup, .allUsers])
            try runner.expectEqual(full.extraProjectPaths, ["/tmp/repo-a", "/tmp/repo-b"])

            let equalsScope = try SkillQueryOptions.parse(arguments: ["--scope=projectUser,allUsers", "--usage"])
            try runner.expectEqual(equalsScope.scopes, [.projectUser, .allUsers])
            try runner.expectEqual(equalsScope.requiresUsageScan, true)

            let shortHelp = try SkillQueryOptions.parse(arguments: ["-h"])
            try runner.expectEqual(shortHelp.showHelp, true)
            let longHelp = try SkillQueryOptions.parse(arguments: ["--help"])
            try runner.expectEqual(longHelp.showHelp, true)

            try runner.expectThrows(SkillQueryParseError.invalidScope("invalid")) {
                _ = try SkillQueryOptions.parse(arguments: ["--scope", "invalid"])
            }
            try runner.expectThrows(SkillQueryParseError.invalidScope("")) {
                _ = try SkillQueryOptions.parse(arguments: ["--scope", "projectUser,"])
            }
            try runner.expectThrows(SkillQueryParseError.missingValue("--scope")) {
                _ = try SkillQueryOptions.parse(arguments: ["--scope"])
            }
            try runner.expectThrows(SkillQueryParseError.missingValue("--scope")) {
                _ = try SkillQueryOptions.parse(arguments: ["--scope", "--json"])
            }
            try runner.expectThrows(SkillQueryParseError.missingValue("--project")) {
                _ = try SkillQueryOptions.parse(arguments: ["--project"])
            }
            try runner.expectThrows(SkillQueryParseError.unknownArgument("--unknown-flag")) {
                _ = try SkillQueryOptions.parse(arguments: ["--unknown-flag"])
            }

            let blockedVerbs = [
                "delete", "trash", "remove", "move", "transfer",
                "disable", "enable", "create", "import", "edit", "DELETE"
            ]
            for verb in blockedVerbs {
                try runner.expectThrows(SkillQueryParseError.readOnlyUnsupported(verb)) {
                    _ = try SkillQueryOptions.parse(arguments: [verb, "some-skill"])
                }
            }
            let readOnlyMessage = SkillQueryParseError.readOnlyUnsupported("delete").errorDescription ?? ""
            try runner.expect(readOnlyMessage.lowercased().contains("read-only"))
        }

        await runner.test("SkillQueryEngine filters scopes, detects symlink vs redundant duplicates, combines --duplicates --unused, and round-trips JSON") {
            let fixedNow = Date(timeIntervalSince1970: 1_767_225_600)
            let project = ProjectReference(name: "demo-repo", rootPath: "/workspace/demo-repo", isGitRepository: true)

            func makeSkill(
                name: String,
                scope: SkillScope,
                agent: SkillAgent,
                mutability: MutabilityPolicy = .mutable,
                path: String,
                canonical: String? = nil,
                lifecycle: SkillLifecycle = .enabled
            ) -> SkillRecord {
                SkillRecord(
                    name: name,
                    folderName: name,
                    description: "\(name) description",
                    scope: scope,
                    agent: agent,
                    lifecycle: lifecycle,
                    mutability: mutability,
                    skillDirectory: SkillPath(path),
                    definitionFile: SkillPath("\(path)/SKILL.md"),
                    resolvedCanonicalDirectory: canonical ?? path,
                    frontmatter: SkillFrontmatter(name: name, description: "\(name) description"),
                    fileCount: 2,
                    totalBytes: 512,
                    modifiedAt: fixedNow
                )
            }

            let linkOrigin = makeSkill(
                name: "shared-link",
                scope: .allUsers(.currentUserGlobal),
                agent: .agents,
                path: "/home/dev/.agents/skills/shared-link"
            )
            let linkAlias = makeSkill(
                name: "shared-link",
                scope: .allUsers(.currentUserGlobal),
                agent: .claude,
                mutability: .symlink(targetPath: "/home/dev/.agents/skills/shared-link"),
                path: "/home/dev/.claude/skills/shared-link",
                canonical: "/home/dev/.agents/skills/shared-link"
            )
            let copyActive = makeSkill(
                name: "dup-copy",
                scope: .allUsers(.currentUserGlobal),
                agent: .codex,
                path: "/home/dev/.codex/skills/dup-copy"
            )
            let copyUnused = makeSkill(
                name: "dup-copy",
                scope: .allUsers(.currentUserGlobal),
                agent: .cursor,
                path: "/home/dev/.cursor/skills/dup-copy"
            )
            let builtin = makeSkill(
                name: "sys-builtin",
                scope: .allUsers(.builtInSystem),
                agent: .cursor,
                mutability: .readOnlySystem(reason: "built-in"),
                path: "/home/dev/.cursor/skills-cursor/sys-builtin"
            )
            let projUser = makeSkill(
                name: "local-helper",
                scope: .projectUser(project),
                agent: .claude,
                path: "/workspace/demo-repo/.claude/skills.local/local-helper"
            )
            let projGroup = makeSkill(
                name: "team-lint",
                scope: .projectGroup(project),
                agent: .claude,
                path: "/workspace/demo-repo/.claude/skills/team-lint"
            )

            let inventory = SkillInventorySnapshot(
                skills: [linkOrigin, linkAlias, copyActive, copyUnused, builtin, projUser, projGroup],
                projects: [project],
                scannedAt: fixedNow,
                scanDurationMs: 12
            )

            let events = [
                UsageEvent(
                    skillName: "shared-link",
                    skillPath: linkOrigin.resolvedCanonicalDirectory,
                    source: .claude,
                    matchKind: .definitionRead,
                    sessionId: "s1",
                    projectHint: nil,
                    timestamp: fixedNow
                ),
                UsageEvent(
                    skillName: "dup-copy",
                    skillPath: copyActive.resolvedCanonicalDirectory,
                    source: .codex,
                    matchKind: .definitionRead,
                    sessionId: "s2",
                    projectHint: nil,
                    timestamp: fixedNow
                ),
                UsageEvent(
                    skillName: "dup-copy",
                    skillPath: copyActive.resolvedCanonicalDirectory,
                    source: .cursor,
                    matchKind: .definitionRead,
                    sessionId: "s3",
                    projectHint: nil,
                    timestamp: fixedNow
                ),
                UsageEvent(
                    skillName: "team-lint",
                    skillPath: projGroup.resolvedCanonicalDirectory,
                    source: .claude,
                    matchKind: .definitionRead,
                    sessionId: "s4",
                    projectHint: nil,
                    timestamp: fixedNow
                )
            ]
            let agg = UsageIndexEngine.aggregate(events: events, now: fixedNow)
            let usage = UsageIndexSnapshot(
                statsBySkillKey: agg.byKey,
                statsByCanonicalPath: agg.byPath,
                pathlessStatsBySkillKey: agg.pathlessByKey,
                totalFilesScanned: 4,
                cacheHits: 2,
                filesParsed: 2,
                totalEvents: events.count,
                scanDurationMs: 8,
                indexedAt: fixedNow
            )

            let projectUserOnly = SkillQueryEngine.execute(
                inventory: inventory,
                usage: nil,
                options: SkillQueryOptions(scopes: [.projectUser]),
                generatedAt: fixedNow
            )
            try runner.expectEqual(projectUserOnly.skills.map(\.name), ["local-helper"])
            try runner.expectEqual(projectUserOnly.summary.byScope["projectUser"], 1)
            try runner.expectEqual(projectUserOnly.summary.byScope["projectGroup"], 0)
            try runner.expectEqual(projectUserOnly.summary.byScope["allUsers"], 0)
            try runner.expectEqual(projectUserOnly.filters.scopes, [.projectUser])

            let projectGroupOnly = SkillQueryEngine.execute(
                inventory: inventory,
                usage: nil,
                options: SkillQueryOptions(scopes: [.projectGroup]),
                generatedAt: fixedNow
            )
            try runner.expectEqual(projectGroupOnly.skills.map(\.name), ["team-lint"])

            let noBuiltInAllUsers = SkillQueryEngine.execute(
                inventory: inventory,
                usage: nil,
                options: SkillQueryOptions(scopes: [.allUsers], excludeBuiltIn: true),
                generatedAt: fixedNow
            )
            try runner.expect(!noBuiltInAllUsers.skills.contains { $0.name == "sys-builtin" })
            try runner.expectEqual(noBuiltInAllUsers.skills.count, 4)

            let unusedResult = SkillQueryEngine.execute(
                inventory: inventory,
                usage: usage,
                options: SkillQueryOptions(unusedOnly: true),
                generatedAt: fixedNow
            )
            try runner.expectEqual(Set(unusedResult.skills.map(\.path)), Set([
                copyUnused.skillDirectory.rawPath,
                builtin.skillDirectory.rawPath,
                projUser.skillDirectory.rawPath
            ]))
            for item in unusedResult.skills {
                let itemUsage = try runner.unwrap(item.usage)
                try runner.expectEqual(itemUsage.totalInvocations, 0)
                try runner.expectEqual(itemUsage.tier, .unused)
            }

            let duplicatesResult = SkillQueryEngine.execute(
                inventory: inventory,
                usage: usage,
                options: SkillQueryOptions(duplicatesOnly: true),
                generatedAt: fixedNow
            )
            try runner.expectEqual(duplicatesResult.summary.duplicateGroupCount, 2)
            try runner.expectEqual(duplicatesResult.summary.redundantCopyGroupCount, 1)
            try runner.expectEqual(duplicatesResult.skills.count, 4)

            let dupCopyGroup = try runner.unwrap(duplicatesResult.duplicates.first { $0.skillKey == "dup-copy" })
            try runner.expectEqual(dupCopyGroup.installationCount, 2)
            try runner.expectEqual(dupCopyGroup.distinctCanonicalTargets, 2)
            try runner.expectEqual(dupCopyGroup.hasRedundantCopies, true)
            try runner.expectEqual(dupCopyGroup.installations.first?.path, copyActive.skillDirectory.rawPath)
            try runner.expectEqual(dupCopyGroup.installations.first?.usage?.totalInvocations, 2)
            try runner.expectEqual(dupCopyGroup.installations.last?.path, copyUnused.skillDirectory.rawPath)
            try runner.expectEqual(dupCopyGroup.installations.last?.usage?.totalInvocations, 0)

            let sharedLinkGroup = try runner.unwrap(duplicatesResult.duplicates.first { $0.skillKey == "shared-link" })
            try runner.expectEqual(sharedLinkGroup.installationCount, 2)
            try runner.expectEqual(sharedLinkGroup.distinctCanonicalTargets, 1)
            try runner.expectEqual(sharedLinkGroup.hasRedundantCopies, false)
            let aliasItem = try runner.unwrap(sharedLinkGroup.installations.first { $0.path == linkAlias.skillDirectory.rawPath })
            try runner.expectEqual(aliasItem.mutability, "symlink")
            try runner.expectEqual(aliasItem.symlinkTarget, linkOrigin.skillDirectory.rawPath)

            let combinedDupUnused = SkillQueryEngine.execute(
                inventory: inventory,
                usage: usage,
                options: SkillQueryOptions(unusedOnly: true, duplicatesOnly: true),
                generatedAt: fixedNow
            )
            try runner.expectEqual(combinedDupUnused.skills.map(\.path), [copyUnused.skillDirectory.rawPath])
            try runner.expectEqual(combinedDupUnused.duplicates.count, 1)
            let combinedGroup = try runner.unwrap(combinedDupUnused.duplicates.first)
            try runner.expectEqual(combinedGroup.skillKey, "dup-copy")
            try runner.expectEqual(combinedGroup.installations.count, 2)
            try runner.expectEqual(combinedGroup.installations[0].path, copyActive.skillDirectory.rawPath)
            try runner.expectEqual(combinedGroup.installations[0].usage?.totalInvocations, 2)
            try runner.expectEqual(combinedGroup.installations[1].path, copyUnused.skillDirectory.rawPath)
            try runner.expectEqual(combinedGroup.installations[1].usage?.totalInvocations, 0)

            let jsonData = try SkillQueryEngine.encodeJSON(combinedDupUnused)
            let jsonString = try runner.unwrap(String(data: jsonData, encoding: .utf8))
            try runner.expect(jsonString.contains("/home/dev/.cursor/skills/dup-copy"), "JSON paths should not escape forward slashes")
            try runner.expect(!jsonString.contains("\\/home\\/dev"))

            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let decoded = try decoder.decode(SkillQueryResult.self, from: jsonData)
            try runner.expectEqual(decoded.schemaVersion, 1)
            try runner.expectEqual(decoded.readOnly, true)
            try runner.expectEqual(decoded, combinedDupUnused)

            let rendered = SkillQueryEngine.renderHumanText(combinedDupUnused)
            try runner.expect(rendered.contains("SkillScope (read-only)"))
            try runner.expect(rendered.contains("dup-copy"))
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
