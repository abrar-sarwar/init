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

    /// A springy arrival with a little overshoot: Milo popping in, a pea landing in a pod.
    static func bouncy(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .spring(response: 0.5, dampingFraction: 0.62)
    }

    /// A slow settle for scene changes in onboarding.
    static func scene(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .easeInOut(duration: 1.1)
    }

    /// The guided tour moving from one stop to the next: a slower spring so Milo and the spotlight glide.
    static func tour(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .spring(response: 0.6, dampingFraction: 0.82)
    }

    /// How long a one-shot reaction (a hop, a nod) is held before Milo settles. Zero under Reduce Motion.
    static func reactionHold(reduceMotion: Bool) -> Duration {
        reduceMotion ? .zero : .milliseconds(1400)
    }
}

#if DEBUG
    private struct PreviewReduceMotionKey: EnvironmentKey {
        static let defaultValue = false
    }
#endif

public extension EnvironmentValues {
    /// Honors the device preference, including inside the Developer Tools preview.
    var reducedMotionEnabled: Bool {
        #if DEBUG
            accessibilityReduceMotion || previewReduceMotion
        #else
            accessibilityReduceMotion
        #endif
    }

    #if DEBUG
        var previewReduceMotion: Bool {
            get { self[PreviewReduceMotionKey.self] }
            set { self[PreviewReduceMotionKey.self] = newValue }
        }
    #endif
}

private struct OffScreenKey: EnvironmentKey {
    static let defaultValue = false
}

public extension EnvironmentValues {
    /// True for a screen that is kept alive but not shown (a tab behind the one in front). Time-driven drawings
    /// (Milo breathing, a circle's garden swaying) stop ticking there: nobody can see them, and each tick redraws.
    var isOffScreen: Bool {
        get { self[OffScreenKey.self] }
        set { self[OffScreenKey.self] = newValue }
    }
}
