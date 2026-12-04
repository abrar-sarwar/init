import InItCore
import InItDesignSystem
import SwiftUI

@MainActor
@Observable
public final class CircleChatViewModel {
    public private(set) var messages: [CircleMessage] = []
    public private(set) var authors: [UserID: UserProfile] = [:]
    public private(set) var errorMessage: String?
    /// The viewer stopped being a member while the chat was open.
    public private(set) var hasLeft = false
    public var draft = ""
    public var replyingTo: CircleMessage?
    public var composeAnnouncement = false
    public let circle: InItCore.Circle
    public let canAnnounce: Bool
    private let dependencies: AppDependencies
    private var streamTask: Task<Void, Never>?
    private var membershipTask: Task<Void, Never>?

    public init(circle: InItCore.Circle, canAnnounce: Bool, dependencies: AppDependencies) {
        self.circle = circle
        self.canAnnounce = canAnnounce
        self.dependencies = dependencies
    }

    public var me: UserID {
        dependencies.currentUserID
    }

    public func start() {
        guard streamTask == nil, !hasLeft, let repo = dependencies.messages, let manager = dependencies.circleManager else { return }
        let circleID = circle.id
        let userID = me
        if let observer = manager as? any CircleMembershipObserving {
            membershipTask = Task { [weak self] in
                for await status in await observer.membershipChanges(of: userID, in: circleID) where !status.isMember {
                    guard !Task.isCancelled else { return }
                    self?.closeRevokedConversation()
                    return
                }
            }
        }
        streamTask = Task { [weak self] in
            guard await manager.membership(of: userID, in: circleID).isMember else {
                guard !Task.isCancelled else { return }
                self?.closeRevokedConversation()
                return
            }
            for await batch in repo.updates(in: circleID) {
                guard let self, !Task.isCancelled else { return }
                // The chat belongs to current members. If this person left or was removed while it
                // was open, what was loaded is cleared and nothing further is shown.
                guard await manager.membership(of: userID, in: circleID).isMember else {
                    closeRevokedConversation()
                    return
                }
                // People blocked in either direction are not shown here either.
                let hidden = await dependencies.blocks.hidden(from: me)
                guard !hasLeft, !Task.isCancelled else { return }
                messages = batch.compactMap { message in
                    guard !hidden.contains(message.authorID),
                          message.cheerRecipientID.map({ !hidden.contains($0) }) ?? true else { return nil }
                    var visible = message
                    visible.reactions = message.reactions.compactMapValues { users in
                        let allowed = users.filter { !hidden.contains($0) }
                        return allowed.isEmpty ? nil : allowed
                    }
                    return visible
                }
                if let replyingTo {
                    self.replyingTo = messages.first { $0.id == replyingTo.id }
                }
                authors = authors.filter { !hidden.contains($0.key) }
                await resolveAuthors()
                if !Task.isCancelled, !hasLeft, let latest = messages.last?.sentAt,
                   let inbox = repo as? any MessageInboxMetadataProviding {
                    await inbox.markRead(through: latest, in: circleID, viewer: userID)
                }
            }
        }
    }

    private func closeRevokedConversation() {
        messages = []
        authors = [:]
        replyingTo = nil
        draft = ""
        hasLeft = true
        stop()
    }

    public func stop() {
        membershipTask?.cancel()
        membershipTask = nil
        streamTask?.cancel()
        streamTask = nil
    }

    private func resolveAuthors() async {
        let missing = Set(messages.map(\.authorID)).subtracting(authors.keys)
        guard !missing.isEmpty else { return }
        let profiles = await (try? dependencies.profiles.profiles(for: Array(missing))) ?? []
        guard !hasLeft, !Task.isCancelled else { return }
        for profile in profiles {
            authors[profile.id] = profile
        }
    }

    public func send() async {
        guard !hasLeft, let repo = dependencies.messages else { return }
        let message = CircleMessage(
            circleID: circle.id,
            authorID: me,
            text: draft,
            kind: composeAnnouncement ? .announcement : .message,
            replyTo: replyingTo?.id
        )
        do {
            try await repo.send(message)
            draft = ""
            replyingTo = nil
            composeAnnouncement = false
            errorMessage = nil
        } catch let error as MessageError {
            errorMessage = error.errorDescription
        } catch {
            errorMessage = "Couldn't send that."
        }
    }

    public func react(_ message: CircleMessage, _ emoji: String) async {
        try? await dependencies.messages?.toggleReaction(messageID: message.id, emoji: emoji, by: me)
    }

    public func delete(_ message: CircleMessage) async {
        try? await dependencies.messages?.delete(messageID: message.id, by: me)
    }

    public func message(for id: MessageID?) -> CircleMessage? {
        id.flatMap { target in messages.first { $0.id == target } }
    }

    public func clearError() {
        errorMessage = nil
    }
}

@MainActor
public struct CircleChatView: View {
    @State private var viewModel: CircleChatViewModel
    @Environment(\.colors) private var colors
    @FocusState private var composing: Bool

    public init(viewModel: CircleChatViewModel) {
        _viewModel = State(initialValue: viewModel)
    }

    public var body: some View {
        VStack(spacing: 0) {
            if let motd = viewModel.circle.messageOfTheDay {
                motdBar(motd)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: Spacing.sm) {
                        if viewModel.hasLeft {
                            EmptyState(
                                .emptyPod,
                                title: "You're no longer in this circle",
                                message: "Its chat is for members. You can ask to join again from the circle's page."
                            )
                            .padding(.top, Spacing.xxl)
                            .accessibilityIdentifier("chat.left")
                        } else if viewModel.messages.isEmpty {
                            EmptyState(
                                systemImage: "bubble.left.and.bubble.right",
                                title: "Say hi",
                                message: "This is the start of \(viewModel.circle.name). Share what you're working on today."
                            )
                            .padding(.top, Spacing.xxl)
                        }
                        ForEach(viewModel.messages) { message in
                            MessageBubble(
                                message: message,
                                author: viewModel.authors[message.authorID],
                                isMine: message.authorID == viewModel.me,
                                replyTarget: viewModel.message(for: message.replyTo),
                                replyAuthor: viewModel.message(for: message.replyTo).flatMap { viewModel.authors[$0.authorID] },
                                me: viewModel.me
                            ) { emoji in
                                Task { await viewModel.react(message, emoji) }
                            } onReply: {
                                viewModel.replyingTo = message
                                composing = true
                            } onDelete: {
                                Task { await viewModel.delete(message) }
                            }
                            .id(message.id)
                        }
                    }
                    .padding(.horizontal, Spacing.lg)
                    .padding(.vertical, Spacing.md)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: viewModel.messages.count) { _, _ in
                    if let last = viewModel.messages.last {
                        withAnimation { proxy.scrollTo(last.id, anchor: .bottom) }
                    }
                }
                .onAppear {
                    if let last = viewModel.messages.last {
                        proxy.scrollTo(last.id, anchor: .bottom)
                    }
                }
            }
            if !viewModel.hasLeft {
                composer
            }
        }
        .background(colors.background)
        .navigationTitle(viewModel.circle.name)
        .inlineTitle()
        .toolbar {
            ToolbarItem(placement: .principal) {
                HStack(spacing: Spacing.xs) {
                    CircleAvatar(viewModel.circle, size: .small, showsRing: false)
                    Text(viewModel.circle.name).font(Typography.headline).lineLimit(1)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .task { viewModel.start() }
        .onDisappear { viewModel.stop() }
        // The composer is this screen's bottom bar; the tab bar steps aside until you go back.
        .hidingFloatingTabBar()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("screen.circleChat")
    }

    private func motdBar(_ text: String) -> some View {
        HStack(alignment: .top, spacing: Spacing.sm) {
            Image(systemName: "megaphone.fill").foregroundStyle(colors.accentStrong)
            VStack(alignment: .leading, spacing: 2) {
                Text("Message of the day").font(Typography.label).foregroundStyle(colors.textTertiary)
                Text(text).font(Typography.footnote).foregroundStyle(colors.textPrimary).lineLimit(3)
            }
            Spacer()
        }
        .padding(.horizontal, Spacing.lg)
        .padding(.vertical, Spacing.sm)
        .background(colors.surfaceTinted)
        .accessibilityIdentifier("chat.motd")
    }

    private var composer: some View {
        VStack(spacing: Spacing.xs) {
            if let reply = viewModel.replyingTo {
                HStack {
                    Image(systemName: "arrowshape.turn.up.left").font(.caption).foregroundStyle(colors.accentStrong)
                    Text("Replying to \(viewModel.authors[reply.authorID]?.displayName ?? "member"): \(reply.text)")
                        .font(Typography.caption).foregroundStyle(colors.textSecondary).lineLimit(1)
                    Spacer()
                    Button { viewModel.replyingTo = nil } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(colors.textTertiary)
                    }.buttonStyle(.plain)
                }
                .padding(.horizontal, Spacing.lg)
            }
            if let message = viewModel.errorMessage {
                NoticeBanner(message, kind: .error).padding(.horizontal, Spacing.lg)
            }
            HStack(alignment: .bottom, spacing: Spacing.sm) {
                if viewModel.canAnnounce {
                    Button { viewModel.composeAnnouncement.toggle() } label: {
                        Image(systemName: "megaphone")
                            .foregroundStyle(viewModel.composeAnnouncement ? colors.textOnAccent : colors.accentStrong)
                            .frame(width: 36, height: 36)
                            .background(viewModel.composeAnnouncement ? colors.accentStrong : colors.accentSoft, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Post as announcement")
                    .accessibilityIdentifier("chat.announce")
                }
                TextField(
                    viewModel.composeAnnouncement ? "Announcement for everyone" : "Message \(viewModel.circle.name)",
                    text: $viewModel.draft,
                    axis: .vertical
                )
                .lineLimit(1 ... 5)
                .font(Typography.body)
                .padding(.horizontal, Spacing.md)
                .padding(.vertical, Spacing.sm + Spacing.xxs)
                .background(colors.surface, in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous).strokeBorder(colors.border, lineWidth: 1))
                .focused($composing)
                .accessibilityIdentifier("chat.composer")
                Button { Task { await viewModel.send() } } label: {
                    Image(systemName: "arrow.up").font(.body.weight(.bold)).foregroundStyle(colors.textOnAccent)
                        .frame(width: 36, height: 36).background(colors.accent, in: Circle())
                }
                .buttonStyle(.plain)
                .disabled(viewModel.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityLabel("Send")
                .accessibilityIdentifier("chat.send")
            }
            .padding(.horizontal, Spacing.lg)
        }
        .padding(.vertical, Spacing.sm)
        .background(colors.background)
    }
}

private struct MessageBubble: View {
    let message: CircleMessage
    let author: UserProfile?
    let isMine: Bool
    let replyTarget: CircleMessage?
    let replyAuthor: UserProfile?
    let me: UserID
    let onReact: (String) -> Void
    let onReply: () -> Void
    let onDelete: () -> Void
    @Environment(\.colors) private var colors

    var body: some View {
        if message.kind == .announcement {
            announcement
        } else {
            HStack(alignment: .bottom, spacing: Spacing.sm) {
                if isMine {
                    Spacer(minLength: 48)
                } else {
                    // Their own picture stays their picture; their Milo rides along as a small companion.
                    FramedAvatar(
                        initials: author?.initials ?? "?",
                        url: author?.avatarURL,
                        size: Spacing.xxl,
                        frameID: author?.equippedFrameID
                    )
                    .overlay(alignment: .bottomTrailing) {
                        if author?.sharesMilo ?? false {
                            MemberMilo(profile: author, size: Size.miloInline - Spacing.sm, framed: false).offset(
                                x: Spacing.sm,
                                y: Spacing.xs
                            )
                        }
                    }
                }
                VStack(alignment: isMine ? .trailing : .leading, spacing: Spacing.xxs) {
                    if !isMine {
                        Text(author?.displayName ?? "Member").font(Typography.caption).foregroundStyle(colors.textSecondary)
                    }
                    if let replyTarget {
                        Text("\(replyAuthor?.displayName ?? "member"): \(replyTarget.isDeleted ? "deleted message" : replyTarget.text)")
                            .font(Typography.caption).foregroundStyle(colors.textTertiary).lineLimit(1)
                            .padding(.horizontal, Spacing.sm).padding(.vertical, Spacing.xxs)
                            .background(colors.surfaceTinted, in: Capsule())
                    }
                    Text(message.isDeleted ? "Message deleted" : message.text)
                        .font(Typography.body)
                        .italic(message.isDeleted)
                        .foregroundStyle(message.isDeleted ? colors.textTertiary : (isMine ? colors.textOnAccent : colors.textPrimary))
                        .padding(.horizontal, Spacing.md).padding(.vertical, Spacing.sm + Spacing.xxs)
                        .background(
                            isMine ? colors.accent : colors.surface,
                            in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous)
                        )
                        .overlay(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous).strokeBorder(
                            isMine ? Color.clear : colors.border,
                            lineWidth: 1
                        ))
                        .contextMenu { menu }
                    if !message.reactions.isEmpty {
                        reactionsRow
                    }
                    Text(message.sentAt.formatted(date: .omitted, time: .shortened) + (message.editedAt != nil ? " · edited" : ""))
                        .font(Typography.label).foregroundStyle(colors.textTertiary)
                }
                if !isMine {
                    Spacer(minLength: 48)
                }
            }
            .accessibilityElement(children: .combine)
        }
    }

    private var announcement: some View {
        Card(tinted: true) {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                HStack(spacing: Spacing.xs) {
                    Image(systemName: "megaphone.fill").foregroundStyle(colors.accentStrong)
                    Text("Announcement · \(author?.displayName ?? "Admin")").font(Typography.label).foregroundStyle(colors.textTertiary)
                    Spacer()
                    Text(message.sentAt.formatted(date: .abbreviated, time: .omitted)).font(Typography.label)
                        .foregroundStyle(colors.textTertiary)
                }
                Text(message.text).font(Typography.body).foregroundStyle(colors.textPrimary)
                if !message.reactions.isEmpty {
                    reactionsRow
                }
            }
        }
        .contextMenu { menu }
    }

    @ViewBuilder private var menu: some View {
        // Milo's reactions first: they say something an emoji doesn't.
        Menu {
            ForEach(MiloChatReaction.allCases) { reaction in
                Button(reaction.label) { onReact(reaction.key) }
            }
        } label: {
            Label("React with Milo", systemImage: "face.smiling")
        }
        ForEach(MessageReactionChoice.allCases) { choice in
            Button { onReact(choice.key) } label: { Label(choice.label, systemImage: choice.icon.systemName) }
                .accessibilityIdentifier("chat.react.\(choice.rawValue)")
        }
        Button { onReply() } label: { Label("Reply", systemImage: "arrowshape.turn.up.left") }
        if isMine && !message.isDeleted {
            Button(role: .destructive) { onDelete() } label: { Label("Delete", systemImage: "trash") }
        }
    }

    private var reactionsRow: some View {
        HStack(spacing: Spacing.xs) {
            ForEach(message.reactions.keys.sorted(), id: \.self) { emoji in
                let users = message.reactions[emoji] ?? []
                let milo = MiloChatReaction(key: emoji)
                let choice = MessageReactionChoice(key: emoji)
                Button { onReact(emoji) } label: {
                    HStack(spacing: Spacing.xxs) {
                        if let milo {
                            // A reaction drawn with Milo's face, in the reader's own Milo.
                            MiloAvatarView(state: MiloAnimationState(cue: milo.cue.rawValue), size: 18, animated: false)
                                .frame(width: 22, height: 22)
                        } else if let choice {
                            InItSymbol(choice.icon, tone: .inherited)
                        } else {
                            // A key this build doesn't know (an older build, another client): shown as stored.
                            Text(emoji)
                        }
                        Text("\(users.count)")
                    }
                    .font(Typography.caption)
                    .foregroundStyle(users.contains(me) ? colors.textOnSelected : colors.textPrimary)
                    .padding(.horizontal, Spacing.sm).padding(.vertical, Spacing.xxs)
                    .frame(minHeight: 28)
                    .background(users.contains(me) ? colors.selected : colors.surface, in: Capsule())
                    .overlay(Capsule().strokeBorder(colors.border, lineWidth: Size.hairline))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(milo?.label ?? choice?.label ?? emoji), \(users.count)")
            }
        }
    }
}
