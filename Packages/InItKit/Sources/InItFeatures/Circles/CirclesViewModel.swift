import Foundation
import InItCore
import Observation

@MainActor
@Observable
public final class CirclesViewModel {
    public private(set) var circles: LoadState<[InItCore.Circle]> = .idle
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
            circles = try await .loaded(dependencies.circles.circles(containing: dependencies.currentUserID))
        } catch {
            circles = .failed(message: String(describing: error))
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
