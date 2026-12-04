import InItCore
import InItDesignSystem
import SwiftUI

/// Plays the one-off flourish that goes with a Milo reaction: a spin for a new outfit, a little
/// drop when a hat lands, a head tilt for glasses. Under Reduce Motion nothing moves; the change of
/// expression and the line Milo says still carry the moment.
struct MiloFlourishModifier: ViewModifier {
    let flourish: MiloFlourish?
    let trigger: Int
    @Environment(\.reducedMotionEnabled) private var reduceMotion

    private struct Values {
        var offsetY: CGFloat = 0
        var tilt: Double = 0
        var spin: Double = 0
        var scaleY: CGFloat = 1
    }

    func body(content: Content) -> some View {
        if reduceMotion {
            content
        } else {
            content
                .keyframeAnimator(initialValue: Values(), trigger: trigger) { view, value in
                    view
                        .scaleEffect(x: 2 - value.scaleY, y: value.scaleY, anchor: .bottom)
                        .rotationEffect(.degrees(value.tilt), anchor: .bottom)
                        .rotation3DEffect(.degrees(value.spin), axis: (x: 0, y: 1, z: 0))
                        .offset(y: value.offsetY)
                } keyframes: { _ in
                    KeyframeTrack(\.offsetY) {
                        switch flourish {
                        case .hop, .confetti:
                            SpringKeyframe(-22, duration: 0.18, spring: .snappy)
                            SpringKeyframe(0, duration: 0.32, spring: .bouncy)
                        case .hatDrop:
                            // The hat lands; Milo dips under it and springs back.
                            LinearKeyframe(0, duration: 0.08)
                            SpringKeyframe(7, duration: 0.14, spring: .snappy)
                            SpringKeyframe(0, duration: 0.4, spring: .bouncy)
                        default:
                            LinearKeyframe(0, duration: 0.1)
                        }
                    }
                    KeyframeTrack(\.scaleY) {
                        switch flourish {
                        case .hatDrop:
                            LinearKeyframe(1, duration: 0.08)
                            SpringKeyframe(0.9, duration: 0.14, spring: .snappy)
                            SpringKeyframe(1, duration: 0.4, spring: .bouncy)
                        case .hop, .confetti:
                            SpringKeyframe(1.06, duration: 0.18, spring: .snappy)
                            SpringKeyframe(0.94, duration: 0.14, spring: .snappy)
                            SpringKeyframe(1, duration: 0.3, spring: .bouncy)
                        default:
                            LinearKeyframe(1, duration: 0.1)
                        }
                    }
                    KeyframeTrack(\.tilt) {
                        switch flourish {
                        case .adjustGlasses:
                            SpringKeyframe(-8, duration: 0.18, spring: .snappy)
                            SpringKeyframe(6, duration: 0.2, spring: .snappy)
                            SpringKeyframe(0, duration: 0.3, spring: .bouncy)
                        case .musicNotes:
                            SpringKeyframe(6, duration: 0.25, spring: .smooth)
                            SpringKeyframe(-6, duration: 0.25, spring: .smooth)
                            SpringKeyframe(5, duration: 0.25, spring: .smooth)
                            SpringKeyframe(0, duration: 0.3, spring: .smooth)
                        default:
                            LinearKeyframe(0, duration: 0.1)
                        }
                    }
                    KeyframeTrack(\.spin) {
                        switch flourish {
                        case .spin:
                            CubicKeyframe(360, duration: 0.6)
                            // Snap back to 0 unseen: 360° and 0° draw the same.
                            MoveKeyframe(0)
                        default:
                            LinearKeyframe(0, duration: 0.1)
                        }
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if flourish == .musicNotes {
                        MusicNotes(trigger: trigger)
                    }
                }
        }
    }
}

/// A few notes drifting up beside Milo.
private struct MusicNotes: View {
    let trigger: Int
    @State private var rising = false
    @Environment(\.colors) private var colors

    var body: some View {
        HStack(spacing: Spacing.xs) {
            InItSymbol(.musicNote, scale: .row, tone: .inherited).offset(y: rising ? -34 : 0)
            InItSymbol(.musicNotes, scale: .row, tone: .inherited).offset(y: rising ? -52 : -6)
        }
        .foregroundStyle(colors.accent)
        .opacity(rising ? 0 : 1)
        .task(id: trigger) {
            rising = false
            withAnimation(.easeOut(duration: 1.3)) { rising = true }
        }
        .accessibilityHidden(true)
    }
}

extension View {
    /// Plays a flourish each time `trigger` changes.
    func miloFlourish(_ flourish: MiloFlourish?, trigger: Int) -> some View {
        modifier(MiloFlourishModifier(flourish: flourish, trigger: trigger))
    }

    /// Plays the haptic that goes with a Milo reaction. No-op where haptics don't exist.
    func miloHaptic(_ haptic: MiloHaptic?, trigger: Int) -> some View {
        #if os(iOS)
            sensoryFeedback(trigger: trigger) { _, _ in
                haptic.flatMap(OnboardingHaptics.feedback(for:))
            }
        #else
            self
        #endif
    }
}

/// The one place onboarding's haptics are decided. Views never pick a haptic: the view model
/// publishes one pulse per action and a single `miloHaptic` modifier plays it, so an action can't
/// stack two. Idle animations never publish pulses.
enum OnboardingHaptics {
    #if os(iOS)
        static func feedback(for haptic: MiloHaptic) -> SensoryFeedback {
            switch haptic {
            case .selection: .selection
            case .soft: .impact(flexibility: .soft)
            case .light: .impact(weight: .light)
            case .medium: .impact(weight: .medium)
            case .heavy: .impact(weight: .heavy)
            case .success: .success
            case .warning: .warning
            }
        }
    #endif
}
