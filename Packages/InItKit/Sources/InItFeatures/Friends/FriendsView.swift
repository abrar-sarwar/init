import InItCore
import InItDesignSystem
import Observation
import SwiftUI

@MainActor
@Observable
final class FriendsViewModel {
    enum Filter: String, CaseIterable, Identifiable {
        case all
        case online
        case focusing
        case requests
        var id: String {
            rawValue
        }

        var title: String {
            switch self {
            case .all: "All"
            case .online: "Online"
            case .focusing: "Focusing"
            case .requests: "Requests"
            }
        }
    }

    var query = ""
    var filter: Filter = .all
    private(set) var results: [FriendProfile] = []
    private(set) var connections: [FriendConnection] = []
    private(set) var message: String?
    private(set) var isBusy = false
    private(set) var sharesPresence: Bool?
    private(set) var statuses: [UserID: FriendPresence] = [:]
    private(set) var hidden: Set<UserID> = []
    private let repository: any FriendRepository
    private let blocks: any BlockRepository
    private let viewer: UserID

    init(repository: any FriendRepository, blocks: any BlockRepository, viewer: UserID) {
        self.repository = repository
        self.blocks = blocks
        self.viewer = viewer
    }

    func load() async {
        do {
            hidden = await blocks.hidden(from: viewer)
            connections = try await repository.connections(viewer: viewer).filter { !hidden.contains($0.person.id) }
            if let presence = repository as? any FriendPresenceProviding {
                sharesPresence = try await presence.sharesPresence(viewer: viewer)
                statuses = try await Dictionary(
                    presence.presence(viewer: viewer).map { ($0.userID, $0.status) },
                    uniquingKeysWith: { a, _ in a }
                )
            }
        } catch {
            message = "Couldn't load friends. Pull down to retry."
        }
    }

    func search() async {
        let handle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard handle.count >= 3 else {
            results = []
            return
        }
        do {
            let matches = try await repository.search(handle: handle, viewer: viewer)
            guard !Task.isCancelled else { return }
            results = matches.filter { !hidden.contains($0.id) }
        } catch {
            guard !Task.isCancelled else { return }
            message = "Couldn't search for usernames."
        }
    }

    func apply(_ action: FriendshipAction, to person: FriendProfile) async {
        guard !isBusy else { return }
        isBusy = true
        message = nil
        defer { isBusy = false }
        do {
            try await repository.apply(action, to: person.id, viewer: viewer)
            await load()
        } catch {
            message = "That request couldn't be changed. Refresh and try again."
            await load()
        }
    }

    /// Blocking also ends the friendship. The blocked person isn't told.
    func block(_ person: FriendProfile) async {
        if status(of: person) == .friends || status(of: person) == .outgoing {
            try? await repository.apply(.remove, to: person.id, viewer: viewer)
        } else if status(of: person) == .incoming {
            try? await repository.apply(.decline, to: person.id, viewer: viewer)
        }
        await blocks.setBlocked(true, user: person.id, by: viewer)
        await load()
        results.removeAll { $0.id == person.id }
    }

    func setPresenceSharing(_ shares: Bool) async {
        guard let presence = repository as? any FriendPresenceProviding else { return }
        do {
            try await presence.setSharesPresence(shares, viewer: viewer)
            sharesPresence = shares
            if shares {
                try await presence.publishPresence(.online, viewer: viewer)
            }
        } catch {
            message = "Couldn't update presence sharing."
        }
    }

    func status(of person: FriendProfile) -> FriendConnection.Status? {
        connections.first { $0.person.id == person.id }?.status
    }

    func presence(of person: FriendProfile) -> FriendPresence {
        statuses[person.id] ?? .offline
    }

    /// The friends list under the chosen filter. Requests show both directions.
    var visible: [FriendConnection] {
        switch filter {
        case .all: connections.filter { $0.status == .friends }
        case .online: connections.filter { $0.status == .friends && presence(of: $0.person) == .online }
        case .focusing: connections.filter { $0.status == .friends && presence(of: $0.person) == .focusing }
        case .requests: connections.filter { $0.status != .friends }
        }
    }

    var requestCount: Int {
        connections.count { $0.status == .incoming }
    }
}

/// Friends: find people by username, answer requests, see who's around, and open a friend.
@MainActor
public struct FriendsView: View {
    @State private var viewModel: FriendsViewModel?
    @State private var showChallengeEditor = false
    private let dependencies: AppDependencies
    @Environment(\.colors) private var colors

    public init(dependencies: AppDependencies) {
        self.dependencies = dependencies
        _viewModel = State(initialValue: dependencies.friends.map {
            FriendsViewModel(repository: $0, blocks: dependencies.blocks, viewer: dependencies.currentUserID)
        })
    }

    public var body: some View {
        Group {
            if let viewModel {
                content(viewModel)
            } else {
                // Without InIt's servers there is nobody else here to be friends with.
                EmptyState(
                    systemImage: "person.2",
                    title: "Friends need an InIt account",
                    message: "Friends need an account and a connection, so there's no one to find here yet. Once you're signed in you can add friends by username."
                )
                .padding(Spacing.screenMargin)
            }
        }
        .background(colors.background)
        .navigationTitle("Friends")
        .inlineTitle()
        .sheet(isPresented: $showChallengeEditor) {
            GroupChallengeEditorView(viewModel: GroupChallengeEditorViewModel(dependencies: dependencies))
        }
        .accessibilityIdentifier("screen.friends")
    }

    private func content(_ viewModel: FriendsViewModel) -> some View {
        @Bindable var model = viewModel
        return ScrollView {
            VStack(alignment: .leading, spacing: Spacing.md) {
                InItTextField("Search by username", text: $model.query, systemImage: "magnifyingglass", identifier: "friends.search")
                    .plainTextField()
                    .tutorialTarget(.friendSearch)
                NavigationLink { FindFriendsView(dependencies: dependencies) } label: {
                    Label("Find friends from contacts or an invite", systemImage: "person.crop.circle.badge.plus")
                        .font(Typography.bodyEmphasis)
                }
                .accessibilityIdentifier("friends.find")
                Button { showChallengeEditor = true } label: {
                    Label("Start a challenge with friends", systemImage: "flag.2.crossed").font(Typography.bodyEmphasis)
                }
                .accessibilityIdentifier("friends.challenge")
                if let message = viewModel.message {
                    NoticeBanner(message, kind: .info)
                }
                if viewModel.query.trimmingCharacters(in: .whitespacesAndNewlines).count >= 3 {
                    SectionHeader("Search results")
                    if viewModel.results.isEmpty {
                        Text("No matching usernames").font(Typography.subheadline).foregroundStyle(colors.textSecondary)
                    }
                    ForEach(viewModel.results) { row(viewModel, $0, status: viewModel.status(of: $0)) }
                } else {
                    filters(viewModel)
                    let shown = viewModel.visible
                    if shown.isEmpty {
                        Text(emptyLine(viewModel.filter, hasFriends: viewModel.connections.contains { $0.status == .friends }))
                            .font(Typography.subheadline).foregroundStyle(colors.textSecondary)
                            .accessibilityIdentifier("friends.empty")
                    }
                    ForEach(shown) { row(viewModel, $0.person, status: $0.status) }
                    if let shares = viewModel.sharesPresence {
                        Toggle(isOn: Binding(get: { shares }, set: { value in Task { await viewModel.setPresenceSharing(value) } })) {
                            VStack(alignment: .leading, spacing: Spacing.xxs) {
                                Text("Show friends when I'm online").font(Typography.bodyEmphasis)
                                Text("Online, away, focusing or offline. Off hides it from everyone.")
                                    .font(Typography.caption).foregroundStyle(colors.textSecondary)
                            }
                        }
                        .tint(colors.accentStrong)
                        .accessibilityIdentifier("friends.presence.sharing")
                    }
                }
            }
            .padding(Spacing.screenMargin)
            .padding(.bottom, Spacing.tabBarClearance)
        }
        .scrollDismissesKeyboard(.interactively)
        .task { await viewModel.load() }
        .task(id: viewModel.query) {
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled else { return }
            await viewModel.search()
        }
        .refreshable {
            await viewModel.load()
            await viewModel.search()
        }
    }

    private func filters(_ viewModel: FriendsViewModel) -> some View {
        HStack(spacing: Spacing.xs) {
            ForEach(FriendsViewModel.Filter.allCases) { filter in
                let title = filter == .requests && viewModel.requestCount > 0 ? "Requests (\(viewModel.requestCount))" : filter.title
                SelectableChip(title, isSelected: viewModel.filter == filter) { viewModel.filter = filter }
                    .accessibilityIdentifier("friends.filter.\(filter.rawValue)")
            }
        }
    }

    private func emptyLine(_ filter: FriendsViewModel.Filter, hasFriends: Bool) -> String {
        switch filter {
        case .all: "Search for someone you know to send a friend request."
        case .online: hasFriends ? "No friends online right now." : "Friends who share that they're online show up here."
        case .focusing: "Nobody's focusing right now. Start a session from Today and friends can join."
        case .requests: "No requests."
        }
    }

    private func row(_ viewModel: FriendsViewModel, _ person: FriendProfile, status: FriendConnection.Status?) -> some View {
        HStack(spacing: Spacing.md) {
            NavigationLink {
                profile(viewModel, person, status: status)
            } label: {
                HStack(spacing: Spacing.sm) {
                    FriendAvatar(person: person, presence: status == .friends ? viewModel.presence(of: person) : nil)
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Text(person.displayName).font(Typography.bodyEmphasis).foregroundStyle(colors.textPrimary)
                        Text(status == .friends ? viewModel.presence(of: person).title : "@\(person.handle)")
                            .font(Typography.footnote).foregroundStyle(colors.textSecondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("friends.person.\(person.handle)")
            switch status {
            case .none:
                action(viewModel, "Add", .request, person)
            case .incoming:
                action(viewModel, "Accept", .accept, person)
                Menu("More") { action(viewModel, "Decline request", .decline, person, role: .destructive) }
            case .outgoing:
                Menu("Pending") { action(viewModel, "Cancel request", .remove, person, role: .destructive) }
            case .friends:
                EmptyView()
            }
        }
        .padding(.vertical, Spacing.xxs)
    }

    /// A person's profile. A mutual friend named on it opens their own profile the same way.
    private func profile(_ viewModel: FriendsViewModel, _ person: FriendProfile, status: FriendConnection.Status?) -> FriendProfileView {
        FriendProfileView(
            person: person,
            status: status,
            presence: viewModel.presence(of: person),
            dependencies: dependencies,
            openPerson: { other in
                let known = viewModel.connections.first { $0.person.id == other.id }
                return profile(viewModel, known?.person ?? other, status: known?.status)
            }
        ) { action in
            switch action {
            case let .friendship(change):
                await viewModel.apply(change, to: person)
                return viewModel.status(of: person)
            case .block:
                await viewModel.block(person)
                return nil
            }
        }
    }

    private func action(
        _ viewModel: FriendsViewModel,
        _ title: String,
        _ action: FriendshipAction,
        _ person: FriendProfile,
        role: ButtonRole? = nil
    ) -> some View {
        Button(title, role: role) { Task { await viewModel.apply(action, to: person) } }
            .buttonStyle(.inItTertiary)
            .disabled(viewModel.isBusy)
            .accessibilityIdentifier("friends.\(action.rawValue).\(person.handle)")
    }
}

/// A person's photo, or their initials, with a presence dot when they're a friend who shares it.
struct FriendAvatar: View {
    let person: FriendProfile
    let presence: FriendPresence?

    var body: some View {
        FramedAvatar(
            initials: PersonInitials.display(for: person.displayName), url: person.shownPicture(.avatar), size: Size.minimumTouchTarget,
            frameID: person.equippedFrameID
        )
        .overlay(alignment: .bottomTrailing) {
            if let presence {
                PresenceDot(presence)
            }
        }
    }
}
