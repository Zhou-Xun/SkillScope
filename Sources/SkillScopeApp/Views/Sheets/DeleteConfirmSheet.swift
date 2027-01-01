import SwiftUI
import SkillScopeCore

struct DeleteConfirmSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    let records: [SkillRecord]

    private var deletable: [SkillRecord] {
        records.filter(\.mutability.canDelete)
    }

    private var readOnlySkipped: [SkillRecord] {
        records.filter(\.mutability.isReadOnly)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "trash.circle.fill")
                    .font(.system(size: 28))
                    .foregroundStyle(.red)
                VStack(alignment: .leading, spacing: 2) {
                    Text("确认删除 \(deletable.count) 个技能？")
                        .font(.system(size: 16, weight: .bold))
                    Text("真实技能目录会移到 macOS 废纸篓（可随时还原）；软链接仅移除链接本身，不删除目标目录。")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
            }

            List {
                ForEach(deletable) { rec in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(rec.name)
                                .font(.system(size: 13, weight: .semibold))
                            ScopeBadge(category: rec.scope.category, compact: true)
                            Spacer()
                            Text(rec.mutability.isSymlink ? "移除软链接" : "移到废纸篓")
                                .font(.system(size: 11))
                                .foregroundStyle(rec.mutability.isSymlink ? .purple : .red)
                        }
                        Text(rec.skillDirectory.displayPath)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 2)
                }
            }
            .listStyle(.bordered)
            .frame(minHeight: 120, maxHeight: 240)

            if !readOnlySkipped.isEmpty {
                Text("将自动跳过 \(readOnlySkipped.count) 个系统内置只读技能（不受本次删除影响）。")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("移到废纸篓 (\(deletable.count))", role: .destructive) {
                    store.confirmDelete(records)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .disabled(deletable.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 520)
    }
}
