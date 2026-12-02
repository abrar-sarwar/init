import Foundation
import InItCore
import InItDesignSystem
import Observation
import SwiftUI

@MainActor
@Observable
public final class MessagesViewModel {
    public struct Conversation: Identifiable, Sendable {
        public let circle: InItCore.Circle
        public let latest: CircleMessage?
        public let role: CircleMembershipRole
        public let unread: Int?
        public let isPinned: Bool

        public var id: CircleID {
            circle.id
        }
    }

    public var query = ""
    public private(set) var state: LoadState<[Conversation]> = .idle
    private let dependencies: AppDependencies

    public init(dependencies: AppDependencies) {
        self.dependencies = dependencies
    }

    public var hasUnread: Bool {
        state.value?.contains { ($0.unread ?? 0) > 0 } ?? false
    }

    public func setPinned(_ conversation: Conversation, to pinned: Bool) async {
        let inbox = dependencies.messages as? any MessageInboxMetadataProviding
        await inbox?.setPinned(pinned, in: conversation.id, viewer: dependencies.currentUserID)
        await load()
    }

    public func load() async {
        guard let manager = dependencies.circleManager, let messages = dependencies.messages else {
            state = .loaded([])
            return
        }
        let viewer = dependencies.currentUserID
        do {
            let hidden = await dependencies.blocks.hidden(from: viewer)
            let circles = try await manager.circles(containing: viewer)
            var conversations: [Conversation] = []
            for circle in circles {
                guard case .member = await manager.membership(of: viewer, in: circle.id) else { continue }
                let recent: [CircleMessage]
                do {
                    recent = try await messages.messages(in: circle.id, viewer: viewer, before: nil, limit: 100)
                } catch MessageError.notMember {
                    continue
                }
                guard case let .member(role) = await manager.membership(of: viewer, in: circle.id) else { continue }
                let visible = recent.filter {
                    !$0.isDeleted && !hidden.contains($0.authorID) && ($0.cheerRecipientID.map { !hidden.contains($0) } ?? true)
                }
                let inbox = messages as? any MessageInboxMetadataProviding
                let preference = await inbox?.conversationPreference(for: circle.id, viewer: viewer)
                guard await manager.membership(of: viewer, in: circle.id).isMember else { continue }
                let unread = preference?.lastReadAt.map { lastRead in
                    visible.count { $0.sentAt > lastRead && $0.authorID != viewer }
                }
                conversations.append(Conversation(
                    circle: circle,
                    latest: visible.last,
                    role: role,
                    unread: unread,
                    isPinned: preference?.isPinned ?? false
                ))
            }
            state = .loaded(conversations.sorted {
                ($0.latest?.sentAt ?? .distantPast, $0.circle.name) > ($1.latest?.sentAt ?? .distantPast, $1.circle.name)
            })
        } catch {
            state = .failed(message: "Couldn't load your conversations. Try again.")
        }
    }
}

@MainActor
struct MessagesShortcut: View {
    let dependencies: AppDependencies
    var overlayStyle = false
    @State private var presented = false
    @State private var hasUnread = false
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colors) private var colors
    let isActive: Bool
    let onPresentationChange: (Bool) -> Void

    init(
        dependencies: AppDependencies,
        overlayStyle: Bool = false,
        isActive: Bool = true,
        onPresentationChange: @escaping (Bool) -> Void = { _ in }
    ) {
        self.dependencies = dependencies
        self.overlayStyle = overlayStyle
        self.isActive = isActive
        self.onPresentationChange = onPresentationChange
    }

    private func refresh() async {
        let inbox = MessagesViewModel(dependencies: dependencies)
        await inbox.load()
        hasUnread = inbox.hasUnread
    }

    var body: some View {
        Button { presented = true } label: {
            Image(systemName: "bubble.left.and.bubble.right")
        }
        .buttonStyle(RoundIconButtonStyle(overlayStyle ? .soft : .primary))
        .overlay(alignment: .topTrailing) {
            if hasUnread {
                Circle().fill(colors.danger).frame(width: Spacing.sm, height: Spacing.sm)
                    .accessibilityHidden(true)
            }
        }
        .accessibilityLabel(hasUnread ? "Messages, unread conversations" : "Messages")
        .accessibilityIdentifier("messages.open")
        .task(id: isActive) {
            if isActive {
                await refresh()
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if isActive, phase == .active {
                Task { await refresh() }
            }
        }
        .onChange(of: presented) { _, visible in onPresentationChange(visible) }
        .sheet(isPresented: $presented, onDismiss: { Task { await refresh() } }) {
            MessagesView(dependencies: dependencies)
        }
    }
}

@MainActor
struct MessagesView: View {
    let dependencies: AppDependencies
    @State private var viewModel: MessagesViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colors) private var colors
    @State private var directConversations: [DirectConversation] = []

    init(dependencies: AppDependencies) {
        self.dependencies = dependencies
        _viewModel = State(initialValue: MessagesViewModel(dependencies: dependencies))
    }

    private func loadDirect() async {
        guard let repository = dependencies.directMessages else { return }
        let hidden = await dependencies.blocks.hidden(from: dependencies.currentUserID)
        let visible = await ((try? repository.conversations(viewer: dependencies.currentUserID)) ?? [])
            .filter { !hidden.contains($0.other.id) }
        // The conversation list knows a name and a handle; the server tells this viewer a friend's frame separately.
        let worn = await Dictionary(
            uniqueKeysWithValues: ((try? dependencies.profiles.profiles(for: visible.map(\.other.id))) ?? []).map { ($0.id, $0) }
        )
        directConversations = visible.map { conversation in
            guard let profile = worn[conversation.other.id] else { return conversation }
            return DirectConversation(
                id: conversation.id, other: conversation.other.wearing(profile), lastBody: conversation.lastBody,
                lastAt: conversation.lastAt, lastFromViewer: conversation.lastFromViewer
            )
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                if !directConversations.isEmpty {
                    LazyVStack(alignment: .leading, spacing: Spacing.sm) {
                        SectionHeader("Friends")
                        ForEach(directConversations) { conversation in
                            NavigationLink { DirectChatView(friend: conversation.other, dependencies: dependencies) } label: {
                                Card(padding: Spacing.md) {
                                    HStack(spacing: Spacing.md) {
                                        FriendAvatar(person: conversation.other, presence: nil)
                                        VStack(alignment: .leading, spacing: Spacing.xxs) {
                                            Text(conversation.other.displayName).font(Typography.bodyEmphasis)
                                                .foregroundStyle(colors.textPrimary)
                                            Text(conversation.lastBody
                                                .map { (conversation.lastFromViewer ? "You: " : "") + $0 } ?? "Say hi")
                                                .font(Typography.caption).foregroundStyle(colors.textSecondary).lineLimit(1)
                                        }
                                        Spacer(minLength: 0)
                                        if let at = conversation.lastAt {
                                            Text(at, style: .relative).font(Typography.caption).foregroundStyle(colors.textSecondary)
                                        }
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("messages.direct.\(conversation.other.handle)")
                        }
                    }
                    .padding([.horizontal, .top], Spacing.screenMargin)
                }
                LoadStateView(viewModel.state, retry: viewModel.load) { conversations in
                    if conversations.isEmpty {
                        EmptyState(
                            .emptyPod,
                            title: "Your Circle chats go here",
                            message: "Discover a Circle in the Circles tab to get started."
                        )
                    } else {
                        let matching = conversations.filter {
                            viewModel.query.isEmpty || $0.circle.name.localizedCaseInsensitiveContains(viewModel.query)
                        }
                        if matching.isEmpty {
                            EmptyState(.search, title: "No matching conversations", message: "Try another Circle name.")
                        }
                        conversationSection("Pinned", matching.filter(\.isPinned))
                        conversationSection("Recent", matching.filter { !$0.isPinned })
                    }
                }
                .padding(Spacing.screenMargin)
            }
            .background(colors.background)
            .navigationTitle("Messages")
            .searchable(text: $viewModel.query, prompt: "Search conversations")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    NavigationLink { FriendsView(dependencies: dependencies) } label: { Label("Friends", systemImage: "person.2") }
                        .accessibilityIdentifier("messages.friends")
                }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .refreshable { await viewModel.load() }
            .task { await viewModel.load() }
            .task { await loadDirect() }
            .accessibilityIdentifier("screen.messages")
        }
    }

    @ViewBuilder
    private func conversationSection(_ title: String, _ conversations: [MessagesViewModel.Conversation]) -> some View {
        if !conversations.isEmpty {
            LazyVStack(alignment: .leading, spacing: Spacing.sm) {
                SectionHeader(title)
                ForEach(conversations) { conversation in
                    NavigationLink {
                        CircleChatView(viewModel: CircleChatViewModel(
                            circle: conversation.circle,
                            canAnnounce: conversation.role != .member,
                            dependencies: dependencies
                        ))
                    } label: {
                        row(conversation)
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button(conversation.isPinned ? "Unpin" : "Pin", systemImage: conversation.isPinned ? "pin.slash" : "pin") {
                            Task { await viewModel.setPinned(conversation, to: !conversation.isPinned) }
                        }
                    }
                }
            }
        }
    }

    private func row(_ conversation: MessagesViewModel.Conversation) -> some View {
        Card(padding: Spacing.md) {
            HStack(spacing: Spacing.md) {
                CircleAvatar(conversation.circle, size: .row)
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(conversation.circle.name).font(Typography.bodyEmphasis).foregroundStyle(colors.textPrimary)
                    Text(conversation.latest?.text ?? "Start a conversation")
                        .font(Typography.caption).foregroundStyle(colors.textSecondary).lineLimit(1)
                }
                Spacer()
                if let count = conversation.unread, count > 0 {
                    Chip(count > 99 ? "99+" : count.formatted(), tone: .accent)
                        .accessibilityLabel("\(count) unread messages")
                }
                if let message = conversation.latest {
                    Text(message.sentAt, style: .relative).font(Typography.caption).foregroundStyle(colors.textSecondary)
                }
            }
        }
    }
}
