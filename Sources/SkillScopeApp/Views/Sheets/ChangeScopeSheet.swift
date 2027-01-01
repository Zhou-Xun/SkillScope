import SwiftUI
import SkillScopeCore

struct ChangeScopeSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    let records: [SkillRecord]

    @State private var targetScope: ScopeCategory = .allUsers
    @State private var targetAgent: SkillAgent = .agents
    @State private var targetProjectPath: String = ""
    @State private var transferMode: TransferMode = .move

    private var supportedAgents: [SkillAgent] {
        [.agents, .claude, .cursor, .codex, .antigravity, .opencode]
    }

    private var selectedProject: ProjectReference? {
        store.inventory.projects.first { $0.rootPath == targetProjectPath } ?? store.inventory.projects.first
    }

    private var destination: ScopeDestination? {
        switch targetScope {
        case .allUsers:
            return .allUsers(agent: targetAgent)
        case .projectUser:
            guard let proj = selectedProject else { return nil }
            return .projectUser(project: proj, agent: targetAgent)
        case .projectGroup:
            guard let proj = selectedProject else { return nil }
            return .projectGroup(project: proj, agent: targetAgent)
        }
    }

    private var hasNonMovable: Bool {
        records.contains { !$0.mutability.canMoveScope }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(records.count == 1 ? "切换作用域：\(records[0].name)" : "批量切换作用域（\(records.count) 个技能）")
                .font(.system(size: 16.5, weight: .bold))

            Form {
                Picker("操作方式", selection: $transferMode) {
                    ForEach(TransferMode.allCases) { m in
                        Text(m.label).tag(m)
                    }
                }
                .pickerStyle(.segmented)

                Picker("目标作用范围", selection: $targetScope) {
                    ForEach(ScopeCategory.allCases) { scope in
                        Text("\(scope.title) — \(scope.subtitle)").tag(scope)
                    }
                }

                if targetScope != .allUsers {
                    HStack {
                        Picker("目标项目", selection: $targetProjectPath) {
                            ForEach(store.inventory.projects) { project in
                                Text(project.name).tag(project.rootPath)
                            }
                        }
                        Button("添加项目…") {
                            store.promptAndAddProject()
                        }
                        .controlSize(.small)
                    }
                }

                Picker("目标工具目录", selection: $targetAgent) {
                    ForEach(supportedAgents) { agent in
                        Text(agent.displayName).tag(agent)
                    }
                }
            }
            .formStyle(.grouped)

            if transferMode == .move && hasNonMovable {
                Text("包含只读或软链接技能：建议改用「复制到目标范围」以保留原始文件。")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.orange)
            }

            if let destination, let first = records.first {
                VStack(alignment: .leading, spacing: 4) {
                    Text("目标路径预览")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Text(SkillPath(destination.targetDirectory(skillFolderName: first.folderName).path).displayPath)
                        .font(.system(size: 11.5, design: .monospaced))
                    if targetScope == .projectUser, selectedProject?.isGitRepository == true {
                        Text("自动更新 .git/info/exclude，隔离为当前开发者本地技能。")
                            .font(.system(size: 11))
                            .foregroundStyle(.orange)
                    } else if targetScope == .projectGroup, selectedProject?.isGitRepository == true {
                        Text("自动移出 .git/info/exclude，使其可提交给项目组共享。")
                            .font(.system(size: 11))
                            .foregroundStyle(.teal)
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
            }

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("确认执行") {
                    guard let destination else { return }
                    let ok = store.performScopeTransfer(records: records, destination: destination, mode: transferMode)
                    if ok {
                        dismiss()
                    }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(destination == nil || (transferMode == .move && hasNonMovable))
            }
        }
        .padding(20)
        .frame(width: 520)
        .onAppear {
            if let first = records.first {
                targetScope = first.scope.category
                if supportedAgents.contains(first.agent) {
                    targetAgent = first.agent
                }
                if let p = first.scope.project {
                    targetProjectPath = p.rootPath
                } else if let firstProj = store.inventory.projects.first {
                    targetProjectPath = firstProj.rootPath
                }
                if !first.mutability.canMoveScope {
                    transferMode = .copy
                }
            }
        }
    }
}
