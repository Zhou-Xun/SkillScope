import SwiftUI
import SkillScopeCore

struct ContentView: View {
    @EnvironmentObject private var store: AppStore
    @State private var columnVisibility: NavigationSplitViewVisibility = .all

    var body: some View {
        ZStack(alignment: .bottom) {
            NavigationSplitView(columnVisibility: $columnVisibility) {
                SidebarView()
                    .navigationSplitViewColumnWidth(min: 215, ideal: 240, max: 290)
            } content: {
                SkillListView()
                    .navigationSplitViewColumnWidth(min: 340, ideal: 400, max: 520)
            } detail: {
                detailColumn
            }
            .searchable(text: $store.searchText, placement: .toolbar, prompt: "搜索技能名、描述、项目或路径")
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    Button {
                        store.showCreateSheet = true
                    } label: {
                        Label("新建技能", systemImage: "plus")
                    }
                    .help("创建新技能或导入本地技能文件夹 (⌘N)")

                    Button {
                        store.promptAndAddProject()
                    } label: {
                        Label("添加项目", systemImage: "folder.badge.plus")
                    }
                    .help("添加本地项目以扫描项目用户与项目组技能 (⌘⇧O)")

                    Button {
                        store.refreshAll()
                    } label: {
                        Label("刷新", systemImage: "arrow.clockwise")
                    }
                    .disabled(store.isScanningInventory)
                    .help("重新扫描所有技能与使用频率 (⌘R)")
                }
            }

            if let toast = store.toast {
                HStack(spacing: 8) {
                    Image(systemName: toast.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(toast.isError ? Color.red : Color.green)
                    Text(toast.message)
                        .font(.system(size: 12.5, weight: .medium))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(.regularMaterial, in: Capsule())
                .overlay(
                    Capsule()
                        .strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5)
                )
                .shadow(color: .black.opacity(0.16), radius: 12, y: 4)
                .padding(.bottom, 18)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .zIndex(50)
            }
        }
        .sheet(isPresented: $store.showCreateSheet) {
            CreateSkillSheet()
                .environmentObject(store)
        }
        .sheet(
            isPresented: Binding(
                get: { !store.changeScopeTargets.isEmpty },
                set: { if !$0 { store.changeScopeTargets = [] } }
            )
        ) {
            ChangeScopeSheet(records: store.changeScopeTargets)
                .environmentObject(store)
        }
        .sheet(
            isPresented: Binding(
                get: { !store.deleteConfirmTargets.isEmpty },
                set: { if !$0 { store.deleteConfirmTargets = [] } }
            )
        ) {
            DeleteConfirmSheet(records: store.deleteConfirmTargets)
                .environmentObject(store)
        }
    }

    @ViewBuilder
    private var detailColumn: some View {
        if let skill = store.primarySelectedSkill {
            SkillDetailView(skill: skill)
                .id(skill.id)
        } else if store.selectedSkills.count > 1 {
            BatchSelectionDetailView(records: store.selectedSkills)
        } else {
            OverviewDashboardView()
        }
    }
}
