import InItCore
import InItDesignSystem
import Observation
import SwiftUI

@MainActor
@Observable
final class DirectChatViewModel {
    private(set) var messages: [DirectMessage] = []
    private(set) var conversation: DirectConversationID?
    private(set) var message: String?
    private(set) var isSending = false
    var draft = ""
    let friend: FriendProfile
    /// The frame this friend wears: from the list they were opened from, or read from their profile (the server
    /// returns it for a friend only).
    private(set) var frameID: String?
    private let dependencies: AppDependencies

    init(friend: FriendProfile, dependencies: AppDependencies) {
        self.friend = friend
        frameID = friend.equippedFrameID
        self.dependencies = dependencies
    }

    var me: UserID {
        dependencies.currentUserID
    }

    func load() async {
        guard let repository = dependencies.directMessages else {
            message = "Messages need an InIt account."
            return
        }
        if frameID == nil, let profile = try? await dependencies.profiles.profile(for: friend.id) {
            frameID = profile.equippedFrameID
        }
        do {
            if conversation == nil {
                conversation = try await repository.conversation(with: friend.id, viewer: me)
            }
            guard let conversation else {
                message = "You can message friends. Add @\(friend.handle) first."
                return
            }
            messages = try await repository.messages(in: conversation, viewer: me)
            message = nil
        } catch {
            message = "Couldn't load messages. Pull to try again."
        }
    }

    func send() async {
        let body = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty, body.count <= DirectMessage.maxLength, !isSending, let repository = dependencies.directMessages,
              let conversation else { return }
        isSending = true
        defer { isSending = false }
        let id = UUID()
        do {
            try await repository.send(body, id: id, in: conversation, viewer: me)
            draft = ""
            await load()
        } catch {
            message = "That message didn't send. It's still here; try again."
        }
    }
}

/// A conversation with one friend. Polls while open; the server keeps it between the two of them.
struct DirectChatView: View {
    @State private var viewModel: DirectChatViewModel
    @Environment(\.colors) private var colors

    init(friend: FriendProfile, dependencies: AppDependencies) {
        _viewModel = State(initialValue: DirectChatViewModel(friend: friend, dependencies: dependencies))
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: Spacing.xs) {
                        if let message = viewModel.message {
                            NoticeBanner(message, kind: .info)
                        }
                        ForEach(viewModel.messages) { message in
                            bubble(message).id(message.id)
                        }
                    }
                    .padding(Spacing.screenMargin)
                }
                .onChange(of: viewModel.messages.last?.id) { _, last in
                    if let last {
                        proxy.scrollTo(last, anchor: .bottom)
                    }
                }
            }
            HStack(spacing: Spacing.sm) {
                InItTextField(
                    "Message @\(viewModel.friend.handle)",
                    text: $viewModel.draft,
                    systemImage: "text.bubble",
                    identifier: "dm.draft"
                )
                Button { Task { await viewModel.send() } } label: { Image(systemName: "arrow.up") }
                    .buttonStyle(RoundIconButtonStyle(.primary))
                    .disabled(viewModel.isSending || viewModel.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityLabel("Send")
                    .accessibilityIdentifier("dm.send")
            }
            .padding(Spacing.md)
            .background(colors.background)
        }
        .background(colors.background)
        .navigationTitle(viewModel.friend.displayName)
        .inlineTitle()
        .toolbar {
            ToolbarItem(placement: .principal) {
                HStack(spacing: Spacing.xs) {
                    FramedAvatar(
                        initials: String(viewModel.friend.displayName.prefix(1)).uppercased(), url: viewModel.friend.shownPicture(.avatar),
                        size: Size.miloInline + Spacing.xs, frameID: viewModel.frameID
                    )
                    Text(viewModel.friend.displayName).font(Typography.headline).foregroundStyle(colors.textPrimary)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("dm.header")
            }
        }
        .task {
            while !Task.isCancelled {
                await viewModel.load()
                try? await Task.sleep(for: .seconds(5))
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("screen.directChat")
    }

    private func bubble(_ message: DirectMessage) -> some View {
        let mine = message.senderID == viewModel.me
        return HStack {
            if mine {
                Spacer(minLength: Spacing.xxxl)
            }
            Text(message.body)
                .font(Typography.body)
                .foregroundStyle(mine ? colors.textOnAccent : colors.textPrimary)
                .padding(.horizontal, Spacing.md)
                .padding(.vertical, Spacing.sm)
                .background(mine ? colors.accent : colors.surface, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
            if !mine {
                Spacer(minLength: Spacing.xxxl)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("dm.message")
    }
}
