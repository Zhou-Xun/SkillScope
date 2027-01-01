import SwiftUI
import Charts
import SkillScopeCore

private enum DetailTab: String, CaseIterable, Identifiable {
    case overview = "概览与频率"
    case source = "SKILL.md"
    case files = "目录文件"

    var id: String { rawValue }
}

struct SkillDetailView: View {
    @EnvironmentObject private var store: AppStore
    let skill: SkillRecord

    @State private var selectedTab: DetailTab = .overview
    @State private var markdownText: String = ""
    @State private var originalMarkdown: String = ""
    @State private var directoryFiles: [(relativePath: String, size: Int64)] = []

    private var stats: SkillUsageStats {
        store.stats(for: skill)
    }

    private var combined: SkillUsageStats {
        store.combinedStats(for: skill)
    }

    private var isMarkdownDirty: Bool {
        markdownText != originalMarkdown
    }

    var body: some View {
        VStack(spacing: 0) {
            headerSection

            Divider()

            HStack {
                Picker("", selection: $selectedTab) {
                    ForEach(DetailTab.allCases) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 320)

                Spacer()

                if selectedTab == .source && !skill.mutability.isReadOnly {
                    if isMarkdownDirty {
                        Button("放弃修改") {
                            markdownText = originalMarkdown
                        }
                        .controlSize(.small)
                    }
                    Button("保存 SKILL.md") {
                        if store.saveMarkdown(for: skill, content: markdownText) {
                            originalMarkdown = markdownText
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(!isMarkdownDirty)
                    .keyboardShortcut("s", modifiers: .command)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
            .background(Color(nsColor: .windowBackgroundColor))

            Divider()

            switch selectedTab {
            case .overview:
                overviewTab
            case .source:
                sourceTab
            case .files:
                filesTab
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            loadDefinitionAndFiles()
        }
    }

    private var headerSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Text(skill.name)
                            .font(.system(size: 21, weight: .bold))
                            .tracking(-0.3)

                        Button {
                            store.copyToClipboard(skill.slashCommand, label: "命令 \(skill.slashCommand)")
                        } label: {
                            HStack(spacing: 4) {
                                Text(skill.slashCommand)
                                    .font(.system(size: 11.5, design: .monospaced))
                                Image(systemName: "doc.on.doc")
                                    .font(.system(size: 9.5))
                            }
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(Color.primary.opacity(0.07)))
                        }
                        .buttonStyle(.plain)
                        .help("点击复制斜杠命令")
                    }

                    Text(skill.description)
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                }

                Spacer(minLength: 12)

                HStack(spacing: 8) {
                    Button {
                        store.requestChangeScope([skill])
                    } label: {
                        Label("切换范围", systemImage: "arrow.left.arrow.right")
                    }
                    .controlSize(.regular)

                    if skill.mutability.canToggleLifecycle {
                        Button {
                            store.toggleLifecycle(for: [skill])
                        } label: {
                            Label(
                                skill.lifecycle == .enabled ? "停用" : "启用",
                                systemImage: skill.lifecycle == .enabled ? "pause.circle" : "play.circle"
                            )
                        }
                        .controlSize(.regular)
                    }

                    Button(role: .destructive) {
                        store.requestDelete([skill])
                    } label: {
                        Label("删除", systemImage: "trash")
                    }
                    .controlSize(.regular)
                    .disabled(!skill.mutability.canDelete)
                    .help(skill.mutability.canDelete ? "移到废纸篓（可恢复）" : "系统内置只读技能受保护")
                }
            }

            HStack(spacing: 8) {
                ScopeBadge(category: skill.scope.category)
                StatusPill(text: skill.scope.detailLabel, icon: nil, color: .secondary)
                StatusPill(text: skill.agent.displayName, icon: skill.agent.symbolName, color: .blue)
                StatusPill(
                    text: skill.lifecycle.label,
                    icon: skill.lifecycle == .enabled ? "checkmark.circle.fill" : "pause.circle.fill",
                    color: skill.lifecycle == .enabled ? .green : .orange
                )
                switch skill.mutability {
                case .mutable:
                    EmptyView()
                case .symlink:
                    StatusPill(text: "软链接", icon: "link", color: .purple)
                case .readOnlySystem:
                    StatusPill(text: "只读保护", icon: "lock.fill", color: .secondary)
                }
                Spacer()
                Button {
                    store.revealInFinder(skill.skillDirectory.rawPath)
                } label: {
                    Image(systemName: "folder")
                }
                .buttonStyle(.borderless)
                .help("在 Finder 中显示")

                Button {
                    store.openInDefaultEditor(skill.definitionFile.rawPath)
                } label: {
                    Image(systemName: "square.and.pencil")
                }
                .buttonStyle(.borderless)
                .help("用默认编辑器打开 SKILL.md")
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var overviewTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if stats.totalInvocations == 0 && combined.totalInvocations > 0 {
                    HStack(spacing: 10) {
                        Image(systemName: "info.circle.fill")
                            .foregroundStyle(.orange)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("此安装路径直接调用 0 次，同名技能在其它路径共有 \(combined.totalInvocations) 次调用")
                                .font(.system(size: 12.5, weight: .semibold))
                            Text("这通常表示存在重复副本。确认无引用后可直接移到废纸篓精简环境。")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    .padding(12)
                    .background(
                        RoundedRectangle(cornerRadius: 10)
                            .fill(Color.orange.opacity(0.1))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 10)
                            .strokeBorder(Color.orange.opacity(0.25), lineWidth: 0.5)
                    )
                }

                // KPI Metrics Row
                LazyVGrid(columns: [
                    GridItem(.flexible(), spacing: 12),
                    GridItem(.flexible(), spacing: 12),
                    GridItem(.flexible(), spacing: 12),
                    GridItem(.flexible(), spacing: 12)
                ], spacing: 12) {
                    KPICard(title: "累计调用", value: "\(stats.totalInvocations)", unit: "次", accent: AppTheme.color(for: stats.tier))
                    KPICard(title: "近 30 天", value: "\(stats.callsLast30Days)", unit: "次", accent: .blue)
                    KPICard(title: "每周频率", value: String(format: "%.1f", stats.callsPerWeek30d), unit: "次/周", accent: .teal)
                    KPICard(title: "活跃会话", value: "\(stats.distinctSessions)", unit: "个", accent: .indigo)
                }

                // 30-Day Activity Chart Card
                SurfaceCard {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("近 30 天使用频率趋势")
                                .font(.system(size: 13, weight: .semibold))
                            Spacer()
                            Text("最近使用：\(AppTheme.formatRelativeDate(stats.lastUsedAt))")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                        }

                        if stats.daily30d.isEmpty || stats.callsLast30Days == 0 {
                            HStack {
                                Spacer()
                                VStack(spacing: 6) {
                                    Image(systemName: "chart.bar")
                                        .font(.system(size: 20, weight: .light))
                                        .foregroundStyle(.tertiary)
                                    Text("近 30 天无调用记录")
                                        .font(.system(size: 12))
                                        .foregroundStyle(.secondary)
                                }
                                .padding(.vertical, 26)
                                Spacer()
                            }
                        } else {
                            Chart(stats.daily30d) { point in
                                BarMark(
                                    x: .value("日期", point.date, unit: .day),
                                    y: .value("次数", point.count)
                                )
                                .foregroundStyle(AppTheme.color(for: skill.scope.category).gradient)
                                .cornerRadius(3)
                            }
                            .chartYAxis {
                                AxisMarks(position: .leading)
                            }
                            .chartXAxis {
                                AxisMarks(values: .stride(by: .day, count: 6)) { _ in
                                    AxisGridLine()
                                    AxisValueLabel(format: .dateTime.month(.abbreviated).day())
                                }
                            }
                            .frame(height: 155)
                        }

                        if !stats.bySource.isEmpty {
                            Divider()
                            HStack(spacing: 12) {
                                Text("来源分布")
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(.secondary)
                                ForEach(UsageSourceKind.allCases, id: \.self) { src in
                                    if let count = stats.bySource[src], count > 0 {
                                        HStack(spacing: 5) {
                                            Circle()
                                                .fill(AppTheme.color(for: src))
                                                .frame(width: 7, height: 7)
                                            Text("\(src.displayName) \(count)")
                                                .font(.system(size: 11.5))
                                                .monospacedDigit()
                                        }
                                    }
                                }
                                Spacer()
                            }
                        }
                    }
                }

                // Scope & Storage Metadata
                SurfaceCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("作用范围与安装信息")
                            .font(.system(size: 13, weight: .semibold))

                        MetadataRow(label: "作用范围", value: "\(skill.scope.category.title) — \(skill.scope.category.subtitle)")
                        MetadataRow(label: "安装路径", value: skill.skillDirectory.displayPath, monospaced: true)
                        if case .symlink(let target) = skill.mutability {
                            MetadataRow(label: "指向目标", value: SkillPath(target).displayPath, monospaced: true)
                        }
                        if let project = skill.scope.project {
                            MetadataRow(label: "所属项目", value: "\(project.name) (\(project.displayPath))")
                        }
                        if let lock = skill.lockInfo {
                            MetadataRow(label: "上游仓库", value: lock.source)
                        }
                        MetadataRow(
                            label: "模型自动触发",
                            value: skill.frontmatter.disableModelInvocation ? "关闭 (仅手动斜杠调用)" : "允许自动匹配触发"
                        )
                        MetadataRow(
                            label: "磁盘占用",
                            value: "\(skill.fileCount) 个文件 · \(AppTheme.formatBytes(skill.totalBytes))"
                        )
                        if let mod = skill.modifiedAt {
                            MetadataRow(label: "最后修改", value: AppTheme.formatExactDate(mod))
                        }
                    }
                }

                // Recent Invocation Events
                if !stats.recentEvents.isEmpty {
                    SurfaceCard {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("最近调用记录（最多显示 12 条）")
                                .font(.system(size: 13, weight: .semibold))

                            ForEach(Array(stats.recentEvents.prefix(12))) { ev in
                                HStack(spacing: 10) {
                                    Circle()
                                        .fill(AppTheme.color(for: ev.source))
                                        .frame(width: 7, height: 7)
                                    Text(ev.source.displayName)
                                        .font(.system(size: 12, weight: .medium))
                                        .frame(width: 84, alignment: .leading)
                                    Text(ev.projectHint ?? "会话 \(ev.sessionId.prefix(8))")
                                        .font(.system(size: 12))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                    Spacer()
                                    Text(AppTheme.formatExactDate(ev.timestamp))
                                        .font(.system(size: 11.5))
                                        .monospacedDigit()
                                        .foregroundStyle(.tertiary)
                                }
                                .padding(.vertical, 2)
                            }
                        }
                    }
                }
            }
            .padding(20)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var sourceTab: some View {
        VStack(alignment: .leading, spacing: 0) {
            if skill.mutability.isReadOnly {
                HStack(spacing: 6) {
                    Image(systemName: "lock.fill")
                    Text("只读模式：系统内置技能不支持直接编辑。")
                }
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.secondary.opacity(0.08))
            } else if case .symlink(let target) = skill.mutability {
                HStack(spacing: 6) {
                    Image(systemName: "link")
                        .foregroundStyle(.purple)
                    Text("软链接提示：保存修改会直接更新共享目标文件 \(SkillPath(target).displayPath)/SKILL.md。")
                }
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.purple.opacity(0.1))
            }

            if skill.mutability.isReadOnly {
                ScrollView {
                    Text(markdownText)
                        .font(.system(size: 12.5, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16)
                }
            } else {
                TextEditor(text: $markdownText)
                    .font(.system(size: 12.5, design: .monospaced))
                    .padding(8)
            }
        }
    }

    private var filesTab: some View {
        List {
            ForEach(directoryFiles, id: \.relativePath) { item in
                HStack {
                    Image(systemName: item.relativePath.hasSuffix(".md") ? "doc.text" : "doc")
                        .foregroundStyle(.secondary)
                    Text(item.relativePath)
                        .font(.system(size: 12.5, design: .monospaced))
                    Spacer()
                    Text(AppTheme.formatBytes(item.size))
                        .font(.system(size: 11.5))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
        }
        .listStyle(.inset)
    }

    private func loadDefinitionAndFiles() {
        let content = (try? String(contentsOf: skill.definitionFile.url, encoding: .utf8)) ?? ""
        markdownText = content
        originalMarkdown = content

        let resolvedRoot = skill.skillDirectory.url.resolvingSymlinksInPath()
        let basePath = resolvedRoot.standardizedFileURL.path
        var files: [(String, Int64)] = []
        if let enumerator = FileManager.default.enumerator(
            at: resolvedRoot,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) {
            for case let fileURL as URL in enumerator {
                guard let vals = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                      vals.isRegularFile == true else { continue }
                let full = fileURL.standardizedFileURL.path
                let rel = full.hasPrefix(basePath + "/") ? String(full.dropFirst(basePath.count + 1)) : fileURL.lastPathComponent
                files.append((rel, Int64(vals.fileSize ?? 0)))
                if files.count >= 200 { break }
            }
        }
        directoryFiles = files.sorted { $0.0 < $1.0 }
    }
}

private struct KPICard: View {
    let title: String
    let value: String
    let unit: String
    let accent: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.secondary)
            HStack(alignment: .lastTextBaseline, spacing: 4) {
                Text(value)
                    .font(.system(size: 24, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(accent)
                Text(unit)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.5)
        )
    }
}

private struct MetadataRow: View {
    let label: String
    let value: String
    var monospaced: Bool = false

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .frame(width: 90, alignment: .leading)
            Text(value)
                .font(monospaced ? .system(size: 12, design: .monospaced) : .system(size: 12))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
