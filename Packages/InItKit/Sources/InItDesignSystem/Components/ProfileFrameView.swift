import SwiftUI

/// The profile frames that exist, drawn in the pea-pod style from design tokens only. An id the design system does
/// not know (locked, retired, mistyped) has no style, and a frame view for it draws nothing.
public enum ProfileFrameStyle: String, CaseIterable, Sendable {
    case leaf
    case bloom
    /// Verified by the server: Finisher (a challenge seen through with others).
    case finisher
    /// Verified by the server: a circle's steady month, for a member who took part.
    case steadymonth

    /// `profileframe:leaf` or just `leaf`. `nil` for anything else.
    public init?(rewardID: String?) {
        guard let rewardID else { return nil }
        let prefix = "profileframe:"
        if rewardID.hasPrefix(prefix) {
            self.init(rawValue: String(rewardID.dropFirst(prefix.count)))
        } else if rewardID.contains(":") {
            return nil
        } else {
            self.init(rawValue: rewardID)
        }
    }

    /// The ring's thickness as a share of the whole, so the picture inside shrinks a little instead of the frame
    /// growing past its layout box (a 28 pt list row stays 28 pt).
    var band: CGFloat {
        switch self {
        case .leaf: 0.16
        case .bloom: 0.2
        case .finisher: 0.18
        case .steadymonth: 0.2
        }
    }

    /// The diameter of the picture that sits inside a frame of `size`.
    public func innerSize(for size: CGFloat) -> CGFloat {
        size * (1 - 2 * band)
    }
}

/// A frame around a circular picture. The whole view is `size` square; the picture is drawn smaller, inside.
/// With no style (nil, locked or unknown id) the picture is shown at full size, unframed.
public struct ProfileFrameView<Content: View>: View {
    private let style: ProfileFrameStyle?
    private let size: CGFloat
    private let content: (CGFloat) -> Content

    /// - Parameter content: builds the picture for the diameter it should be drawn at.
    public init(rewardID: String?, size: CGFloat, @ViewBuilder content: @escaping (CGFloat) -> Content) {
        style = ProfileFrameStyle(rewardID: rewardID)
        self.size = size
        self.content = content
    }

    public var body: some View {
        ZStack {
            if let style {
                content(style.innerSize(for: size))
                FrameArt(style: style, size: size)
            } else {
                content(size)
            }
        }
        .frame(width: size, height: size)
    }
}

/// The art alone, `size` square.
struct FrameArt: View {
    let style: ProfileFrameStyle
    let size: CGFloat
    @Environment(\.colors) private var colors

    private var compact: Bool {
        size < 44
    }

    var body: some View {
        let band = size * style.band
        let mid = (size - band) / 2
        ZStack {
            switch style {
            case .leaf:
                // A thin vine ring with two rounds of leaves along it, the outer ones paler.
                let count = compact ? 7 : 12
                Circle().strokeBorder(colors.accentStrong, lineWidth: max(1, band * 0.16)).padding(band * 0.42)
                PetalRing(count: count, radius: mid, length: band * 1.9, width: band * 0.8, phase: 0).fill(colors.accent)
                PetalRing(count: count, radius: mid, length: band * 1.4, width: band * 0.6, phase: .pi / CGFloat(count))
                    .fill(colors.highlight)
            case .bloom:
                // Rounder: a soft ring carrying blossoms in warm colours, with a leaf between each.
                let count = compact ? 5 : 9
                Circle().strokeBorder(colors.highlight, lineWidth: band * 0.5).padding(band * 0.25)
                PetalRing(count: count, radius: mid, length: band * 1.5, width: band * 0.55, phase: .pi / CGFloat(count))
                    .fill(colors.accent)
                BlossomRing(count: count, radius: mid, petal: band * 0.27, phase: 0).fill(colors.coral)
                BlossomRing(count: count, radius: mid, petal: band * 0.27, phase: 0, centerOnly: true).fill(colors.butter)
            case .finisher:
                // A laurel wreath: two sprays of leaves rising from the bottom, open at the top, tied with a berry at the bottom.
                let count = compact ? 5 : 8
                let gap: CGFloat = .pi / 5
                Circle().strokeBorder(colors.accentStrong, lineWidth: max(1, band * 0.14)).padding(band * 0.5)
                PetalRing(
                    count: count, radius: mid, length: band * 1.6, width: band * 0.62, phase: -.pi / 2 + gap * 2, span: .pi - gap * 3,
                    closed: false
                ).fill(colors.accent)
                PetalRing(
                    count: count, radius: mid, length: band * 1.6, width: band * 0.62, phase: -.pi / 2 - gap * 2 - (.pi - gap * 3),
                    span: .pi - gap * 3, closed: false
                ).fill(colors.accent)
                BlossomRing(count: 1, radius: mid, petal: band * 0.3, phase: .pi / 2, centerOnly: true).fill(colors.butter)
            case .steadymonth:
                // Linked days: two thin rings with leaves between them, and a small round bead between each pair of leaves.
                let count = compact ? 8 : 15
                Circle().strokeBorder(colors.accentStrong, lineWidth: max(1, band * 0.12)).padding(band * 0.12)
                Circle().strokeBorder(colors.highlight, lineWidth: max(1, band * 0.12)).padding(band * 0.72)
                PetalRing(count: count, radius: mid, length: band * 1.1, width: band * 0.5, phase: 0).fill(colors.accent)
                BlossomRing(count: count, radius: mid, petal: band * 0.22, phase: .pi / CGFloat(count), centerOnly: true)
                    .fill(colors.butter)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// Pointed leaves laid around a circle, each lying along the ring.
struct PetalRing: Shape {
    let count: Int
    let radius: CGFloat
    let length: CGFloat
    let width: CGFloat
    let phase: CGFloat
    /// The angle the leaves cover (a full turn by default); `closed: false` puts a leaf at each end of a partial span.
    var span: CGFloat = 2 * .pi
    var closed = true

    func path(in rect: CGRect) -> Path {
        var path = Path()
        var leaf = Path()
        leaf.move(to: CGPoint(x: -length / 2, y: 0))
        leaf.addQuadCurve(to: CGPoint(x: length / 2, y: 0), control: CGPoint(x: 0, y: -width * 1.3))
        leaf.addQuadCurve(to: CGPoint(x: -length / 2, y: 0), control: CGPoint(x: 0, y: width * 1.3))
        for index in 0 ..< count {
            let steps = closed ? count : max(count - 1, 1)
            let angle = phase + span * CGFloat(index) / CGFloat(steps)
            let place = CGAffineTransform(rotationAngle: angle + .pi / 2 + .pi / 9)
                .concatenating(CGAffineTransform(
                    translationX: rect.midX + radius * cos(angle),
                    y: rect.midY + radius * sin(angle)
                ))
            path.addPath(leaf, transform: place)
        }
        return path
    }
}

/// Five-petal blossoms laid around a circle; `centerOnly` draws just their centres.
struct BlossomRing: Shape {
    let count: Int
    let radius: CGFloat
    let petal: CGFloat
    let phase: CGFloat
    var centerOnly = false

    func path(in rect: CGRect) -> Path {
        var path = Path()
        for index in 0 ..< count {
            let angle = phase + 2 * .pi * CGFloat(index) / CGFloat(count)
            let at = CGPoint(x: rect.midX + radius * cos(angle), y: rect.midY + radius * sin(angle))
            if centerOnly {
                path.addEllipse(in: CGRect(x: at.x - petal * 0.55, y: at.y - petal * 0.55, width: petal * 1.1, height: petal * 1.1))
            } else {
                for petalIndex in 0 ..< 5 {
                    let around = angle + 2 * .pi * CGFloat(petalIndex) / 5
                    let p = CGPoint(x: at.x + petal * 0.95 * cos(around), y: at.y + petal * 0.95 * sin(around))
                    path.addEllipse(in: CGRect(x: p.x - petal * 0.62, y: p.y - petal * 0.62, width: petal * 1.24, height: petal * 1.24))
                }
            }
        }
        return path
    }
}

/// A picture with its frame: the person's photo, or initials on a pea-green disc, inside whatever they wear. With no
/// frame this is exactly `Avatar` at `size`.
public struct FramedAvatar: View {
    private let initials: String
    private let url: URL?
    private let size: CGFloat
    private let frameID: String?

    public init(initials: String, url: URL? = nil, size: CGFloat = 44, frameID: String? = nil) {
        self.initials = initials
        self.url = url
        self.size = size
        self.frameID = frameID
    }

    public var body: some View {
        if ProfileFrameStyle(rewardID: frameID) == nil {
            Avatar(initials: initials, url: url, size: size)
        } else {
            ProfileFrameView(rewardID: frameID, size: size) { inner in
                Avatar(initials: initials, url: url, size: inner)
            }
        }
    }
}

#if os(iOS)
    #Preview("Frames") {
        VStack(spacing: Spacing.lg) {
            ForEach(ProfileFrameStyle.allCases, id: \.self) { style in
                HStack(spacing: Spacing.lg) {
                    ForEach([28.0, 44, 64, 96], id: \.self) { size in
                        FramedAvatar(initials: "AB", size: size, frameID: "profileframe:\(style.rawValue)")
                    }
                }
            }
            FramedAvatar(initials: "AB", size: 64, frameID: "profileframe:unknown")
        }
        .padding()
        .theme(.matcha)
    }
#endif
