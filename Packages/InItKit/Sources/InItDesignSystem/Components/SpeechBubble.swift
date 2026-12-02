import SwiftUI

/// Something Milo says. Short lines only, set in `Typography.script`.
public struct SpeechBubble: View {
    public enum Tail: Sendable { case leading, bottom, top, none }

    private let text: String
    private let tail: Tail
    private let emphasized: Bool
    private let onIllustration: Bool
    @Environment(\.colors) private var colors

    /// - Parameter emphasized: a pea-green bubble for celebrations; white otherwise.
    /// - Parameter onIllustration: a paper-coloured bubble with ink text, for scenes that are a fixed
    ///   sunlit illustration whatever the app's appearance is.
    public init(_ text: String, tail: Tail = .leading, emphasized: Bool = false, onIllustration: Bool = false) {
        self.onIllustration = onIllustration
        self.text = text
        self.tail = tail
        self.emphasized = emphasized
    }

    public var body: some View {
        Text(text)
            .font(Typography.script)
            .foregroundStyle(onIllustration ? GardenPalette.ink.color : emphasized ? colors.textOnSelected : colors.textPrimary)
            .multilineTextAlignment(tail == .leading ? .leading : .center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, Spacing.lg)
            .padding(.vertical, Spacing.md)
            .background(fill, in: BubbleShape(tail: tail))
            .overlay {
                if !emphasized {
                    BubbleShape(tail: tail).stroke(
                        onIllustration ? GardenPalette.ink.color.opacity(0.18) : colors.border,
                        lineWidth: Size.hairline
                    )
                }
            }
            .padding(tailInsets)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Milo says: \(text)")
    }

    private var fill: Color {
        onIllustration ? GardenPalette.paper.color : emphasized ? colors.selected : colors.surface
    }

    /// Room for the tail, which is drawn outside the padded text box.
    private var tailInsets: EdgeInsets {
        switch tail {
        case .leading: EdgeInsets(top: 0, leading: BubbleShape.tailSize, bottom: 0, trailing: 0)
        case .bottom: EdgeInsets(top: 0, leading: 0, bottom: BubbleShape.tailSize, trailing: 0)
        case .top: EdgeInsets(top: BubbleShape.tailSize, leading: 0, bottom: 0, trailing: 0)
        case .none: EdgeInsets()
        }
    }
}

/// A rounded bubble with a small curved tail on one side.
struct BubbleShape: Shape {
    static let tailSize: CGFloat = 10
    let tail: SpeechBubble.Tail

    /// One continuous outline, walked clockwise from the top-left corner, with the tail worked into
    /// whichever edge it belongs to. A single path means it can be both filled and stroked cleanly.
    func path(in rect: CGRect) -> Path {
        let r = min(Radius.lg, rect.height / 2, rect.width / 2)
        let t = Self.tailSize
        let topLeft = CGPoint(x: rect.minX, y: rect.minY), topRight = CGPoint(x: rect.maxX, y: rect.minY)
        let bottomRight = CGPoint(x: rect.maxX, y: rect.maxY), bottomLeft = CGPoint(x: rect.minX, y: rect.maxY)
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + r, y: rect.minY))
        if tail == .top {
            let x = rect.midX
            path.addLine(to: CGPoint(x: x - t * 0.8, y: rect.minY))
            path.addQuadCurve(to: CGPoint(x: x - t * 0.3, y: rect.minY - t), control: CGPoint(x: x - t * 0.2, y: rect.minY - t * 0.4))
            path.addQuadCurve(to: CGPoint(x: x + t * 0.9, y: rect.minY), control: CGPoint(x: x + t * 0.5, y: rect.minY - t * 0.5))
        }
        path.addArc(tangent1End: topRight, tangent2End: bottomRight, radius: r)
        path.addArc(tangent1End: bottomRight, tangent2End: bottomLeft, radius: r)
        if tail == .bottom {
            let x = rect.midX
            path.addLine(to: CGPoint(x: x + t * 0.9, y: rect.maxY))
            path.addQuadCurve(to: CGPoint(x: x - t * 0.3, y: rect.maxY + t), control: CGPoint(x: x + t * 0.5, y: rect.maxY + t * 0.5))
            path.addQuadCurve(to: CGPoint(x: x - t * 0.8, y: rect.maxY), control: CGPoint(x: x - t * 0.2, y: rect.maxY + t * 0.4))
        }
        path.addArc(tangent1End: bottomLeft, tangent2End: topLeft, radius: r)
        if tail == .leading {
            // Low on short bubbles, near the top on tall ones, always clear of the corners.
            let y = min(max(rect.midY, rect.minY + r + t * 0.7), rect.maxY - r - t * 0.9, rect.minY + 34)
            path.addLine(to: CGPoint(x: rect.minX, y: y + t * 0.9))
            path.addQuadCurve(to: CGPoint(x: rect.minX - t, y: y + t * 0.5), control: CGPoint(x: rect.minX - t * 0.3, y: y + t * 0.9))
            path.addQuadCurve(to: CGPoint(x: rect.minX, y: y - t * 0.7), control: CGPoint(x: rect.minX - t * 0.4, y: y))
        }
        path.addArc(tangent1End: topLeft, tangent2End: topRight, radius: r)
        path.closeSubpath()
        return path
    }
}

/// Milo beside a line of dialogue: the standard way Milo talks on a screen.
public struct MiloSays: View {
    private let text: String
    private let state: MiloAnimationState
    private let size: CGFloat
    private let style: MiloStyle?
    private let emphasized: Bool

    /// - Parameter style: `nil` shows the signed-in user's own Milo.
    public init(
        _ text: String,
        state: MiloAnimationState = .happy,
        size: CGFloat = Size.miloCompanion,
        style: MiloStyle? = nil,
        emphasized: Bool = false
    ) {
        self.text = text
        self.state = state
        self.size = size
        self.style = style
        self.emphasized = emphasized
    }

    public var body: some View {
        HStack(alignment: .center, spacing: Spacing.xs) {
            MiloAvatarView(state: state, size: size, style: style)
                .accessibilityHidden(true)
            SpeechBubble(text, tail: .leading, emphasized: emphasized)
            Spacer(minLength: 0)
        }
    }
}

#if os(iOS)
    #Preview("Speech") {
        VStack(alignment: .leading, spacing: Spacing.xl) {
            MiloSays("One small step is enough to get started.")
            MiloSays("Look at us making progress!", state: .excited, emphasized: true)
            SpeechBubble("Hey! I'm Milo.", tail: .bottom)
        }
        .padding()
        .theme(.matcha)
    }
#endif
