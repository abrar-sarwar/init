import Foundation

/// Runs async work strictly one at a time, in the order it was submitted. Actors alone don't give
/// this: an actor method that awaits can be re-entered, so two saves (or two syncs) may interleave
/// and finish out of order.
public actor SerialGate {
    private var tail: Task<Void, Never>?

    public init() {}

    public func run<T: Sendable>(_ operation: @escaping @Sendable () async -> T) async -> T {
        let previous = tail
        let task = Task<T, Never> {
            await previous?.value
            return await operation()
        }
        tail = Task { _ = await task.value }
        return await task.value
    }
}
