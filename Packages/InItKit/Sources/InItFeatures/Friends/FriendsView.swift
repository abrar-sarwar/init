import InItCore
import InItDesignSystem
import Observation
import SwiftUI

@MainActor
@Observable
final class FriendsViewModel {
    var query = ""
    private(set) var results: [FriendProfile] = []
    private(set) var connections: [FriendConnection] = []
    private(set) var message: String?
    private(set) var isBusy = false
    private(set) var sharesPresence: Bool?
    private(set) var statuses: [UserID: FriendPresence] = [:]
    private let repository: any FriendRepository
    private let viewer: UserID

    init(repository: any FriendRepository, viewer: UserID) {
        self.repository = repository
        self.viewer = viewer
    }

    func load() async {
        do {
            connections = try await repository.connections(viewer: viewer)
            if let presence = repository as? any FriendPresenceProviding {
                sharesPresence = try await presence.sharesPresence(viewer: viewer)
                statuses = try await Dictionary(uniqueKeysWithValues: presence.presence(viewer: viewer).map { ($0.userID, $0.status) })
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
            results = matches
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
}

@MainActor
struct FriendsView: View {
    @State private var viewModel: FriendsViewModel
    @Environment(\.colors) private var colors

    init(repository: any FriendRepository, viewer: UserID) {
        _viewModel = State(initialValue: FriendsViewModel(repository: repository, viewer: viewer))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                InItTextField("Search by username", text: $viewModel.query, systemImage: "magnifyingglass", identifier: "friends.search")
                    .plainTextField()
                if let message = viewModel.message {
                    NoticeBanner(message, kind: .info)
                }
                if viewModel.query.trimmingCharacters(in: .whitespacesAndNewlines).count >= 3 {
                    SectionHeader("Search results")
                    if viewModel.results.isEmpty {
                        Text("No matching usernames").font(Typography.subheadline).foregroundStyle(colors.textSecondary)
                    }
                    ForEach(viewModel.results) { row($0, status: viewModel.status(of: $0)) }
                } else {
                    if let shares = viewModel.sharesPresence {
                        Toggle("Show presence to friends", isOn: Binding(
                            get: { shares },
                            set: { value in Task { await viewModel.setPresenceSharing(value) } }
                        ))
                        .accessibilityIdentifier("friends.presence.sharing")
                    }
                    connections("Incoming requests", status: .incoming)
                    connections("Sent requests", status: .outgoing)
                    connections("Your friends", status: .friends)
                    if viewModel.connections.isEmpty {
                        Text("Search for someone you know to send a friend request.")
                            .font(Typography.subheadline).foregroundStyle(colors.textSecondary)
                    }
                }
            }
            .padding(Spacing.screenMargin)
            .padding(.bottom, Spacing.tabBarClearance)
        }
        .background(colors.background)
        .navigationTitle("Friends")
        .inlineTitle()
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
        .accessibilityIdentifier("screen.friends")
    }

    @ViewBuilder
    private func connections(_ title: String, status: FriendConnection.Status) -> some View {
        let connections = viewModel.connections.filter { $0.status == status }
        if !connections.isEmpty {
            SectionHeader(title)
            ForEach(connections) { row($0.person, status: status) }
        }
    }

    private func row(_ person: FriendProfile, status: FriendConnection.Status?) -> some View {
        HStack(spacing: Spacing.md) {
            NavigationLink {
                VStack(alignment: .leading, spacing: Spacing.md) {
                    personLabel(person)
                    if let bio = person.bio, !bio.isEmpty {
                        Text(bio).font(Typography.body).foregroundStyle(colors.textSecondary)
                    }
                    Spacer()
                }
                .padding(Spacing.screenMargin)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(colors.background)
                .navigationTitle(person.displayName)
                .inlineTitle()
            } label: {
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    personLabel(person)
                    if status == .friends {
                        Text((viewModel.statuses[person.id] ?? .offline).title)
                            .font(Typography.caption)
                            .foregroundStyle(colors.textSecondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
            switch status {
            case .none:
                action("Add", .request, person)
            case .incoming:
                action("Accept", .accept, person)
                Menu("More") { action("Decline request", .decline, person, role: .destructive) }
            case .outgoing:
                Menu("Pending") { action("Cancel request", .remove, person, role: .destructive) }
            case .friends:
                Menu("Friends") { action("Remove friend", .remove, person, role: .destructive) }
            }
        }
        .padding(.vertical, Spacing.xs)
    }

    private func personLabel(_ person: FriendProfile) -> some View {
        HStack(spacing: Spacing.sm) {
            Avatar(initials: String(person.displayName.prefix(1)), url: person.avatarURL, size: Size.minimumTouchTarget)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(person.displayName).font(Typography.bodyEmphasis).foregroundStyle(colors.textPrimary)
                Text("@\(person.handle)").font(Typography.footnote).foregroundStyle(colors.textSecondary)
            }
        }
    }

    private func action(_ title: String, _ action: FriendshipAction, _ person: FriendProfile, role: ButtonRole? = nil) -> some View {
        Button(title, role: role) { Task { await viewModel.apply(action, to: person) } }
            .disabled(viewModel.isBusy)
            .accessibilityIdentifier("friends.\(action.rawValue).\(person.handle)")
    }
}
