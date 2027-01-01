import SwiftUI
import SkillScopeCore

enum AppTheme {
    static let defaultSpring = Animation.spring(response: 0.32, dampingFraction: 1.0)

    static func color(for scope: ScopeCategory) -> Color {
        switch scope {
        case .projectUser:
            return Color(nsColor: .systemOrange)
        case .projectGroup:
            return Color(nsColor: .systemTeal)
        case .allUsers:
            return Color(nsColor: .systemIndigo)
        }
    }

    static func color(for tier: FrequencyTier) -> Color {
        switch tier {
        case .frequent:
            return Color(nsColor: .systemGreen)
        case .regular:
            return Color(nsColor: .systemBlue)
        case .occasional:
            return Color(nsColor: .systemOrange)
        case .unused:
            return Color(nsColor: .secondaryLabelColor)
        }
    }

    static func color(for source: UsageSourceKind) -> Color {
        switch source {
        case .cursor: return Color(nsColor: .systemBlue)
        case .codex: return Color(nsColor: .systemGreen)
        case .antigravity: return Color(nsColor: .systemPurple)
        case .claude: return Color(nsColor: .systemOrange)
        }
    }

    static func formatBytes(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowedUnits = [.useBytes, .useKB, .useMB]
        return formatter.string(fromByteCount: bytes)
    }

    static func formatRelativeDate(_ date: Date?) -> String {
        guard let date else { return "未使用" }
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.unitsStyle = .abbreviated
        return formatter.localizedString(for: date, relativeTo: Date())
    }

    static func formatExactDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.string(from: date)
    }
}

struct ScopeBadge: View {
    let category: ScopeCategory
    var compact: Bool = false

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: category.symbolName)
                .font(.system(size: compact ? 9.5 : 10.5, weight: .semibold))
            Text(category.title)
                .font(.system(size: compact ? 10.5 : 11.5, weight: .medium))
        }
        .padding(.horizontal, compact ? 6 : 8)
        .padding(.vertical, compact ? 2 : 3)
        .foregroundStyle(AppTheme.color(for: category))
        .background(
            Capsule()
                .fill(AppTheme.color(for: category).opacity(0.14))
        )
    }
}

struct StatusPill: View {
    let text: String
    let icon: String?
    let color: Color

    var body: some View {
        HStack(spacing: 4) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
            }
            Text(text)
                .font(.system(size: 11, weight: .medium))
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 2.5)
        .foregroundStyle(color)
        .background(
            Capsule()
                .fill(color.opacity(0.13))
        )
    }
}

struct SurfaceCard<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        content()
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 11)
                    .fill(Color(nsColor: .controlBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
            )
    }
}
