import SwiftUI
import SkillScopeCore

struct OverviewDashboardView: View {
    @EnvironmentObject private var store: AppStore

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("SkillScope 技能总览")
                            .font(.system(size: 22, weight: .bold))
                            .tracking(-0.3)
                        Text("按作用域与真实使用频率盘点并管理本机所有开发者技能。")
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if !store.isScanningUsage && store.usage.totalFilesScanned > 0 {
                        Text("已索引 \(store.usage.totalFilesScanned) 份会话日志 · \(store.usage.scanDurationMs) ms")
                            .font(.system(size: 11.5))
                            .monospacedDigit()
                            .foregroundStyle(.tertiary)
                    }
                }

                // Three Scope Cards
                LazyVGrid(columns: [
                    GridItem(.flexible(), spacing: 14),
                    GridItem(.flexible(), spacing: 14),
                    GridItem(.flexible(), spacing: 14)
                ], spacing: 14) {
                    ForEach(ScopeCategory.allCases) { scope in
                        Button {
                            store.sidebarSelection = .scope(scope)
                        } label: {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Image(systemName: scope.symbolName)
                                        .font(.system(size: 16, weight: .semibold))
                                        .foregroundStyle(AppTheme.color(for: scope))
                                    Spacer()
                                    Text("\(store.count(for: scope))")
                                        .font(.system(size: 24, weight: .bold))
                                        .monospacedDigit()
                                        .foregroundStyle(.primary)
                                }
                                Text(scope.title)
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(.primary)
                                Text(scope.subtitle)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                            }
                            .padding(14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: 12)
                                    .fill(Color(nsColor: .controlBackgroundColor))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 12)
                                    .strokeBorder(AppTheme.color(for: scope).opacity(0.25), lineWidth: 1)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }

                // Top Used Skills (deduplicated by canonical target so symlinks don't double-list)
                let topSkills: [(SkillRecord, SkillUsageStats)] = {
                    var bestByCanonical: [String: (SkillRecord, SkillUsageStats)] = [:]
                    for skill in store.visibleSkillsBase {
                        let st = store.stats(for: skill)
                        guard st.totalInvocations > 0 else { continue }
                        let key = skill.resolvedCanonicalDirectory
                        if let existing = bestByCanonical[key] {
                            // Prefer real directory over symlink for leaderboard display
                            if existing.0.mutability.isSymlink && !skill.mutability.isSymlink {
                                bestByCanonical[key] = (skill, st)
                            }
                        } else {
                            bestByCanonical[key] = (skill, st)
                        }
                    }
                    return bestByCanonical.values
                        .sorted { $0.1.totalInvocations > $1.1.totalInvocations }
                        .prefix(8)
                        .map { $0 }
                }()

                SurfaceCard {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("最常使用的技能")
                                .font(.system(size: 13.5, weight: .semibold))
                            Spacer()
                            Button("查看未使用技能 (\(store.count(for: .unused)))") {
                                store.sidebarSelection = .frequency(.unused)
                            }
                            .controlSize(.small)
                        }

                        if topSkills.isEmpty {
                            Text(store.isScanningUsage ? "正在索引本机 Agent 日志，请稍候…" : "尚未在本地日志中发现已安装技能的调用记录。")
                                .font(.system(size: 12.5))
                                .foregroundStyle(.secondary)
                                .padding(.vertical, 16)
                        } else {
                            let maxCalls = max(1, topSkills.first?.1.totalInvocations ?? 1)
                            ForEach(Array(topSkills), id: \.0.id) { skill, stats in
                                Button {
                                    store.selectedSkillIDs = [skill.id]
                                } label: {
                                    HStack(spacing: 10) {
                                        Text(skill.name)
                                            .font(.system(size: 13, weight: .medium))
                                            .frame(width: 170, alignment: .leading)
                                            .lineLimit(1)
                                        ScopeBadge(category: skill.scope.category, compact: true)
                                        GeometryReader { geo in
                                            RoundedRectangle(cornerRadius: 3)
                                                .fill(AppTheme.color(for: skill.scope.category).opacity(0.78))
                                                .frame(width: max(6, geo.size.width * CGFloat(stats.totalInvocations) / CGFloat(maxCalls)))
                                        }
                                        .frame(height: 8)
                                        Text("\(stats.totalInvocations) 次")
                                            .font(.system(size: 12, weight: .semibold))
                                            .monospacedDigit()
                                            .frame(width: 54, alignment: .trailing)
                                    }
                                    .contentShape(Rectangle())
                                    .padding(.vertical, 3)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                // Quick Cleanup Callout
                let unusedMutable = store.visibleSkillsBase.filter {
                    store.stats(for: $0).totalInvocations == 0 && $0.mutability.canDelete
                }
                if !unusedMutable.isEmpty {
                    SurfaceCard {
                        HStack(spacing: 12) {
                            Image(systemName: "sparkles.rectangle.stack")
                                .font(.system(size: 20))
                                .foregroundStyle(.orange)
                            VStack(alignment: .leading, spacing: 3) {
                                Text("发现 \(unusedMutable.count) 个从未调用的可管理技能")
                                    .font(.system(size: 13, weight: .semibold))
                                Text("点击查看「未使用」列表，可多选后一键移到 macOS 废纸篓（支持恢复）。")
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("去清理") {
                                store.sidebarSelection = .frequency(.unused)
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }
                    }
                }
            }
            .padding(24)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

struct BatchSelectionDetailView: View {
    @EnvironmentObject private var store: AppStore
    let records: [SkillRecord]

    var body: some View {
        let deletable = records.filter(\.mutability.canDelete)
        let readOnly = records.filter(\.mutability.isReadOnly)
        let totalSize = records.reduce(Int64(0)) { $0 + $1.totalBytes }
        let totalCalls = records.reduce(0) { $0 + store.stats(for: $1).totalInvocations }

        VStack(alignment: .leading, spacing: 18) {
            Text("已选择 \(records.count) 个技能")
                .font(.system(size: 21, weight: .bold))
                .monospacedDigit()

            HStack(spacing: 14) {
                Label("可管理 \(deletable.count) 项", systemImage: "checkmark.circle")
                if !readOnly.isEmpty {
                    Label("只读内置 \(readOnly.count) 项", systemImage: "lock.fill")
                        .foregroundStyle(.secondary)
                }
                Label("合计 \(totalCalls) 次调用", systemImage: "chart.bar")
                Label("共 \(AppTheme.formatBytes(totalSize))", systemImage: "internaldrive")
            }
            .font(.system(size: 12.5))

            HStack(spacing: 10) {
                Button {
                    store.requestChangeScope(records)
                } label: {
                    Label("批量切换 / 复制范围…", systemImage: "arrow.left.arrow.right")
                }

                Button {
                    store.toggleLifecycle(for: records)
                } label: {
                    Label("批量停用 / 启用", systemImage: "pause.circle")
                }
                .disabled(records.filter(\.mutability.canToggleLifecycle).isEmpty)

                Button(role: .destructive) {
                    store.requestDelete(records)
                } label: {
                    Label("移到废纸篓 (\(deletable.count))", systemImage: "trash")
                }
                .disabled(deletable.isEmpty)
            }

            Divider()

            List(records) { rec in
                HStack(spacing: 10) {
                    Text(rec.name)
                        .font(.system(size: 13, weight: .medium))
                    ScopeBadge(category: rec.scope.category, compact: true)
                    Spacer()
                    Text("\(store.stats(for: rec).totalInvocations) 次")
                        .font(.system(size: 12))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                    Text(rec.skillDirectory.displayPath)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .frame(maxWidth: 260, alignment: .trailing)
                }
            }
            .listStyle(.inset)
        }
        .padding(24)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}
