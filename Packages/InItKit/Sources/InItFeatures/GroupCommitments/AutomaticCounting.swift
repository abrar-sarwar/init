import Foundation
import InItCore

/// The words for "counted for you" and for when it is not. Plain language only: the source is "Apple Health" (or
/// the focus timer), never the framework's name. The same copy source as the goal card (`TrackingRegistry`).
public enum GroupCountingCopy {
    /// "Apple Health" for anything read from Health, otherwise the source's own title.
    static func name(of source: TrackingSourceID) -> String {
        guard let known = TrackingSource.source(source) else { return "Your tracking" }
        return known.permission == .health ? "Apple Health" : known.title
    }

    /// Said whenever a commitment is meant to count by itself but the source is not ready.
    public static func notReadyLine(source: TrackingSourceID, state: GroupContributionSourceState) -> String {
        let name = name(of: source)
        return switch state {
        case .ready: ""
        case .turnedOff: "\(name) is turned off in InIt, so nothing is counted yet."
        case .accessOff: "\(name) isn't connected, so nothing is counted yet."
        case .unavailable: "\(name) isn't available on this device, so nothing is counted yet."
        }
    }

    /// One kind line when automatic counting was chosen but could not be set up: it is counted by hand instead.
    public static func fellBackToHand(source: TrackingSourceID) -> String {
        "\(name(of: source)) isn't connected, so this one is counted by hand. You can connect it later from the commitment."
    }

    public static let countedForYou = "Counted for you"
}

/// Chooses what actually gets linked when a person picks "by itself": the source is asked for its own access (and only
/// its own), from the tap that chose it, and the link is only automatic if the source ended up ready.
@MainActor
enum AutomaticCountingSetup {
    struct Outcome: Equatable {
        /// The source to link, or `nil` for by hand.
        let source: TrackingSourceID?
        /// Set when automatic counting was asked for but fell back to by hand.
        let note: String?
    }

    static func resolve(requested: TrackingSourceID?, dependencies: AppDependencies) async -> Outcome {
        guard let requested else { return Outcome(source: nil, note: nil) }
        let coordinator = TrackingCoordinator(dependencies: dependencies)
        await coordinator.connect(requested)
        if await coordinator.groupSourceState(requested) == .ready {
            return Outcome(source: requested, note: nil)
        }
        return Outcome(source: nil, note: GroupCountingCopy.fellBackToHand(source: requested))
    }

    /// Reads the person's own source and sends its days to their commitments right after they chose (or came back to)
    /// automatic counting, so the first days arrive now and not at the next app open. Off the main path: the caller
    /// never waits for it, and a slow or failing server only means the regular sync picks the days up later.
    /// The returned task is for tests; production code ignores it.
    @discardableResult
    static func syncSoon(dependencies: AppDependencies) -> Task<Void, Never> {
        let coordinator = TrackingCoordinator(dependencies: dependencies)
        let viewer = dependencies.currentUserID
        return Task.detached(priority: .utility) { [dependencies] in
            let report = await coordinator.sync()
            if report.groupDaysSent > 0 {
                await CircleAchievementCenter.noteContribution(by: viewer, in: dependencies)
            }
        }
    }
}
