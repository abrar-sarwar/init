import Foundation

/// Uniform async loading state for view models.
public enum LoadState<Value: Sendable>: Sendable {
    case idle
    case loading
    case loaded(Value)
    case failed(message: String)

    public var value: Value? {
        if case let .loaded(value) = self {
            return value
        }
        return nil
    }

    public var isLoading: Bool {
        if case .loading = self {
            return true
        }
        return false
    }
}

extension LoadState: Equatable where Value: Equatable {}
