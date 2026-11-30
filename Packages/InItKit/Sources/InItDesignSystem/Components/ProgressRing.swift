import SwiftUI

/// Circular progress indicator with an accessible value.
public struct ProgressRing: View {
    private let progress: Double
    private let lineWidth: CGFloat
    private let size: CGFloat
    @Environment(\.colors) private var colors
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(progress: Double, size: CGFloat = 56, lineWidth: CGFloat = 7) {
        self.progress = min(max(progress, 0), 1)
        self.size = size
        self.lineWidth = lineWidth
    }

    public var body: some View {
        ZStack {
            Circle().stroke(colors.accentSoft, lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: progress)
                .stroke(progress >= 1 ? colors.success : colors.accentStrong, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(Motion.standard(reduceMotion: reduceMotion), value: progress)
        }
        .frame(width: size, height: size)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Progress")
        .accessibilityValue("\(Int((progress * 100).rounded())) percent")
    }
}

// Previews use the SwiftUI macro plugin, which only ships with Xcode. Guarded so plain
// `swift build` on macOS (used for CI-less verification) still succeeds.
#if os(iOS)
    #Preview("Progress rings") {
        HStack(spacing: Spacing.lg) {
            ProgressRing(progress: 0.2)
            ProgressRing(progress: 0.66)
            ProgressRing(progress: 1)
        }
        .padding()
        .theme(.matcha)
    }
#endif
