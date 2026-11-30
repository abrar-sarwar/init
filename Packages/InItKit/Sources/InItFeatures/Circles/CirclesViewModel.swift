import Foundation
import InItCore
import Observation

@MainActor
@Observable
public final class CirclesViewModel {
    public private(set) var circles: LoadState<[InItCore.Circle]> = .idle
    /// Each circle's pod, as the signed-in member is allowed to see it.
    public private(set) var pods: [CircleID: PodAssembler.Pod] = [:]
    public private(set) var activeChallenges: [CircleID: Challenge] = [:]
    public private(set) var errorMessage: String?
    private let dependencies: AppDependencies

    public init(dependencies: AppDependencies) {
        self.dependencies = dependencies
    }

    public var manager: (any CircleManaging)? {
        dependencies.circleManager
    }

    public func load() async {
        if case .loading = circles {
            return
        }
        if case .idle = circles {
            circles = .loading
        }
        do {
            let mine = try await dependencies.circles.circles(containing: dependencies.currentUserID)
            circles = .loaded(mine)
            // Pods are drawn from real membership, so they follow the list rather than block it.
            let assembler = PodAssembler(dependencies: dependencies)
            var loaded: [CircleID: PodAssembler.Pod] = [:]
            var active: [CircleID: Challenge] = [:]
            let now = dependencies.dateProvider.now()
            for circle in mine {
                loaded[circle.id] = await assembler.pod(for: circle, limit: 5)
                active[circle.id] = await dependencies.challenges.challenges(in: circle.id)
                    .filter { $0.startDate <= now && !$0.hasEnded(now) }
                    .min { $0.endDate < $1.endDate }
            }
            pods = loaded
            activeChallenges = active
        } catch {
            circles = .failed(message: "Couldn't load your circles. Check your connection and try again.")
        }
    }

    public func clearError() {
        errorMessage = nil
    }

    public func redeem(code: String) async -> InItCore.Circle? {
        guard let manager else { errorMessage = "Joining with a code isn't available."
            return nil
        }
        do {
            let circle = try await manager.redeemInvite(code: code, userID: dependencies.currentUserID)
            await load()
            errorMessage = nil
            return circle
        } catch let error as CircleError {
            errorMessage = error.errorDescription
        } catch {
            errorMessage = "Couldn't join with that code."
        }
        return nil
    }
}
