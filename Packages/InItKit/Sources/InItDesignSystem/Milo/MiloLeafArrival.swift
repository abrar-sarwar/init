import SwiftUI

/// How far Milo's head leaf has come down onto his head: 1 is in place (the default, always), 0 is
/// hovering above him. Used only by the First Leaf reveal, so the leaf that lands is his own sprout,
/// drawn by his own figure: it moves with him while it hovers and lands exactly where it grows.
private struct MiloLeafArrivalKey: EnvironmentKey {
    static let defaultValue: Double = 1
}

public extension EnvironmentValues {
    var miloLeafArrival: Double {
        get { self[MiloLeafArrivalKey.self] }
        set { self[MiloLeafArrivalKey.self] = newValue }
    }
}
