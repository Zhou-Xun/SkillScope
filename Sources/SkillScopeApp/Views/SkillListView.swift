import SwiftUI
import SkillScopeCore

struct SkillListView: View {
    @EnvironmentObject private var store: AppStore

    var body: some View {
        VStack(spacing: 0) {
            ScopeOverviewHeader()

            Divider()

            filterBar

            Divider()

            if store.filteredSkills.isEmpty {
                emptyState
            } else {
                List(selection: $store.selectedSkillIDs) {
                    ForEach(store.filteredSkills) { skill in
                        SkillRowView(skill: skill, stats: store.stats(for: skill))
                            .tag(skill.id)
                            .contextMenu {
                                skillContextMenu(for: skill)
                            }
                    }
                }
                .listStyle(.inset)
            }

            if store.selectedSkills.count > 1 {
                batchActionBar
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var filterBar: some View {
        HStack(spacing: 8) {
            Text(currentSectionTitle)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Text("· \(store.filteredSkills.count) 项")
                .font(.system(size: 11.5))
                .monospacedDigit()
                .foregroundStyle(.tertiary)

            Spacer()

            Picker("排序", selection: $store.sortOrder) {
                ForEach(SkillSortOrder.allCases) { order in
                    Text(order.label).tag(order)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .controlSize(.small)
            .frame(maxWidth: 130)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var currentSectionTitle: String {
        switch store.sidebarSelection ?? .allSkills {
        case .allSkills: return "全部技能"
        case .scope(let s): return s.title
        case .frequency(let f): return "频率：\(f.label)"
        case .disabledSkills: return "已停用技能"
        case .agent(let a): return a.displayName
        case .project(let root):
            return store.inventory.projects.first(where: { $0.rootPath == root })?.name ?? "项目"
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: "magnifyingglass")
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(.tertiary)
            Text(store.searchText.isEmpty ? "当前筛选条件下没有技能" : "没有匹配「\(store.searchText)」的技能")
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(.secondary)
            if case .scope(.projectUser) = store.sidebarSelection {
                Text("项目用户技能仅对当前开发者在单个项目中生效（写入 .git/info/exclude 或 skills.local）。")
                    .font(.system(size: 12))
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 260)
                Button("新建项目用户技能…") {
                    store.showCreateSheet = true
                }
                .controlSize(.small)
            } else if !store.searchText.isEmpty {
                Button("清除搜索") {
                    store.searchText = ""
                }
                .controlSize(.small)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
    }

    private var batchActionBar: some View {
        let deletable = store.selectedSkills.filter(\.mutability.canDelete)
        let toggleable = store.selectedSkills.filter(\.mutability.canToggleLifecycle)

        return HStack(spacing: 10) {
            Text("已选 \(store.selectedSkills.count) 项")
                .font(.system(size: 12, weight: .semibold))
                .monospacedDigit()
            Spacer()

            Button("迁移范围…") {
                store.requestChangeScope(store.selectedSkills)
            }
            .controlSize(.small)

            if !toggleable.isEmpty {
                Button("停用/启用") {
                    store.toggleLifecycle(for: toggleable)
                }
                .controlSize(.small)
            }

            Button(role: .destructive) {
                store.requestDelete(store.selectedSkills)
            } label: {
                Text("移到废纸篓 (\(deletable.count))")
            }
            .controlSize(.small)
            .disabled(deletable.isEmpty)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(.regularMaterial)
        .overlay(alignment: .top) { Divider() }
    }

    @ViewBuilder
    private func skillContextMenu(for skill: SkillRecord) -> some View {
        Button("在 Finder 中显示") {
            store.revealInFinder(skill.skillDirectory.rawPath)
        }
        Button("用编辑器打开 SKILL.md") {
            store.openInDefaultEditor(skill.definitionFile.rawPath)
        }
        Button("复制命令 \(skill.slashCommand)") {
            store.copyToClipboard(skill.slashCommand, label: "命令 \(skill.slashCommand)")
        }
        Button("复制路径") {
            store.copyToClipboard(skill.skillDirectory.rawPath, label: "技能目录路径")
        }
        Divider()
        Button("切换 / 复制到其他作用范围…") {
            store.requestChangeScope([skill])
        }
        if skill.mutability.canToggleLifecycle {
            Button(skill.lifecycle == .enabled ? "停用技能" : "重新启用技能") {
                store.toggleLifecycle(for: [skill])
            }
        }
        Divider()
        Button("移到废纸篓…", role: .destructive) {
            store.requestDelete([skill])
        }
        .disabled(!skill.mutability.canDelete)
    }
}

struct ScopeOverviewHeader: View {
    @EnvironmentObject private var store: AppStore

    var body: some View {
        let total = max(1, store.visibleSkillsBase.count)
        let uCount = store.count(for: .projectUser)
        let gCount = store.count(for: .projectGroup)
        let aCount = store.count(for: .allUsers)

        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("已安装 \(store.visibleSkillsBase.count) 个技能")
                    .font(.system(size: 13, weight: .semibold))
                    .monospacedDigit()
                Spacer()
                if store.isScanningUsage {
                    HStack(spacing: 5) {
                        ProgressView()
                            .controlSize(.mini)
                        if let p = store.usageProgress {
                            Text("索引日志 \(p.scannedFiles)/\(p.totalFiles)")
                                .font(.system(size: 11))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        } else {
                            Text("正在统计频率…")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                    }
                } else {
                    Text("30天调用 \(store.totalCalls30d) 次")
                        .font(.system(size: 11.5, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }

            GeometryReader { geo in
                HStack(spacing: 2) {
                    if uCount > 0 {
                        RoundedRectangle(cornerRadius: 2.5)
                            .fill(AppTheme.color(for: .projectUser))
                            .frame(width: max(4, geo.size.width * CGFloat(uCount) / CGFloat(total)))
                    }
                    if gCount > 0 {
                        RoundedRectangle(cornerRadius: 2.5)
                            .fill(AppTheme.color(for: .projectGroup))
                            .frame(width: max(4, geo.size.width * CGFloat(gCount) / CGFloat(total)))
                    }
                    if aCount > 0 {
                        RoundedRectangle(cornerRadius: 2.5)
                            .fill(AppTheme.color(for: .allUsers))
                            .frame(maxWidth: .infinity)
                    }
                }
            }
            .frame(height: 5)
            .clipShape(Capsule())

            HStack(spacing: 12) {
                scopeLegend(.projectUser, count: uCount)
                scopeLegend(.projectGroup, count: gCount)
                scopeLegend(.allUsers, count: aCount)
                Spacer()
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func scopeLegend(_ category: ScopeCategory, count: Int) -> some View {
        HStack(spacing: 4) {
            Circle()
                .fill(AppTheme.color(for: category))
                .frame(width: 6, height: 6)
            Text("\(category.title) \(count)")
                .font(.system(size: 10.5))
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
    }
}

struct SkillRowView: View {
    let skill: SkillRecord
    let stats: SkillUsageStats

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .center, spacing: 6) {
                Text(skill.name)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(skill.lifecycle == .disabled ? .secondary : .primary)
                    .strikethrough(skill.lifecycle == .disabled)
                    .lineLimit(1)

                if skill.mutability.isSymlink {
                    Image(systemName: "link")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                        .help("软链接安装")
                }

                if skill.mutability.isReadOnly {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.tertiary)
                        .help("内置只读技能")
                }

                if skill.lifecycle == .disabled {
                    Text("已停用")
                        .font(.system(size: 10, weight: .medium))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Color.secondary.opacity(0.16)))
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 6)

                frequencyIndicator
            }

            Text(skill.description)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)

            HStack(spacing: 6) {
                ScopeBadge(category: skill.scope.category, compact: true)

                Text(skill.agent.shortName)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.primary.opacity(0.06)))

                if let contextLabel = secondaryContextLabel {
                    Text(contextLabel)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                Text(AppTheme.formatRelativeDate(stats.lastUsedAt))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 4)
    }

    private var secondaryContextLabel: String? {
        if let project = skill.scope.project {
            return project.name
        }
        if let plugin = skill.pluginName {
            return plugin
        }
        return nil
    }

    private var frequencyIndicator: some View {
        HStack(spacing: 6) {
            if !stats.daily30d.isEmpty && stats.callsLast30Days > 0 {
                MiniSparkline(points: Array(stats.daily30d.suffix(10)), tint: AppTheme.color(for: stats.tier))
                    .frame(width: 30, height: 12)
            }

            Text(stats.totalInvocations > 0 ? "\(stats.totalInvocations) 次" : "0 次")
                .font(.system(size: 11, weight: stats.totalInvocations > 0 ? .semibold : .regular))
                .monospacedDigit()
                .foregroundStyle(stats.totalInvocations > 0 ? AppTheme.color(for: stats.tier) : .secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(
                    Capsule().fill(
                        stats.totalInvocations > 0
                            ? AppTheme.color(for: stats.tier).opacity(0.13)
                            : Color.primary.opacity(0.05)
                    )
                )
        }
    }
}

private struct MiniSparkline: View {
    let points: [DailyUsagePoint]
    let tint: Color

    var body: some View {
        let maxVal = max(1, points.map(\.count).max() ?? 1)
        HStack(alignment: .bottom, spacing: 1.5) {
            ForEach(points) { pt in
                let ratio = CGFloat(pt.count) / CGFloat(maxVal)
                RoundedRectangle(cornerRadius: 1)
                    .fill(pt.count > 0 ? tint : Color.primary.opacity(0.12))
                    .frame(width: 2, height: max(2, 12 * ratio))
            }
        }
    }
}
