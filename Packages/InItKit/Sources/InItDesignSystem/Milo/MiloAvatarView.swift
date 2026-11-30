import SwiftUI

/// Mood vocabulary shared with any renderer. Mirrors `InItCore.MiloMood` by raw value so the
/// design system stays free of domain imports.
public enum MiloExpression: String, Sendable, CaseIterable {
    case happy
    case thinking
    case cheering
    case sleepy
}

/// ⚠️ PLACEHOLDER MASCOT ⚠️
///
/// A shape-based stand-in for Milo. It exists so screens can be composed and tested now.
/// The real mascot will be a Rive animation; replace the body of this view (or swap the view
/// behind `MiloAvatarView`) without touching call sites. Keep the public API stable.
public struct MiloAvatarView: View {
    private let expression: MiloExpression
    private let size: CGFloat
    @Environment(\.colors) private var colors
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var breathing = false

    public init(expression: MiloExpression = .happy, size: CGFloat = 120) {
        self.expression = expression
        self.size = size
    }

    public var body: some View {
        ZStack {
            // Body
            RoundedRectangle(cornerRadius: size * 0.42, style: .continuous)
                .fill(LinearGradient(colors: [colors.accent, colors.accentStrong], startPoint: .top, endPoint: .bottom))
                .frame(width: size, height: size * 0.92)
            // Cheeks
            HStack(spacing: size * 0.42) {
                Circle().fill(colors.danger.opacity(0.25)).frame(width: size * 0.14)
                Circle().fill(colors.danger.opacity(0.25)).frame(width: size * 0.14)
            }
            .offset(y: size * 0.12)
            // Eyes
            HStack(spacing: size * 0.22) {
                eye
                eye
            }
            .offset(y: -size * 0.06)
            // Mouth
            mouth.offset(y: size * 0.16)
        }
        .scaleEffect(breathing ? 1.03 : 1)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(Motion.gentleLoop(reduceMotion: reduceMotion)) { breathing = true }
        }
        .accessibilityLabel("Milo, your companion")
        .accessibilityValue(expression.rawValue)
    }

    @ViewBuilder private var eye: some View {
        switch expression {
        case .sleepy:
            Capsule().fill(colors.textOnAccent).frame(width: size * 0.12, height: size * 0.03)
        case .cheering:
            Image(systemName: "sparkle").font(.system(size: size * 0.12, weight: .bold)).foregroundStyle(colors.textOnAccent)
        case .happy, .thinking:
            Circle().fill(colors.textOnAccent).frame(width: size * 0.1)
        }
    }

    @ViewBuilder private var mouth: some View {
        switch expression {
        case .happy, .cheering:
            Arc().stroke(colors.textOnAccent, style: StrokeStyle(lineWidth: size * 0.035, lineCap: .round))
                .frame(width: size * 0.22, height: size * 0.1)
        case .thinking:
            Capsule().fill(colors.textOnAccent).frame(width: size * 0.1, height: size * 0.035).offset(x: size * 0.05)
        case .sleepy:
            Circle().fill(colors.textOnAccent).frame(width: size * 0.06)
        }
    }
}

private struct Arc: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.addArc(
            center: CGPoint(x: rect.midX, y: rect.minY),
            radius: rect.width / 2,
            startAngle: .degrees(20),
            endAngle: .degrees(160),
            clockwise: false
        )
        return path
    }
}

// Previews use the SwiftUI macro plugin, which only ships with Xcode. Guarded so plain
// `swift build` on macOS (used for CI-less verification) still succeeds.
#if os(iOS)
    #Preview("Milo expressions") {
        HStack(spacing: Spacing.lg) {
            ForEach(MiloExpression.allCases, id: \.self) { expression in
                VStack {
                    MiloAvatarView(expression: expression, size: 72)
                    Text(expression.rawValue).font(Typography.caption)
                }
            }
        }
        .padding()
        .theme(.matcha)
    }
#endif
