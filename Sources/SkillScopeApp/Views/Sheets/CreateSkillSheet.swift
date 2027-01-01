import SwiftUI
import AppKit
import SkillScopeCore

private enum CreateMode: String, CaseIterable, Identifiable {
    case template = "从模板新建"
    case importFolder = "导入已有目录"
    var id: String { rawValue }
}

struct CreateSkillSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    @State private var mode: CreateMode = .template
    @State private var name: String = ""
    @State private var description: String = ""
    @State private var instructions: String = ""
    @State private var disableModelInvocation: Bool = false
    @State private var selectedScope: ScopeCategory = .allUsers
    @State private var selectedAgent: SkillAgent = .agents
    @State private var selectedProjectPath: String = ""
    @State private var importedFolderURL: URL?
    @State private var errorMessage: String?

    private var supportedAgents: [SkillAgent] {
        [.agents, .claude, .cursor, .codex, .antigravity, .opencode]
    }

    private var selectedProject: ProjectReference? {
        store.inventory.projects.first { $0.rootPath == selectedProjectPath } ?? store.inventory.projects.first
    }

    private var destination: ScopeDestination? {
        switch selectedScope {
        case .allUsers:
            return .allUsers(agent: selectedAgent)
        case .projectUser:
            guard let project = selectedProject else { return nil }
            return .projectUser(project: project, agent: selectedAgent)
        case .projectGroup:
            guard let project = selectedProject else { return nil }
            return .projectGroup(project: project, agent: selectedAgent)
        }
    }

    private var previewPath: String {
        let folderName = mode == .template
            ? (name.isEmpty ? "<skill-name>" : name)
            : (importedFolderURL?.lastPathComponent ?? "<folder>")
        guard let destination else { return "请先选择或添加项目目录" }
        return SkillPath(destination.targetDirectory(skillFolderName: folderName).path).displayPath
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("新增技能")
                    .font(.system(size: 17, weight: .bold))
                Spacer()
                Picker("", selection: $mode) {
                    ForEach(CreateMode.allCases) { m in
                        Text(m.rawValue).tag(m)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 220)
            }

            Divider()

            Form {
                Picker("目标作用范围", selection: $selectedScope) {
                    ForEach(ScopeCategory.allCases) { cat in
                        Text("\(cat.title)（\(cat.subtitle)）").tag(cat)
                    }
                }

                if selectedScope != .allUsers {
                    HStack {
                        Picker("目标项目", selection: $selectedProjectPath) {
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

                Picker("目标工具目录", selection: $selectedAgent) {
                    ForEach(supportedAgents) { agent in
                        Text(agent.displayName).tag(agent)
                    }
                }

                if mode == .template {
                    TextField("技能名称 (kebab-case)", text: $name, prompt: Text("例如：release-notes"))
                    TextField("简介描述", text: $description, prompt: Text("说明该技能做什么、何时触发"))
                    Toggle("仅手动斜杠调用 (disable-model-invocation)", isOn: $disableModelInvocation)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("指令正文（可选）")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                        TextEditor(text: $instructions)
                            .font(.system(size: 12, design: .monospaced))
                            .frame(height: 96)
                            .overlay(
                                RoundedRectangle(cornerRadius: 6)
                                    .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
                            )
                    }
                } else {
                    HStack {
                        Text(importedFolderURL.map { SkillPath($0.path).displayPath } ?? "尚未选择含 SKILL.md 的目录")
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(importedFolderURL == nil ? .secondary : .primary)
                            .lineLimit(1)
                        Spacer()
                        Button("选择文件夹…") {
                            chooseImportFolder()
                        }
                    }
                }
            }
            .formStyle(.grouped)

            VStack(alignment: .leading, spacing: 4) {
                Text("安装路径预览")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text(previewPath)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(.primary)
                if selectedScope == .projectUser, selectedProject?.isGitRepository == true {
                    Text("将自动写入项目 .git/info/exclude，保证仅当前开发者本地可见，不会污染 git 状态。")
                        .font(.system(size: 11))
                        .foregroundStyle(.orange)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))

            if let errorMessage {
                Text(errorMessage)
                    .font(.system(size: 12))
                    .foregroundStyle(.red)
            }

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(mode == .template ? "创建技能" : "导入技能") {
                    submit()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!canSubmit)
            }
        }
        .padding(20)
        .frame(width: 540)
        .onAppear {
            if selectedProjectPath.isEmpty, let first = store.inventory.projects.first {
                selectedProjectPath = first.rootPath
            }
        }
    }

    private var canSubmit: Bool {
        guard destination != nil else { return false }
        if mode == .template {
            return SkillManager.isValidSkillName(name)
        }
        return importedFolderURL != nil
    }

    private func chooseImportFolder() {
        let panel = NSOpenPanel()
        panel.title = "选择包含 SKILL.md 的技能文件夹"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            importedFolderURL = url
            errorMessage = nil
        }
    }

    private func submit() {
        guard let destination else {
            errorMessage = "请先选择一个目标项目目录。"
            return
        }
        let err: String?
        if mode == .template {
            err = store.createSkill(
                name: name,
                description: description,
                instructions: instructions,
                disableModelInvocation: disableModelInvocation,
                destination: destination
            )
        } else if let url = importedFolderURL {
            err = store.importSkill(from: url, destination: destination)
        } else {
            err = "请先选择技能文件夹。"
        }

        if let err {
            errorMessage = err
        } else {
            dismiss()
        }
    }
}
