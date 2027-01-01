import SwiftUI
import SkillScopeCore

struct SidebarView: View {
    @EnvironmentObject private var store: AppStore

    var body: some View {
        VStack(spacing: 0) {
            List(selection: $store.sidebarSelection) {
                Section("作用范围") {
                    SidebarRow(
                        title: "全部技能",
                        symbol: "square.grid.2x2",
                        tint: .primary,
                        count: store.visibleSkillsBase.count
                    )
                    .tag(SidebarSelection.allSkills)

                    ForEach(ScopeCategory.allCases) { scope in
                        SidebarRow(
                            title: scope.title,
                            symbol: scope.symbolName,
                            tint: AppTheme.color(for: scope),
                            count: store.count(for: scope)
                        )
                        .tag(SidebarSelection.scope(scope))
                    }
                }

                Section("使用频率") {
                    ForEach(FrequencyTier.allCases) { tier in
                        SidebarRow(
                            title: tier.label,
                            symbol: frequencySymbol(for: tier),
                            tint: AppTheme.color(for: tier),
                            count: store.count(for: tier)
                        )
                        .tag(SidebarSelection.frequency(tier))
                    }

                    if store.disabledCount() > 0 {
                        SidebarRow(
                            title: "已停用",
                            symbol: "pause.circle",
                            tint: .secondary,
                            count: store.disabledCount()
                        )
                        .tag(SidebarSelection.disabledSkills)
                    }
                }

                if !store.activeAgents.isEmpty {
                    Section("工具来源") {
                        ForEach(store.activeAgents, id: \.agent) { item in
                            SidebarRow(
                                title: item.agent.displayName,
                                symbol: item.agent.symbolName,
                                tint: .secondary,
                                count: item.count
                            )
                            .tag(SidebarSelection.agent(item.agent))
                        }
                    }
                }

                Section {
                    ForEach(store.inventory.projects) { project in
                        SidebarRow(
                            title: project.name,
                            symbol: project.isGitRepository ? "folder.badge.person.crop" : "folder",
                            tint: .teal,
                            count: store.count(forProjectRoot: project.rootPath)
                        )
                        .tag(SidebarSelection.project(project.rootPath))
                        .contextMenu {
                            Button("在 Finder 中显示") {
                                store.revealInFinder(project.rootPath)
                            }
                            Divider()
                            Button("移出监控列表", role: .destructive) {
                                store.removeProject(project)
                            }
                        }
                    }

                    Button {
                        store.promptAndAddProject()
                    } label: {
                        Label("添加项目目录…", systemImage: "plus.circle")
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .padding(.vertical, 2)
                } header: {
                    Text("监控项目 (\(store.inventory.projects.count))")
                }
            }
            .listStyle(.sidebar)

            Divider()

            HStack(spacing: 8) {
                Toggle(isOn: $store.showBuiltInSystem) {
                    Text("显示内置系统技能")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
                .toggleStyle(.checkbox)
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(.ultraThinMaterial)
        }
    }

    private func frequencySymbol(for tier: FrequencyTier) -> String {
        switch tier {
        case .frequent: return "flame.fill"
        case .regular: return "chart.bar.fill"
        case .occasional: return "clock"
        case .unused: return "moon.zzz"
        }
    }
}

private struct SidebarRow: View {
    let title: String
    let symbol: String
    let tint: Color
    let count: Int

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 18)
            Text(title)
                .font(.system(size: 13))
                .lineLimit(1)
            Spacer()
            Text("\(count)")
                .font(.system(size: 11.5, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 1)
                .background(
                    Capsule().fill(Color.primary.opacity(0.06))
                )
        }
    }
}
