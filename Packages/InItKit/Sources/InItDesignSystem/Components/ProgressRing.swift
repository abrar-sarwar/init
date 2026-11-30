import SwiftUI

/// Circular progress indicator with an accessible value. Use sparingly: one hero ring on a detail
/// screen. Rows and lists use `ProgressBar`.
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
            Circle().stroke(colors.progressTrack, lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: progress)
                .stroke(colors.progress, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(Motion.standard(reduceMotion: reduceMotion), value: progress)
            if progress >= 1 {
                Image(systemName: "checkmark")
                    .font(.system(size: size * 0.3, weight: .heavy))
                    .foregroundStyle(colors.progress)
                    .accessibilityHidden(true)
            }
        }
        .frame(width: size, height: size)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Progress")
        .accessibilityValue("\(Int((progress * 100).rounded())) percent")
    }
}

/// A slim horizontal progress bar. The default way to show how far along something is.
public struct ProgressBar: View {
    private let progress: Double
    private let height: CGFloat
    @Environment(\.colors) private var colors
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(progress: Double, height: CGFloat = Size.progressBarHeight) {
        self.progress = min(max(progress, 0), 1)
        self.height = height
    }

    public var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(colors.progressTrack)
                Capsule().fill(colors.progress)
                    // A started bar always shows at least a round cap, so "a little" is visible.
                    .frame(width: progress > 0 ? max(height, proxy.size.width * progress) : 0)
                    .animation(Motion.standard(reduceMotion: reduceMotion), value: progress)
            }
        }
        .frame(height: height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Progress")
        .accessibilityValue("\(Int((progress * 100).rounded())) percent")
    }
}

// Previews use the SwiftUI macro plugin, which only ships with Xcode. Guarded so plain
// `swift build` on macOS (used for CI-less verification) still succeeds.
#if os(iOS)
    #Preview("Progress") {
        VStack(spacing: Spacing.lg) {
            HStack(spacing: Spacing.lg) {
                ProgressRing(progress: 0.2)
                ProgressRing(progress: 0.66)
                ProgressRing(progress: 1)
            }
            ProgressBar(progress: 0.05)
            ProgressBar(progress: 0.6)
            ProgressBar(progress: 1)
        }
        .padding()
        .theme(.matcha)
    }
#endif
