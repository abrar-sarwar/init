import InItCore
import InItDesignSystem
import Observation
import SwiftUI

/// What is new for the person inside the app, gathered from what is actually there: requests to
/// join circles they run, milestones their circles reached, unread circle messages and recent
/// achievements. These are in-app updates; nothing here is a push notification.
@MainActor
@Observable
public final class NotificationsViewModel {
    public struct Item: Identifiable, Sendable, Hashable {
        public enum Kind: Sendable, Hashable {
            case joinRequests(InItCore.Circle, count: Int)
            case milestone(InItCore.Circle, CircleMilestone)
            case unreadMessages
            case achievement(Achievement)
        }

        public let id: String
        public let kind: Kind
        public let title: String
        public let detail: String
        public let symbolName: String

        /// The circle to open, when the update is about one.
        public var circle: InItCore.Circle? {
            switch kind {
            case let .joinRequests(circle, _), let .milestone(circle, _): circle
            case .unreadMessages, .achievement: nil
            }
        }
    }

    public private(set) var items: [Item] = []
    public private(set) var isLoaded = false
    private let dependencies: AppDependencies

    /// Achievements stay in the list for a week after they are earned.
    static let achievementWindow: TimeInterval = 7 * 86_400

    public init(dependencies: AppDependencies) {
        self.dependencies = dependencies
    }

    public func load() async {
        items = await Self.items(dependencies: dependencies)
        isLoaded = true
    }

    static func items(dependencies: AppDependencies) async -> [Item] {
        let me = dependencies.currentUserID
        let now = dependencies.dateProvider.now()
        var result: [Item] = []
        let circles = await (try? dependencies.circles.circles(containing: me)) ?? []
        let collective = CollectiveService(dependencies: dependencies)
        for circle in circles {
            if let manager = dependencies.circleManager, case let .member(role) = await manager.membership(of: me, in: circle.id),
               role == .owner || role == .admin {
                let pending = await manager.pendingRequests(for: circle.id, requestedBy: me)
                if !pending.isEmpty {
                    result.append(Item(
                        id: "requests|\(circle.id)",
                        kind: .joinRequests(circle, count: pending.count),
                        title: pending
                            .count == 1 ? "Someone asked to join \(circle.name)" : "\(pending.count) people asked to join \(circle.name)",
                        detail: "Open the circle to answer.",
                        symbolName: "person.badge.plus"
                    ))
                }
            }
            // Looking at the list does not use the milestones up: opening the circle does.
            for milestone in await collective.state(for: circle, acknowledging: false)?.newMilestones ?? [] {
                result.append(Item(
                    id: "milestone|\(circle.id)|\(milestone.id)",
                    kind: .milestone(circle, milestone),
                    title: "\(circle.name): \(milestone.title)",
                    detail: milestone.detail,
                    symbolName: "leaf"
                ))
            }
        }
        if dependencies.messages != nil {
            let inbox = MessagesViewModel(dependencies: dependencies)
            await inbox.load()
            if inbox.hasUnread {
                result.append(Item(
                    id: "messages",
                    kind: .unreadMessages,
                    title: "Unread messages in your circles",
                    detail: "Open Messages from the top of Today.",
                    symbolName: "bubble.left.and.bubble.right"
                ))
            }
        }
        for earned in await dependencies.achievements.earned(for: me).sorted(by: { $0.earnedAt > $1.earnedAt })
            where now.timeIntervalSince(earned.earnedAt) <= achievementWindow {
            guard let achievement = AchievementCatalog.achievement(earned.achievementID) else { continue }
            result.append(Item(
                id: "achievement|\(achievement.id)",
                kind: .achievement(achievement),
                title: "Earned: \(achievement.title)",
                detail: achievement.detail,
                symbolName: achievement.symbolName
            ))
        }
        return result
    }

    /// Whether anything needs the person: a request to answer, a milestone to see, or unread messages.
    /// A recent achievement alone does not light the bell; Today already celebrates those.
    static func needsAttention(_ items: [Item]) -> Bool {
        items.contains { item in
            if case .achievement = item.kind {
                return false
            }
            return true
        }
    }
}

@MainActor
public struct NotificationsView: View {
    @State private var viewModel: NotificationsViewModel
    private let dependencies: AppDependencies
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colors) private var colors

    public init(viewModel: NotificationsViewModel, dependencies: AppDependencies) {
        _viewModel = State(initialValue: viewModel)
        self.dependencies = dependencies
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.sm) {
                    if viewModel.isLoaded, viewModel.items.isEmpty {
                        EmptyState(
                            .milo(.relaxed),
                            title: "All caught up",
                            message: "Requests to join your circles, circle milestones and unread messages show up here."
                        )
                        .padding(.top, Spacing.xl)
                    }
                    ForEach(viewModel.items) { item in
                        if let circle = item.circle {
                            NavigationLink(value: circle) { row(item, opens: true) }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("notifications.row.\(item.id)")
                        } else {
                            row(item, opens: false)
                                .accessibilityIdentifier("notifications.row.\(item.id)")
                        }
                    }
                    Text("These are updates inside the app. Push notifications aren't part of this build yet.")
                        .font(Typography.caption).foregroundStyle(colors.textTertiary)
                        .padding(.top, Spacing.sm)
                }
                .padding(.horizontal, Spacing.screenMargin)
                .padding(.vertical, Spacing.md)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(colors.background)
            .navigationTitle("Notifications")
            .inlineTitle()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.accessibilityIdentifier("notifications.done")
                }
            }
            .navigationDestination(for: InItCore.Circle.self) { circle in
                CircleDetailView(circle: circle, dependencies: dependencies) { Task { await viewModel.load() } }
            }
        }
        .task { await viewModel.load() }
        .accessibilityIdentifier("screen.notifications")
    }

    private func row(_ item: NotificationsViewModel.Item, opens: Bool) -> some View {
        HStack(alignment: .center, spacing: Spacing.md) {
            if let circle = item.circle {
                CircleAvatar(circle, size: .row)
            } else {
                IconBadge(systemImage: item.symbolName, tint: .mint, size: Size.iconBadge - Spacing.sm)
            }
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(item.title).font(Typography.subheadline.weight(.semibold)).foregroundStyle(colors.textPrimary)
                    .multilineTextAlignment(.leading)
                Text(item.detail).font(Typography.caption).foregroundStyle(colors.textSecondary).multilineTextAlignment(.leading)
            }
            Spacer(minLength: 0)
            if opens {
                Image(systemName: "chevron.right").font(Typography.footnote.weight(.bold)).foregroundStyle(colors.textTertiary)
            }
        }
        .padding(Spacing.md)
        .background(colors.surface, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.md, style: .continuous).strokeBorder(colors.border, lineWidth: Size.hairline))
        .contentShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
    }
}
