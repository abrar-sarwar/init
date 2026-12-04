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

        /// Someone is waiting on an answer.
        public var isRequest: Bool {
            if case .joinRequests = kind {
                return true
            }
            return false
        }

        /// The circle to open, when the update is about one.
        public var circle: InItCore.Circle? {
            switch kind {
            case let .joinRequests(circle, _), let .milestone(circle, _): circle
            case .unreadMessages, .achievement: nil
            }
        }
    }

    public private(set) var items: [Item] = []
    /// Everything that arrived as a notification (server triggers, pushes, in-app banners), newest first.
    public private(set) var history: [InItNotification] = []
    public private(set) var isLoaded = false
    private let dependencies: AppDependencies

    /// Achievements stay in the list for a week after they are earned.
    static let achievementWindow: TimeInterval = 7 * 86_400

    public init(dependencies: AppDependencies) {
        self.dependencies = dependencies
    }

    public func load() async {
        items = await Self.items(dependencies: dependencies)
        history = await dependencies.notificationBook.book(for: dependencies.currentUserID).items
        isLoaded = true
    }

    /// Requests and invitations someone is waiting on, unanswered.
    public var needsYou: [InItNotification] {
        history.filter { $0.kind.awaitsAnswer && $0.kind != .directMessage && $0.kind != .circleMessage && !$0.isRead }
    }

    public var today: [InItNotification] {
        let start = Calendar.current.startOfDay(for: dependencies.dateProvider.now())
        let waiting = Set(needsYou.map(\.id))
        return history.filter { $0.createdAt >= start && !waiting.contains($0.id) }
    }

    public var earlier: [InItNotification] {
        let start = Calendar.current.startOfDay(for: dependencies.dateProvider.now())
        let waiting = Set(needsYou.map(\.id))
        return history.filter { $0.createdAt < start && !waiting.contains($0.id) }
    }

    public var unreadCount: Int {
        history.filter { !$0.isRead }.count
    }

    public func markRead(_ notification: InItNotification) async {
        guard !notification.isRead else { return }
        let now = dependencies.dateProvider.now()
        await dependencies.notificationBook.update(for: dependencies.currentUserID) { $0.markRead([notification.id], at: now) }
        try? await dependencies.notificationRemote?.markRead([notification.id], viewer: dependencies.currentUserID)
        await load()
    }

    public func markAllRead() async {
        let now = dependencies.dateProvider.now()
        await dependencies.notificationBook.update(for: dependencies.currentUserID) { $0.markAllRead(at: now) }
        try? await dependencies.notificationRemote?.markAllRead(viewer: dependencies.currentUserID)
        NotificationCenter.default.post(name: .inItNotificationsChanged, object: nil)
        await load()
    }

    /// Whether the bell gets its dot: something unread in the history, or something derived that needs the person.
    static func needsAttention(_ items: [Item], unread: Int) -> Bool {
        unread > 0 || needsAttention(items)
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
    @Environment(InAppNotificationPresenter.self) private var presenter: InAppNotificationPresenter?
    @State private var routed: RoutedSheet?

    public init(viewModel: NotificationsViewModel, dependencies: AppDependencies) {
        _viewModel = State(initialValue: viewModel)
        self.dependencies = dependencies
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Spacing.sm) {
                    if viewModel.isLoaded, viewModel.items.isEmpty, viewModel.history.isEmpty {
                        EmptyState(
                            .milo(.relaxed),
                            title: "All caught up",
                            message: "Friend requests, circle updates, invitations and wins show up here."
                        )
                        .padding(.top, Spacing.xl)
                    }
                    if viewModel.unreadCount > 0 {
                        HStack {
                            Text("\(viewModel.unreadCount) new").font(Typography.footnoteStrong).foregroundStyle(colors.textPrimary)
                            Spacer()
                            Button("Mark all as read") { Task { await viewModel.markAllRead() } }
                                .font(Typography.footnoteStrong)
                                .foregroundStyle(colors.selected)
                                .accessibilityIdentifier("notifications.markAllRead")
                        }
                    }
                    if !viewModel.needsYou.isEmpty || !viewModel.items.filter(\.isRequest).isEmpty {
                        header("Needs you")
                        ForEach(viewModel.items.filter(\.isRequest)) { derivedRow($0) }
                        ForEach(viewModel.needsYou) { historyRow($0, prominent: true) }
                    }
                    if !viewModel.today.isEmpty || !viewModel.items.filter({ !$0.isRequest }).isEmpty {
                        header("Today")
                        ForEach(viewModel.items.filter { !$0.isRequest }) { derivedRow($0) }
                        ForEach(viewModel.today) { historyRow($0, prominent: false) }
                    }
                    if !viewModel.earlier.isEmpty {
                        header("Earlier")
                        ForEach(viewModel.earlier) { historyRow($0, prominent: false) }
                    }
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
                ToolbarItem(placement: .cancellationAction) {
                    NavigationLink { NotificationSettingsView(dependencies: dependencies) } label: {
                        Image(systemName: "gearshape")
                    }
                    .accessibilityLabel("Notification settings")
                    .accessibilityIdentifier("notifications.settings")
                }
            }
            .navigationDestination(for: InItCore.Circle.self) { circle in
                CircleDetailView(circle: circle, dependencies: dependencies) { Task { await viewModel.load() } }
            }
            .sheet(item: $routed) { RoutedSheetView(sheet: $0, dependencies: dependencies) }
        }
        .task { await viewModel.load() }
        .onReceive(NotificationCenter.default.publisher(for: .inItNotificationsChanged)) { _ in
            Task { await viewModel.load() }
        }
        .accessibilityIdentifier("screen.notifications")
    }

    private func header(_ title: String) -> some View {
        Text(title)
            .font(Typography.label).tracking(Typography.eyebrowTracking).textCase(.uppercase)
            .foregroundStyle(colors.textSecondary)
            .padding(.top, Spacing.sm)
            .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder
    private func derivedRow(_ item: NotificationsViewModel.Item) -> some View {
        if let circle = item.circle {
            NavigationLink(value: circle) { row(item, opens: true) }
                .buttonStyle(.plain)
                .accessibilityIdentifier("notifications.row.\(item.id)")
        } else {
            row(item, opens: false)
                .accessibilityIdentifier("notifications.row.\(item.id)")
        }
    }

    /// One notification from the history: its artwork, what happened, when, whether it's new, and what can be done.
    private func historyRow(_ notification: InItNotification, prominent: Bool) -> some View {
        HStack(alignment: .top, spacing: Spacing.md) {
            NotificationArtworkView(notification: notification, size: Size.miloRow, animated: false)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                HStack(alignment: .firstTextBaseline, spacing: Spacing.xs) {
                    Text(notification.title)
                        .font(Typography.subheadline.weight(notification.isRead ? .medium : .bold))
                        .foregroundStyle(colors.textPrimary)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: Spacing.xs)
                    Text(notification.createdAt, format: .relative(presentation: .named, unitsStyle: .narrow))
                        .font(Typography.caption).foregroundStyle(colors.textTertiary)
                }
                if !notification.body.isEmpty {
                    Text(notification.body).font(Typography.caption).foregroundStyle(colors.textSecondary)
                        .multilineTextAlignment(.leading)
                }
                if notification.kind == .sharedGoal || notification.category == .recommendations {
                    Text("For you").font(Typography.label).foregroundStyle(colors.selected)
                }
                if !notification.actions.isEmpty, !notification.isRead {
                    HStack(spacing: Spacing.xs) {
                        ForEach(notification.actions, id: \.self) { action in
                            Button(action.title) {
                                Task {
                                    await presenter?.perform(action, on: notification)
                                    await viewModel.markRead(notification)
                                }
                            }
                            .font(Typography.footnoteStrong)
                            .buttonStyle(.inIt(action == notification.actions.first ? .primary : .secondary))
                            .controlSize(.small)
                            .accessibilityIdentifier("notifications.action.\(action.rawValue)")
                        }
                    }
                    .padding(.top, Spacing.xxs)
                }
            }
        }
        .padding(Spacing.md)
        .background(
            notification.isRead ? colors.surface : colors.surfaceTinted,
            in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
        )
        .overlay(alignment: .topLeading) {
            if !notification.isRead {
                Circle().fill(colors.selected).frame(width: Size.newDot, height: Size.newDot)
                    .offset(x: Spacing.xs, y: Spacing.xs)
                    .accessibilityHidden(true)
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                .strokeBorder(prominent ? colors.selected.opacity(0.4) : colors.border, lineWidth: Size.hairline)
        )
        .contentShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        .onTapGesture { open(notification) }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(notification.isRead ? "" : "New. ")\(notification.title). \(notification.body)")
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("notifications.history.\(notification.id)")
    }

    private func open(_ notification: InItNotification) {
        Task {
            await viewModel.markRead(notification)
            guard let destination = notification.destination, destination != .notifications else { return }
            if case let .sheet(sheet) = await NotificationRoute.resolve(destination, dependencies: dependencies) {
                routed = sheet
            }
        }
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
