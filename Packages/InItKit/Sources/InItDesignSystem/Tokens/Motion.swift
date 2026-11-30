import SwiftUI

/// Centralised animation curves. Every call site passes `reduceMotion` from the environment so
/// accessibility is honoured consistently.
public enum Motion {
    public static func standard(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.82)
    }

    public static func snappy(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.85)
    }

    public static func gentleLoop(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .easeInOut(duration: 2.4).repeatForever(autoreverses: true)
    }
}

public extension Motion {
    /// A repeating back-and-forth loop of the given period. `nil` (no animation) under Reduce Motion.
    static func loop(duration: Double, reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .easeInOut(duration: duration).repeatForever(autoreverses: true)
    }
}
