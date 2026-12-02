import Foundation
import InItCore
import InItDesignSystem
import Observation

/// "You're not the only one!": the people whose commitments are compatible with a goal the person just made, who they are
/// (names and Milos only if those people share them), and the shared commitment that could bring everyone together.
@MainActor
@Observable
public final class GoalMatchDiscoveryViewModel {
    public struct Person: Identifiable, Sendable, Hashable {
        public let match: GoalMatch
        public let name: String
        public let style: MiloStyle?
        public var id: UserID {
            match.userID
        }
    }

    public enum Phase: Int, Sendable { case noticing, arriving, connecting, suggesting }
    public enum Outcome: Equatable, Sendable { case none, creating, created(title: String, invited: Int), failed(String) }

    public let goal: Goal
    public private(set) var people: [Person] = []
    public private(set) var phase: Phase = .noticing
    public private(set) var outcome: Outcome = .none
    public var selected: Set<UserID> = []
    public var draft: GoalMatchingService.Draft
    private let service: GoalMatchingService
    private let dependencies: AppDependencies

    public init(goal: Goal, matches: [GoalMatch], dependencies: AppDependencies) {
        self.goal = goal
        self.dependencies = dependencies
        service = GoalMatchingService(dependencies: dependencies)
        let shown = Array(matches.prefix(4))
        draft = service.draft(for: goal, inviting: shown)
        selected = Set(shown.map(\.userID))
        self.shown = shown
    }

    private let shown: [GoalMatch]

    /// Loads names and Milos for the people shown, then plays the moment.
    public func load() async {
        let profiles = await (try? dependencies.profiles.profiles(for: shown.map(\.userID))) ?? []
        let byID = Dictionary(profiles.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        people = shown.compactMap { match in
            guard let profile = byID[match.userID] else { return nil }
            // A person who hides their Milo gets the default one: the match is still theirs to appear in.
            return Person(
                match: match, name: profile.displayName.split(separator: " ").first.map(String.init) ?? profile.displayName,
                style: profile.sharesMilo ? MiloStyle(profile.miloAppearance ?? MiloAppearance()) : nil
            )
        }
    }

    public func advance() {
        if let next = Phase(rawValue: phase.rawValue + 1) {
            phase = next
        }
    }

    public func skipToEnd() {
        phase = .suggesting
    }

    public var headline: String {
        people.count > 1 ? "You're not the only one!" : "Someone's on the same path"
    }

    public var sentence: String {
        let area = people.first?.match.label.lowercased() ?? "this"
        switch people.count {
        case 0: return ""
        case 1: return "\(people[0].name) is also working on \(area)."
        case 2: return "\(people[0].name) and \(people[1].name) are also working on \(area).".replacingOccurrences(of: "  ", with: " ")
        default: return "\(people[0].name), \(people[1].name) and \(people.count - 2) more are working toward similar goals."
        }
    }

    public var invitees: [UserID] {
        people.map(\.id).filter { selected.contains($0) }
    }

    public func toggle(_ id: UserID) {
        if selected.contains(id) {
            selected.remove(id)
        } else {
            selected.insert(id)
        }
        draft.invitees = invitees
        draft.sharedTarget = draft.dailyTarget * Double(draft.days) * Double(draft.invitees.count + 1)
    }

    /// Creates the shared commitment and invites the chosen people. Never changes the person's own goal.
    public func invite() async {
        draft.invitees = invitees
        outcome = .creating
        do {
            let made = try await service.create(draft, from: goal)
            outcome = .created(title: made.title, invited: draft.invitees.count)
        } catch {
            outcome = .failed((error as? LocalizedError)?.errorDescription ?? "Couldn't send the invitations. Try again.")
        }
    }

    public func dismissMatches() async {
        for person in people {
            await service.dismiss(person.match, for: goal)
        }
    }
}
