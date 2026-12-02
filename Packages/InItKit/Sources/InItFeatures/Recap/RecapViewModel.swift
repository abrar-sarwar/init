import Foundation
import InItCore
import InItDesignSystem
import Observation
import SwiftUI

/// Builds the recap: who it is about, the real figures, and the card that shows them.
@MainActor
@Observable
public final class RecapViewModel {
    public enum Subject: Hashable, Identifiable, Sendable {
        case personal
        case circle(InItCore.Circle)

        public var id: String {
            switch self {
            case .personal: "me"
            case let .circle(circle): circle.id.description
            }
        }

        public var title: String {
            switch self {
            case .personal: "Me"
            case let .circle(circle): circle.name
            }
        }
    }

    public private(set) var subjects: [Subject] = [.personal]
    public var subject: Subject = .personal
    public var shape: ShareCardShape = .portrait
    public private(set) var personal: ProgressRecap?
    public private(set) var circleRecaps: [CircleID: CircleRecap] = [:]
    public private(set) var appearance: MiloAppearance = .default
    public private(set) var isLoaded = false
    /// Internal (was private) so the Wrapped entry in `RecapView` can open with the same dependencies.
    let dependencies: AppDependencies

    /// - Parameter subject: who the recap opens on. A circle recap is opened from that circle.
    public init(dependencies: AppDependencies, subject: Subject = .personal) {
        self.dependencies = dependencies
        self.subject = subject
    }

    public func load() async {
        let now = dependencies.dateProvider.now()
        let me = dependencies.currentUserID
        let goals = await (try? dependencies.goals.goals(ownedBy: me)) ?? []
        var entries: [GoalID: [ProgressEntry]] = [:]
        for goal in goals {
            entries[goal.id] = await (try? dependencies.goals.entries(for: goal.id)) ?? []
        }
        personal = ProgressRecap(goals: goals, entries: entries, now: now, engine: dependencies.engine)
        if let profile = try? await dependencies.profiles.profile(for: me) {
            appearance = dependencies.cosmetics.portable(profile.miloAppearance)
        }
        let circles = await (try? dependencies.circles.circles(containing: me)) ?? []
        var recaps: [CircleID: CircleRecap] = [:]
        for circle in circles {
            recaps[circle.id] = await circleRecap(circle, now: now)
        }
        circleRecaps = recaps
        subjects = [.personal] + circles.map(Subject.circle)
        // Match by identity: the circle may have changed since the recap was opened, and a circle
        // the person has since left is no longer theirs to recap.
        subject = subjects.first { $0.id == subject.id } ?? .personal
        isLoaded = true
    }

    /// Totals for a circle, from goals its members shared with it. Blocked people are left out,
    /// and nothing private is read.
    private func circleRecap(_ circle: InItCore.Circle, now: Date) async -> CircleRecap {
        var contributors = 0, sharedGoals = 0, checkIns = 0, done = 0
        if let manager = dependencies.circleManager {
            let hidden = await dependencies.blocks.hidden(from: dependencies.currentUserID)
            for memberID in await manager.members(of: circle.id) where !hidden.contains(memberID) {
                let shared = await ((try? dependencies.goals.goals(ownedBy: memberID)) ?? [])
                    .filter { $0.visibility != .private && $0.sharedWith.contains(circle.id) }
                guard !shared.isEmpty else { continue }
                contributors += 1
                sharedGoals += shared.count
                for goal in shared {
                    let entries = await ((try? dependencies.goals.entries(for: goal.id)) ?? []).filter(\.isShareable)
                    checkIns += entries.count
                    if dependencies.engine.snapshot(for: goal, entries: entries, asOf: now).isComplete {
                        done += 1
                    }
                }
            }
        }
        return CircleRecap(
            circleName: circle.name,
            memberCount: circle.memberCount,
            contributors: contributors,
            sharedGoals: sharedGoals,
            checkIns: checkIns,
            goalsDoneNow: done
        )
    }

    /// The circle's own picture for its share card. Nil for a personal recap.
    public var circleBadge: AnyView? {
        guard case let .circle(circle) = subject else { return nil }
        return AnyView(CircleAvatar(circle, size: .small, showsRing: false))
    }

    /// The card for the current subject. A circle's card carries totals and the viewer's own Milo
    /// only: other members' names and looks never leave the app in an exported image.
    public var content: ShareCardContent {
        let style = MiloStyle(appearance)
        func facts(_ highlights: [ProgressRecap.Highlight]) -> [ShareCardContent.Fact] {
            highlights.map { ShareCardContent.Fact(value: $0.value, label: $0.label) }
        }
        switch subject {
        case .personal:
            let since = personal?.since.map { "Since \($0.formatted(.dateTime.month(.wide).day()))" } ?? "Just getting started"
            return ShareCardContent(
                eyebrow: since,
                headline: personal?.headline ?? "Every big thing starts somewhere.",
                facts: facts(personal?.highlights ?? []),
                footnote: "Small steps. Real growth.",
                style: style,
                isEmpty: personal?.isEmpty ?? true
            )
        case let .circle(circle):
            let recap = circleRecaps[circle.id]
            return ShareCardContent(
                eyebrow: circle.name,
                headline: recap?.headline ?? "Growing starts together.",
                facts: facts(recap?.highlights ?? []),
                footnote: "We're in it together.",
                style: style,
                pod: PodStyle.resolve(id: circle.podStyleID, themeID: circle.themeID),
                others: max(0, circle.memberCount - 1),
                isEmpty: recap?.isEmpty ?? true
            )
        }
    }
}
