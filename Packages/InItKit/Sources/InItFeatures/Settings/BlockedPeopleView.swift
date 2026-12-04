import InItCore
import InItDesignSystem
import Observation
import SwiftUI

/// The people this person has blocked, with a way to unblock each. Only blocks they made are listed: someone who
/// blocked them stays hidden and is never named here.
@MainActor
@Observable
public final class BlockedPeopleViewModel {
    public struct Person: Identifiable, Sendable, Hashable {
        public let id: UserID
        public let name: String
        public let handle: String?
        public let initials: String
        public let avatarURL: URL?
    }

    public private(set) var people: [Person] = []
    public private(set) var isLoaded = false
    private let dependencies: AppDependencies

    public init(dependencies: AppDependencies) {
        self.dependencies = dependencies
    }

    public func load() async {
        let me = dependencies.currentUserID
        // Only blocks this person made; names come with them (the server's `my_blocked_people`), and any row without
        // one is looked up in the profiles the app can still read (every profile, on a device without sync).
        let blocked = await dependencies.blocks.blockedPeople(by: me)
        let unnamed = blocked.filter { !$0.isNamed }.map(\.id)
        let profiles = unnamed.isEmpty ? [] : await (try? dependencies.profiles.profiles(for: unnamed)) ?? []
        people = blocked.map { row in
            if row.isNamed {
                let handle = row.handle.flatMap { $0.isEmpty ? nil : $0 }
                let name = row.displayName.flatMap { $0.isEmpty ? nil : $0 } ?? handle.map { "@\($0)" } ?? "Someone you blocked"
                return Person(id: row.id, name: name, handle: handle, initials: Self.initials(of: name), avatarURL: nil)
            }
            if let profile = profiles.first(where: { $0.id == row.id }) {
                return Person(
                    id: row.id, name: profile.displayName, handle: profile.handle, initials: profile.initials, avatarURL: profile.avatarURL
                )
            }
            return Person(id: row.id, name: "Someone you blocked", handle: nil, initials: "?", avatarURL: nil)
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        isLoaded = true
    }

    /// The same initials a profile shows for that name.
    static func initials(of name: String) -> String {
        UserProfile(id: UserID(), handle: "blocked", displayName: name).initials
    }

    public func unblock(_ id: UserID) async {
        await dependencies.blocks.setBlocked(false, user: id, by: dependencies.currentUserID)
        await load()
    }
}

struct BlockedPeopleView: View {
    @State private var viewModel: BlockedPeopleViewModel
    @Environment(PeopleSignal.self) private var signal: PeopleSignal?
    @Environment(\.colors) private var colors

    init(viewModel: BlockedPeopleViewModel) {
        _viewModel = State(initialValue: viewModel)
    }

    var body: some View {
        List {
            Section {
                if viewModel.isLoaded, viewModel.people.isEmpty {
                    Text("You haven't blocked anyone.").font(Typography.body).foregroundStyle(colors.textSecondary)
                }
                ForEach(viewModel.people) { person in
                    HStack(spacing: Spacing.md) {
                        Avatar(initials: person.initials, url: person.avatarURL, size: Size.minimumTouchTarget)
                        VStack(alignment: .leading, spacing: Spacing.xxs) {
                            Text(person.name).font(Typography.body).foregroundStyle(colors.textPrimary)
                            if let handle = person.handle {
                                Text("@\(handle)").font(Typography.footnote).foregroundStyle(colors.textSecondary)
                            }
                        }
                        Spacer(minLength: 0)
                        Button("Unblock") {
                            Task {
                                await viewModel.unblock(person.id)
                                signal?.changed()
                            }
                        }
                        .buttonStyle(.inItTertiary)
                        .accessibilityIdentifier("settings.unblock.\(person.id)")
                    }
                    .listRowBackground(colors.surface)
                }
            } footer: {
                Text("Blocked people don't see your Milo, shared goals or profile details, and you don't see theirs.")
            }
        }
        .scrollContentBackground(.hidden)
        .background(colors.background)
        .navigationTitle("Blocked people")
        .inlineTitle()
        .task { await viewModel.load() }
        .accessibilityIdentifier("screen.blockedPeople")
    }
}
