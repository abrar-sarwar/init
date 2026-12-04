import SwiftUI

/// Wrapping layout for chips. Reports the size it actually uses: answering an unbounded width
/// proposal with an infinite width corrupts the layout of everything around it.
public struct FlowLayout: Layout {
    private let spacing: CGFloat
    public init(spacing: CGFloat = 8) {
        self.spacing = spacing
    }

    private func arrange(maxWidth: CGFloat, subviews: Subviews) -> (size: CGSize, frames: [CGRect]) {
        var frames: [CGRect] = []
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            var size = view.sizeThatFits(.unspecified)
            if size.width > maxWidth {
                // Wider than a whole row (a long label at a large text size): offer it the row. Chips
                // compress to one truncated line, text wraps. The answer is not clamped: an item that
                // cannot get that narrow reports its real width, so the layout's own minimum stays
                // honest (asked for zero width, it is the widest item's compressed width) and a stack
                // never places a sibling on top of it.
                size = view.sizeThatFits(ProposedViewSize(width: maxWidth, height: nil))
            }
            if x > 0, x + size.width > maxWidth {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            x += size.width + spacing
            widest = max(widest, x - spacing)
            rowHeight = max(rowHeight, size.height)
        }
        return (CGSize(width: widest, height: y + rowHeight), frames)
    }

    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
        let limit = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? .greatestFiniteMagnitude
        return arrange(maxWidth: limit, subviews: subviews).size
    }

    public func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        let frames = arrange(maxWidth: bounds.width, subviews: subviews).frames
        for (view, frame) in zip(subviews, frames) {
            view.place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                proposal: ProposedViewSize(width: frame.width, height: frame.height)
            )
        }
    }
}
