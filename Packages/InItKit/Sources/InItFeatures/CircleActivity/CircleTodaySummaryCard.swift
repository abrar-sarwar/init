import InItCore
import InItDesignSystem
import InItFixtures
import SwiftUI

/// How a circle's picture is drawn. The circle-identity work provides `CircleAvatar(circle, size:)`; until
/// it is integrated this draws the circle's initial. Wiring it in is one line at the call site:
/// `CircleAvatarSlot { id, name, size in AnyView(CircleAvatar(...)) }`.
public struct CircleAvatarSlot: Sendable {
    public var make: @MainActor @Sendable (_ circleID: CircleID, _ name: String, _ size: CGFloat) -> AnyView

    public init(make: @escaping @MainActor @Sendable (_ circleID: CircleID, _ name: String, _ size: CGFloat) -> AnyView) {
        self.make = make
    }

    /// The fallback: the circle's first letter in a round avatar.
    public static let monogram = CircleAvatarSlot { _, name, size in
        AnyView(Avatar(initials: String(name.prefix(1)).uppercased(), size: size))
    }
}

/// One circle on Today: who is in it, how today is going, what's running and what just happened.
/// Compact on purpose: one tap opens the circle. Entry point for integration: render one per
/// `CircleTodaySummaryViewModel` entry and hand the tap to the circle's detail screen.
public struct CircleTodaySummaryCard: View {
    private let summary: CircleTodaySummary
    private let names: [UserID: String]
    private let avatar: CircleAvatarSlot
    private let onOpen: () -> Void
    @Environment(\.colors) private var colors

    public init(
        summary: CircleTodaySummary,
        names: [UserID: String] = [:],
        avatar: CircleAvatarSlot = .monogram,
        onOpen: @escaping () -> Void = {}
    ) {
        self.summary = summary
        self.names = names
        self.avatar = avatar
        self.onOpen = onOpen
    }

    public var body: some View {
        Button(action: onOpen) {
            Card(padding: Spacing.md) {
                VStack(alignment: .leading, spacing: Spacing.sm) {
                    HStack(spacing: Spacing.md) {
                        avatar.make(summary.circleID, summary.name, Size.iconBadge)
                        VStack(alignment: .leading, spacing: Spacing.xxs) {
                            HStack(spacing: Spacing.xs) {
                                Text(summary.name).font(Typography.headline).foregroundStyle(colors.textPrimary).lineLimit(1)
                                if summary.unreadCount > 0 {
                                    Text("\(min(summary.unreadCount, 99))")
                                        .font(Typography.label).foregroundStyle(colors.textOnAccent)
                                        .padding(.horizontal, Spacing.xs + Spacing.xxs).padding(.vertical, Spacing.xxs)
                                        .background(colors.accentStrong, in: Capsule())
                                        .accessibilityLabel("\(summary.unreadCount) unread")
                                }
                            }
                            members
                        }
                        Spacer(minLength: 0)
                        if let progress = summary.dailyProgress {
                            ProgressRing(progress: progress, size: Size.iconBadge, lineWidth: Spacing.xs + Spacing.xxs)
                        }
                    }
                    ForEach(summary.activeCommitments.prefix(2)) { line in
                        HStack(spacing: Spacing.sm) {
                            Image(systemName: line.mode.challengeKind.symbolName).foregroundStyle(colors.accentStrong)
                                .accessibilityHidden(true)
                            Text(line.title).font(Typography.callout).foregroundStyle(colors.textPrimary).lineLimit(1)
                            Spacer(minLength: 0)
                            ProgressBar(progress: line.fraction).frame(width: Size.iconBadge + Spacing.lg)
                        }
                    }
                    if let latest = summary.recentAccomplishments.first {
                        Text(accomplishment(latest)).font(Typography.caption).foregroundStyle(colors.textSecondary).lineLimit(1)
                    }
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens the circle")
        .accessibilityIdentifier("today.circle.\(summary.name)")
    }

    private var members: some View {
        HStack(spacing: -Spacing.sm) {
            ForEach(summary.memberIDs.prefix(4), id: \.self) { id in
                Avatar(initials: String((names[id] ?? "?").prefix(1)), size: Size.miloInline + Spacing.sm)
                    .overlay(Circle().stroke(colors.surface, lineWidth: Spacing.xxs))
            }
            if summary.memberCount > 4 {
                Text("+\(summary.memberCount - 4)").font(Typography.caption).foregroundStyle(colors.textSecondary).padding(
                    .leading,
                    Spacing.md
                )
            }
        }
        .accessibilityHidden(true)
    }

    private func accomplishment(_ item: CircleTodaySummary.Accomplishment) -> String {
        let who = item.actorName ?? "The circle"
        switch item.kind {
        case .memberCompletedCommitment: return "\(who) kept \(item.title.map { "“\($0)”" } ?? "a commitment")"
        case .milestoneReached: return "Reached \(item.milestonePercent.map { "\($0)%" } ?? "a milestone")\(item.title.map { " of “\($0)”" } ?? "")"
        case .challengeCompleted: return "Completed \(item.title.map { "“\($0)”" } ?? "a commitment")"
        case .challengeStarted: return "\(item.title.map { "“\($0)”" } ?? "A commitment") started"
        case .achievementUnlocked: return "\(who) unlocked \(item.title.map { "“\($0)”" } ?? "an achievement")"
        case .focusSessionCompleted: return "\(who) finished a focus session"
        case .memberJoined: return "\(who) joined"
        }
    }
}

#if os(iOS)
    #Preview("Today circle") {
        ScrollView {
            CircleTodaySummaryCardPreview()
        }
        .padding(Spacing.screenMargin)
        .theme(.matcha)
    }

    private struct CircleTodaySummaryCardPreview: View {
        @State private var model = CircleTodaySummaryViewModel(dependencies: .preview)

        var body: some View {
            VStack(spacing: Spacing.md) {
                ForEach(model.state.value ?? []) { summary in
                    CircleTodaySummaryCard(summary: summary, names: model.names)
                }
            }
            .task { await model.load() }
        }
    }
#endif
