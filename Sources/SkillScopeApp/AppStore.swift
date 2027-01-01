import Foundation
import SwiftUI
import AppKit
import SkillScopeCore

enum SidebarSelection: Hashable {
    case allSkills
    case scope(ScopeCategory)
    case frequency(FrequencyTier)
    case disabledSkills
    case agent(SkillAgent)
    case project(String)
}

enum SkillSortOrder: String, CaseIterable, Identifiable {
    case frequencyDesc
    case recent30dDesc
    case lastUsedDesc
    case nameAsc
    case sizeDesc

    var id: String { rawValue }

    var label: String {
        switch self {
        case .frequencyDesc: return "总调用次数"
        case .recent30dDesc: return "近 30 天热度"
        case .lastUsedDesc: return "最近使用"
        case .nameAsc: return "名称 (A-Z)"
        case .sizeDesc: return "占用体积"
        }
    }
}

struct ToastBanner: Equatable, Identifiable {
    let id = UUID()
    let message: String
    let isError: Bool
}

@MainActor
final class AppStore: ObservableObject {
    @Published var inventory: SkillInventorySnapshot = SkillInventorySnapshot(skills: [], projects: [])
    @Published var usage: UsageIndexSnapshot = .empty
    @Published var usageProgress: UsageScanProgress?

    @Published var isScanningInventory = false
    @Published var isScanningUsage = false

    @Published var sidebarSelection: SidebarSelection? = .allSkills
    @Published var searchText: String = ""
    @Published var sortOrder: SkillSortOrder = .frequencyDesc
    @Published var showBuiltInSystem: Bool = true
    @Published var selectedSkillIDs: Set<String> = []

    @Published var showCreateSheet = false
    @Published var changeScopeTargets: [SkillRecord] = []
    @Published var deleteConfirmTargets: [SkillRecord] = []
    @Published var toast: ToastBanner?

    private let scanner = SkillScanner()
    private let registry = ProjectRegistry()
    private let usageEngine = UsageIndexEngine()
    private let manager = SkillManager()
    private var inventoryGeneration: Int = 0
    private var usageGeneration: Int = 0
    private var usageTask: Task<Void, Never>?
    private var toastTask: Task<Void, Never>?

    init() {
        refreshAll()
    }

    var visibleSkillsBase: [SkillRecord] {
        if showBuiltInSystem {
            return inventory.skills
        }
        return inventory.skills.filter { !$0.mutability.isReadOnly }
    }

    var filteredSkills: [SkillRecord] {
        let base = visibleSkillsBase.filter { skill in
            matchesSidebar(skill: skill) && matchesSearch(skill: skill)
        }
        return base.sorted(by: compareSkills)
    }

    var selectedSkills: [SkillRecord] {
        let lookup = Dictionary(uniqueKeysWithValues: inventory.skills.map { ($0.id, $0) })
        return selectedSkillIDs.compactMap { lookup[$0] }
    }

    var primarySelectedSkill: SkillRecord? {
        guard selectedSkillIDs.count == 1, let id = selectedSkillIDs.first else { return nil }
        return inventory.skills.first { $0.id == id }
    }

    var totalCalls30d: Int {
        var seenCanonical = Set<String>()
        var sum = 0
        for skill in visibleSkillsBase {
            if seenCanonical.insert(skill.resolvedCanonicalDirectory).inserted {
                sum += usage.stats(for: skill).callsLast30Days
            }
        }
        return sum
    }

    var activeAgents: [(agent: SkillAgent, count: Int)] {
        let grouped = Dictionary(grouping: visibleSkillsBase, by: \.agent)
        return SkillAgent.allCases.compactMap { agent in
            let count = grouped[agent]?.count ?? 0
            return count > 0 ? (agent, count) : nil
        }
    }

    func count(for scope: ScopeCategory) -> Int {
        visibleSkillsBase.filter { $0.scope.category == scope }.count
    }

    func count(for tier: FrequencyTier) -> Int {
        visibleSkillsBase.filter { stats(for: $0).tier == tier }.count
    }

    func disabledCount() -> Int {
        visibleSkillsBase.filter { $0.lifecycle == .disabled }.count
    }

    func count(forProjectRoot rootPath: String) -> Int {
        visibleSkillsBase.filter { $0.scope.project?.rootPath == rootPath }.count
    }

    func stats(for skill: SkillRecord) -> SkillUsageStats {
        usage.stats(for: skill)
    }

    func combinedStats(for skill: SkillRecord) -> SkillUsageStats {
        usage.combinedStats(for: skill)
    }

    func refreshAll() {
        refreshInventory(triggerUsageScan: true)
    }

    func refreshInventory(triggerUsageScan: Bool = false, selectAfterScan: Set<String>? = nil) {
        inventoryGeneration += 1
        let expectedGen = inventoryGeneration
        isScanningInventory = true
        let registryRef = self.registry
        let scannerRef = self.scanner

        Task.detached(priority: .userInitiated) {
            let projects = registryRef.loadProjects(includeAutoDiscovered: true)
            let config = ScanConfiguration(
                projects: projects,
                includeBuiltInSystem: true,
                includePluginSkills: true
            )
            let snapshot = scannerRef.scan(configuration: config)
            await MainActor.run {
                guard self.inventoryGeneration == expectedGen else { return }
                self.inventory = snapshot
                self.isScanningInventory = false
                let liveIDs = Set(snapshot.skills.map(\.id))
                if let targetSelection = selectAfterScan {
                    self.selectedSkillIDs = targetSelection.intersection(liveIDs)
                } else {
                    self.selectedSkillIDs = self.selectedSkillIDs.intersection(liveIDs)
                }
                if triggerUsageScan {
                    self.refreshUsageIndex()
                }
            }
        }
    }

    func refreshUsageIndex() {
        usageTask?.cancel()
        usageGeneration += 1
        let expectedGen = usageGeneration
        isScanningUsage = true
        let knownNames = Set(inventory.skills.map(\.normalizedKey))
        let engineRef = self.usageEngine

        usageTask = Task.detached(priority: .utility) {
            let snapshot = await engineRef.buildIndex(knownSkillNames: knownNames) { progress in
                Task { @MainActor in
                    guard self.usageGeneration == expectedGen, self.isScanningUsage else { return }
                    self.usageProgress = progress
                }
            }
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard self.usageGeneration == expectedGen else { return }
                self.usage = snapshot
                self.isScanningUsage = false
                self.usageProgress = nil
            }
        }
    }

    // MARK: - Project Management

    func promptAndAddProject() {
        let panel = NSOpenPanel()
        panel.title = "选择要监控的项目目录"
        panel.message = "SkillScope 将扫描该项目内的「项目用户」与「项目组」技能目录。"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.canCreateDirectories = false

        if panel.runModal() == .OK {
            var addedCount = 0
            for url in panel.urls {
                if (try? registry.addProject(path: url.path)) != nil {
                    addedCount += 1
                }
            }
            if addedCount > 0 {
                showToast("已添加 \(addedCount) 个项目目录")
                refreshInventory(triggerUsageScan: false)
            }
        }
    }

    func removeProject(_ project: ProjectReference) {
        do {
            _ = try registry.removeProject(path: project.rootPath)
            if sidebarSelection == .project(project.rootPath) {
                sidebarSelection = .allSkills
            }
            showToast("已移除监控项目：\(project.name)")
            refreshInventory(triggerUsageScan: false)
        } catch {
            showToast(error.localizedDescription, isError: true)
        }
    }

    // MARK: - Skill Mutations

    func requestDelete(_ records: [SkillRecord]) {
        guard !records.isEmpty else { return }
        deleteConfirmTargets = records
    }

    func confirmDelete(_ records: [SkillRecord]) {
        var trashedCount = 0
        var unlinkedCount = 0
        var skippedReadOnly = 0
        var firstError: String?

        for rec in records {
            if !rec.mutability.canDelete {
                skippedReadOnly += 1
                continue
            }
            let wasSymlink = rec.mutability.isSymlink
            do {
                _ = try manager.deleteSkill(rec)
                if wasSymlink {
                    unlinkedCount += 1
                } else {
                    trashedCount += 1
                }
                selectedSkillIDs.remove(rec.id)
            } catch {
                if firstError == nil { firstError = error.localizedDescription }
            }
        }

        deleteConfirmTargets = []
        refreshInventory(triggerUsageScan: false)

        if let firstError {
            showToast(firstError, isError: true)
        } else if trashedCount > 0 || unlinkedCount > 0 {
            var parts: [String] = []
            if trashedCount > 0 { parts.append("移到废纸篓 \(trashedCount) 个") }
            if unlinkedCount > 0 { parts.append("移除软链接 \(unlinkedCount) 个") }
            let suffix = skippedReadOnly > 0 ? "（跳过 \(skippedReadOnly) 个只读内置技能）" : ""
            showToast("已完成：" + parts.joined(separator: "，") + suffix)
        } else if skippedReadOnly > 0 {
            showToast("所选技能均为受保护的内置只读技能，未执行删除", isError: true)
        }
    }

    func toggleLifecycle(for records: [SkillRecord]) {
        var changed = 0
        var firstError: String?
        for rec in records {
            guard rec.mutability.canToggleLifecycle else { continue }
            do {
                _ = try manager.toggleLifecycle(rec)
                changed += 1
            } catch {
                if firstError == nil { firstError = error.localizedDescription }
            }
        }
        refreshInventory(triggerUsageScan: false)
        if let firstError {
            showToast(firstError, isError: true)
        } else if changed > 0 {
            showToast("已切换 \(changed) 个技能的启用状态")
        }
    }

    func requestChangeScope(_ records: [SkillRecord]) {
        guard !records.isEmpty else { return }
        changeScopeTargets = records
    }

    func performScopeTransfer(
        records: [SkillRecord],
        destination: ScopeDestination,
        mode: TransferMode
    ) -> Bool {
        var succeeded = 0
        var newPaths = Set<String>()
        var firstError: String?
        for rec in records {
            do {
                let targetURL = try manager.transferSkill(rec, to: destination, mode: mode)
                newPaths.insert(targetURL.standardizedFileURL.path)
                succeeded += 1
            } catch {
                if firstError == nil { firstError = error.localizedDescription }
            }
        }
        refreshInventory(
            triggerUsageScan: false,
            selectAfterScan: newPaths.isEmpty ? nil : newPaths
        )
        if let firstError {
            showToast(firstError, isError: true)
            return false
        }
        if succeeded > 0 {
            let verb = mode == .move ? "迁移" : "复制"
            showToast("已\(verb) \(succeeded) 个技能至「\(destination.category.title)」")
        }
        return true
    }

    func createSkill(
        name: String,
        description: String,
        instructions: String,
        disableModelInvocation: Bool,
        destination: ScopeDestination
    ) -> String? {
        do {
            let url = try manager.createSkill(
                name: name,
                description: description,
                instructions: instructions,
                disableModelInvocation: disableModelInvocation,
                destination: destination
            )
            refreshInventory(triggerUsageScan: false, selectAfterScan: [url.standardizedFileURL.path])
            showToast("已创建技能「\(name)」至「\(destination.category.title)」")
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    func importSkill(from sourceURL: URL, destination: ScopeDestination) -> String? {
        do {
            let url = try manager.importSkill(from: sourceURL, destination: destination)
            refreshInventory(triggerUsageScan: false, selectAfterScan: [url.standardizedFileURL.path])
            showToast("已导入技能「\(sourceURL.lastPathComponent)」至「\(destination.category.title)」")
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    @discardableResult
    func saveMarkdown(for skill: SkillRecord, content: String) -> Bool {
        do {
            try manager.saveSkillMarkdown(skill, content: content)
            refreshInventory(triggerUsageScan: false)
            showToast("已保存 \(skill.name)/SKILL.md")
            return true
        } catch {
            showToast(error.localizedDescription, isError: true)
            return false
        }
    }

    func revealInFinder(_ path: String) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    func openInDefaultEditor(_ path: String) {
        NSWorkspace.shared.open(URL(fileURLWithPath: path))
    }

    func copyToClipboard(_ text: String, label: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
        showToast("已复制\(label)")
    }

    func showToast(_ message: String, isError: Bool = false) {
        toastTask?.cancel()
        withAnimation(AppTheme.defaultSpring) {
            toast = ToastBanner(message: message, isError: isError)
        }
        toastTask = Task {
            try? await Task.sleep(nanoseconds: 3_200_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(AppTheme.defaultSpring) {
                toast = nil
            }
        }
    }

    // MARK: - Private Filter & Sort

    private func matchesSidebar(skill: SkillRecord) -> Bool {
        switch sidebarSelection ?? .allSkills {
        case .allSkills:
            return true
        case .scope(let cat):
            return skill.scope.category == cat
        case .frequency(let tier):
            return stats(for: skill).tier == tier
        case .disabledSkills:
            return skill.lifecycle == .disabled
        case .agent(let agent):
            return skill.agent == agent
        case .project(let rootPath):
            return skill.scope.project?.rootPath == rootPath
        }
    }

    private func matchesSearch(skill: SkillRecord) -> Bool {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return true }
        if skill.name.lowercased().contains(q) { return true }
        if skill.description.lowercased().contains(q) { return true }
        if skill.skillDirectory.rawPath.lowercased().contains(q) { return true }
        if skill.agent.displayName.lowercased().contains(q) { return true }
        if skill.scope.category.title.lowercased().contains(q) { return true }
        if let proj = skill.scope.project?.name.lowercased(), proj.contains(q) { return true }
        if let plug = skill.pluginName?.lowercased(), plug.contains(q) { return true }
        return false
    }

    private func compareSkills(_ lhs: SkillRecord, _ rhs: SkillRecord) -> Bool {
        let ls = stats(for: lhs)
        let rs = stats(for: rhs)
        switch sortOrder {
        case .frequencyDesc:
            if ls.totalInvocations != rs.totalInvocations {
                return ls.totalInvocations > rs.totalInvocations
            }
            if ls.callsLast30Days != rs.callsLast30Days {
                return ls.callsLast30Days > rs.callsLast30Days
            }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        case .recent30dDesc:
            if ls.callsLast30Days != rs.callsLast30Days {
                return ls.callsLast30Days > rs.callsLast30Days
            }
            if ls.totalInvocations != rs.totalInvocations {
                return ls.totalInvocations > rs.totalInvocations
            }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        case .lastUsedDesc:
            let ld = ls.lastUsedAt ?? .distantPast
            let rd = rs.lastUsedAt ?? .distantPast
            if ld != rd { return ld > rd }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        case .nameAsc:
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        case .sizeDesc:
            if lhs.totalBytes != rhs.totalBytes { return lhs.totalBytes > rhs.totalBytes }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }
}
