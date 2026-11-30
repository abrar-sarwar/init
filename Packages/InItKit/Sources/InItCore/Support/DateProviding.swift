import Foundation

/// Injectable clock so view models and the engine are testable at fixed instants.
public protocol DateProviding: Sendable {
    func now() -> Date
}

public struct SystemDateProvider: DateProviding {
    public init() {}
    public func now() -> Date {
        Date()
    }
}

public struct FixedDateProvider: DateProviding {
    public let date: Date
    public init(_ date: Date) {
        self.date = date
    }

    public func now() -> Date {
        date
    }
}
