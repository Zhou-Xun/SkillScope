import Foundation
import SkillScopeCore

@main
struct SkillScopeCLI {
    static func main() async {
        let options: SkillQueryOptions
        do {
            options = try SkillQueryOptions.parse(arguments: Array(CommandLine.arguments.dropFirst()))
        } catch {
            writeStandardError("Error: \(error.localizedDescription)\nRun 'skillscope --help' for usage.\n")
            exit(2)
        }

        if options.showHelp {
            print(SkillQueryOptions.helpText)
            exit(0)
        }

        let registry = ProjectRegistry()
        var projects = registry.loadProjects(includeAutoDiscovered: true)
        for rawPath in options.extraProjectPaths {
            let expanded = (rawPath as NSString).expandingTildeInPath
            let standardized = URL(fileURLWithPath: expanded).standardizedFileURL.path
            if !projects.contains(where: { $0.rootPath == standardized }) {
                let isGit = GitIgnoreChecker.resolveGitDirectory(projectRoot: standardized) != nil
                projects.append(ProjectReference(
                    name: URL(fileURLWithPath: standardized).lastPathComponent,
                    rootPath: standardized,
                    isGitRepository: isGit
                ))
            }
        }

        let inventory = SkillScanner().scan(configuration: ScanConfiguration(projects: projects))

        let usage: UsageIndexSnapshot?
        if options.requiresUsageScan {
            let knownNames = Set(inventory.skills.map(\.normalizedKey))
            usage = await UsageIndexEngine().buildIndex(knownSkillNames: knownNames)
        } else {
            usage = nil
        }

        let result = SkillQueryEngine.execute(
            inventory: inventory,
            usage: usage,
            options: options
        )

        if options.outputJSON {
            do {
                let data = try SkillQueryEngine.encodeJSON(result)
                FileHandle.standardOutput.write(data)
                FileHandle.standardOutput.write(Data([0x0A]))
            } catch {
                writeStandardError("Error: Failed to encode JSON: \(error.localizedDescription)\n")
                exit(1)
            }
        } else {
            print(SkillQueryEngine.renderHumanText(result))
        }
    }

    private static func writeStandardError(_ text: String) {
        if let data = text.data(using: .utf8) {
            FileHandle.standardError.write(data)
        }
    }
}
