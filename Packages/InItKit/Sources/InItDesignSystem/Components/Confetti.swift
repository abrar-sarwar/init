import SwiftUI

/// A short burst of paper confetti for milestones. Decorative: it never carries information and is
/// hidden from assistive technology.
///
/// Under Reduce Motion the pieces are scattered once and stay still, so the moment still reads as
/// a celebration without anything flying across the screen.
public struct ConfettiBurst: View {
    private let isActive: Bool
    private let spread: CGFloat
    private let pieceCount: Int
    @State private var start: Date?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colors) private var colors

    /// One pass of the burst, in seconds.
    static let duration: Double = 2.2

    public init(isActive: Bool, spread: CGFloat = 160, pieceCount: Int = 22) {
        self.isActive = isActive
        self.spread = spread
        self.pieceCount = pieceCount
    }

    public var body: some View {
        ZStack {
            if isActive {
                if reduceMotion {
                    pieces(progress: 0.42)
                } else {
                    TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { context in
                        let elapsed = context.date.timeIntervalSince(start ?? context.date)
                        // Loops with a pause, so a held celebration keeps a gentle pulse of confetti.
                        let cycle = elapsed.truncatingRemainder(dividingBy: Self.duration * 1.6)
                        pieces(progress: min(1, cycle / Self.duration))
                            .opacity(cycle > Self.duration ? 0 : 1)
                    }
                }
            }
        }
        .onAppear { start = Date() }
        .onChange(of: isActive) { _, active in
            if active {
                start = Date()
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func pieces(progress: Double) -> some View {
        let palette = [colors.butter, colors.coral, colors.sky, colors.lavender, colors.highlight]
        return ZStack {
            ForEach(0 ..< pieceCount, id: \.self) { index in
                let piece = Self.piece(index, of: pieceCount, progress: progress, spread: spread)
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(palette[index % palette.count])
                    .frame(width: index.isMultiple(of: 3) ? 7 : 5, height: index.isMultiple(of: 3) ? 7 : 11)
                    .rotationEffect(.degrees(piece.rotation))
                    .offset(piece.offset)
                    .opacity(piece.opacity)
            }
        }
    }

    /// Where one piece is at `progress` (0…1). Deterministic: the same index always flies the same way.
    static func piece(
        _ index: Int,
        of count: Int,
        progress: Double,
        spread: CGFloat
    ) -> (offset: CGSize, rotation: Double, opacity: Double) {
        // A cheap, stable scatter: no random numbers, so previews, tests and reruns match.
        let unit = Double((index * 73 + 19) % 101) / 100
        let other = Double((index * 37 + 53) % 89) / 88
        let angle = (Double(index) / Double(max(count, 1)) + unit * 0.08) * 2 * .pi
        let reach = spread * (0.45 + 0.55 * other)
        let ease = 1 - pow(1 - progress, 3)
        let x = cos(angle) * reach * ease
        // Up and out first, then gravity takes over.
        let y = sin(angle) * reach * 0.6 * ease - reach * 0.5 * ease + reach * 0.9 * progress * progress
        let fade = progress < 0.7 ? 1 : max(0, 1 - (progress - 0.7) / 0.3)
        return (CGSize(width: x, height: y), unit * 360 + progress * 420 * (index.isMultiple(of: 2) ? 1 : -1), fade)
    }
}
