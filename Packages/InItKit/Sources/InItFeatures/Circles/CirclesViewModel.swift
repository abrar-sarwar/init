import Foundation
import InItCore
import Observation

@MainActor
@Observable
public final class CirclesViewModel {
    public private(set) var circles: LoadState<[InItCore.Circle]> = .idle
    private let dependencies: AppDependencies

    public init(dependencies: AppDependencies) {
        self.dependencies = dependencies
    }

    public func load() async {
        if case .loading = circles {
            return
        }
        circles = .loading
        do {
            circles = try await .loaded(dependencies.circles.circles(containing: dependencies.currentUserID))
        } catch {
            circles = .failed(message: String(describing: error))
        }
    }
}
