import SwiftUI
import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}

@main
struct SkillScopeApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var store = AppStore()

    var body: some Scene {
        WindowGroup("SkillScope") {
            ContentView()
                .environmentObject(store)
                .frame(minWidth: 980, minHeight: 620)
                .task {
                    await runPreviewSnapshotIfRequested(store: store)
                }
        }
        .defaultSize(width: 1280, height: 820)
        .windowToolbarStyle(.unified(showsTitle: true))
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("新建技能…") {
                    store.showCreateSheet = true
                }
                .keyboardShortcut("n", modifiers: .command)

                Button("添加监控项目…") {
                    store.promptAndAddProject()
                }
                .keyboardShortcut("o", modifiers: [.command, .shift])
            }

            CommandMenu("技能") {
                Button("重新扫描技能与使用记录") {
                    store.refreshAll()
                }
                .keyboardShortcut("r", modifiers: .command)

                Divider()

                Button("切换所选技能作用域…") {
                    store.requestChangeScope(store.selectedSkills)
                }
                .disabled(store.selectedSkills.isEmpty)

                Button("停用 / 启用所选技能") {
                    store.toggleLifecycle(for: store.selectedSkills)
                }
                .disabled(store.selectedSkills.filter(\.mutability.canToggleLifecycle).isEmpty)

                Button("移到废纸篓…") {
                    store.requestDelete(store.selectedSkills)
                }
                .keyboardShortcut(.delete, modifiers: .command)
                .disabled(store.selectedSkills.filter(\.mutability.canDelete).isEmpty)
            }
        }
    }

    @MainActor
    private func runPreviewSnapshotIfRequested(store: AppStore) async {
        let args = CommandLine.arguments
        guard let idx = args.firstIndex(of: "--render-preview"), idx + 1 < args.count else {
            return
        }
        let outDir = URL(fileURLWithPath: args[idx + 1], isDirectory: true)
        try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        // Wait until inventory and usage finish scanning (up to 20s)
        for _ in 0..<200 {
            if !store.isScanningInventory && !store.isScanningUsage && !store.inventory.skills.isEmpty {
                break
            }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        try? await Task.sleep(nanoseconds: 400_000_000)

        captureWindow(to: outDir.appendingPathComponent("01-overview.png"))

        // Select the most-used skill to verify Detail Inspector + Swift Charts
        if let top = store.filteredSkills.first {
            store.selectedSkillIDs = [top.id]
            try? await Task.sleep(nanoseconds: 600_000_000)
            captureWindow(to: outDir.appendingPathComponent("02-detail.png"))
        }

        NSApp.terminate(nil)
    }

    @MainActor
    private func captureWindow(to url: URL) {
        guard let window = NSApp.windows.first(where: { $0.isVisible }) ?? NSApp.windows.first,
              let contentView = window.contentView else {
            return
        }
        contentView.layoutSubtreeIfNeeded()
        let bounds = contentView.bounds
        guard bounds.width > 0, bounds.height > 0,
              let rep = contentView.bitmapImageRepForCachingDisplay(in: bounds) else {
            return
        }
        contentView.cacheDisplay(in: bounds, to: rep)
        if let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: url, options: .atomic)
        }
    }
}
