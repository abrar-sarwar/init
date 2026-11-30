import SwiftUI

/// A circle, drawn as its members' Milos sitting together in a pea pod.
///
/// The view draws exactly the members it is given: who belongs in the pod, who the viewer may see
/// and in what order is decided before this point (`PodRoster` in the domain layer). Pass
/// `overflow` for members that exist but are not drawn so the count stays truthful.
///
/// - Static use (lists, search results, share cards): `animated: false`, no `onSelect`. One
///   accessibility element describes the pod.
/// - Interactive use (circle detail): `onSelect` makes each Milo a button with its owner's name.
public struct PodView: View {
    private let members: [PodMember]
    private let overflow: Int
    private let style: PodStyle
    private let mood: PodMood
    private let isClosed: Bool
    private let animated: Bool
    private let width: CGFloat
    private let maximumPeaSize: CGFloat
    private let showsViewerTag: Bool
    private let decoration: MiloStyle.Decoration
    private let onSelect: ((PodMember) -> Void)?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colors) private var colors

    /// - Parameters:
    ///   - width: the space the pod may use. The pod is as long as its members need, up to this.
    ///   - isClosed: draws a shut pod with nobody visible, for circles whose members the viewer may not see.
    public init(
        members: [PodMember],
        overflow: Int = 0,
        style: PodStyle = .garden,
        mood: PodMood = .calm,
        isClosed: Bool = false,
        animated: Bool = true,
        width: CGFloat,
        maximumPeaSize: CGFloat = PodLayout.defaultMaximumPeaSize,
        showsViewerTag: Bool = false,
        decorationID: String? = nil,
        onSelect: ((PodMember) -> Void)? = nil
    ) {
        // An unknown or missing id simply draws no decoration.
        decoration = decorationID.flatMap(MiloStyle.Decoration.init(rawValue:)) ?? .none
        self.members = members
        self.overflow = max(0, overflow)
        self.style = style
        self.mood = mood
        self.isClosed = isClosed
        self.animated = animated
        self.width = width
        self.maximumPeaSize = maximumPeaSize
        self.showsViewerTag = showsViewerTag
        self.onSelect = onSelect
    }

    private var layout: PodLayout {
        PodLayout(count: isClosed ? 0 : members.count, availableWidth: width, maximumPeaSize: maximumPeaSize)
    }

    public var body: some View {
        let layout = layout
        ZStack(alignment: .topLeading) {
            PodShell(layout: layout, upperDip: layout.topDip, lowerDip: layout.bottomDip)
                .fill(style.back.color)
            PodStem(layout: layout).fill(style.stem.color)
            PodDecorationView(decoration: decoration, layout: layout)
            if !isClosed {
                ForEach(Array(zip(members, layout.slots)), id: \.0.id) { member, slot in
                    seat(member, slot: slot)
                        .transition(.asymmetric(
                            insertion: .offset(y: -layout.peaSize * 1.4).combined(with: .opacity),
                            removal: .scale(scale: 0.4).combined(with: .opacity)
                        ))
                }
            }
            // The front of the shell is drawn over the Milos' feet, so it sits above every seat.
            PodShell(layout: layout, upperDip: isClosed ? layout.topDip : layout.lipDip, lowerDip: layout.bottomDip)
                .fill(style.front.color)
                .allowsHitTesting(false)
                .zIndex(10)
            PodSheen(layout: layout, dip: (isClosed ? layout.topDip : layout.lipDip) + layout.peaSize * 0.1)
                .stroke(style.sheen.color.opacity(0.8), style: StrokeStyle(lineWidth: max(1, layout.peaSize * 0.055), lineCap: .round))
                .allowsHitTesting(false)
                .zIndex(11)
            if isClosed {
                closedDetails(layout)
            }
            if case .celebrating = mood {
                ConfettiBurst(isActive: true, spread: layout.size.width * 0.5)
                    .frame(width: layout.size.width, height: layout.size.height)
                    .allowsHitTesting(false)
                    .zIndex(12)
            }
        }
        .frame(width: layout.size.width, height: layout.size.height)
        .overlay(alignment: .bottomTrailing) {
            if overflow > 0 {
                overflowBadge(layout)
            }
        }
        .animation(Motion.bouncy(reduceMotion: reduceMotion || !animated), value: members.map(\.id))
        .frame(width: width)
        .accessibilityElement(children: onSelect == nil ? .ignore : .contain)
        .accessibilityLabel(Self.summary(names: members.map(\.name), overflow: overflow, isClosed: isClosed))
    }

    // MARK: Members

    private func state(for member: PodMember) -> MiloAnimationState {
        switch mood {
        case .calm: member.state
        case .celebrating: .celebrating
        case let .cheering(id): id == member.id ? .celebrating : member.state
        case let .welcoming(id): id == member.id ? .waving : member.state
        }
    }

    @ViewBuilder
    private func seat(_ member: PodMember, slot: PodLayout.Slot) -> some View {
        let milo = MiloAvatarView(
            state: state(for: member),
            size: slot.size,
            style: member.style,
            animated: animated,
            seed: member.seed,
            seated: true
        )
        .rotationEffect(.degrees(slot.rotation))
        .overlay(alignment: .top) {
            if showsViewerTag, member.isViewer {
                Text("you")
                    .font(Typography.scriptSmall)
                    .foregroundStyle(colors.textSecondary)
                    .fixedSize()
                    .offset(y: -slot.size * 0.34)
                    .accessibilityHidden(true)
            }
        }
        Group {
            if let onSelect {
                Button { onSelect(member) } label: { milo.contentShape(Rectangle()) }
                    .buttonStyle(.plain)
                    .accessibilityLabel(member.isViewer ? "Your Milo" : "\(member.name)'s Milo")
                    .accessibilityHint(member.isViewer ? "Shows what you've added to this circle" : "Shows \(member.name)'s profile")
            } else {
                milo.accessibilityHidden(true)
            }
        }
        .zIndex(slot.zIndex)
        .position(slot.center)
    }

    // MARK: Pieces

    /// A shut pod hints at who is inside without showing anyone.
    private func closedDetails(_ layout: PodLayout) -> some View {
        let bumps = 3
        return ForEach(0 ..< bumps, id: \.self) { index in
            let t = 0.3 + 0.2 * CGFloat(index)
            Ellipse()
                .fill(style.sheen.color.opacity(0.35))
                .frame(width: layout.peaSize * 0.62, height: layout.peaSize * 0.5)
                .position(
                    x: layout.size.width * t,
                    y: layout.tipY + PodLayout.dip(
                        (layout.topDip + layout.bottomDip) / 2,
                        atX: layout.size.width * t,
                        width: layout.size.width
                    )
                )
        }
        .allowsHitTesting(false)
        .zIndex(11)
    }

    private func overflowBadge(_ layout: PodLayout) -> some View {
        Text(layout.peaSize < 34 ? "+\(overflow)" : "+\(overflow) more")
            .font(Typography.label)
            .foregroundStyle(colors.textOnSelected)
            .padding(.horizontal, Spacing.sm)
            .padding(.vertical, Spacing.xs)
            .background(colors.selected, in: Capsule())
            .overlay(Capsule().strokeBorder(colors.background, lineWidth: 2))
            .offset(x: Spacing.xs, y: Spacing.xs)
            .accessibilityHidden(true)
    }

    /// The readable alternative to the drawing: "Pod with Alex, Jordan and 23 more."
    public static func summary(names: [String], overflow: Int, isClosed: Bool = false) -> String {
        if isClosed {
            return "A closed pod. Join this circle to see who is in it."
        }
        guard !names.isEmpty else {
            return overflow > 0 ? "Pod with \(overflow) \(overflow == 1 ? "member" : "members")" : "An empty pod"
        }
        var parts = names
        if overflow > 0 {
            parts.append("\(overflow) more")
        }
        let list: String = switch parts.count {
        case 1: parts[0]
        case 2: "\(parts[0]) and \(parts[1])"
        default: parts.dropLast().joined(separator: ", ") + " and " + (parts.last ?? "")
        }
        return "Pod with \(list)"
    }
}

// MARK: - Shapes

/// The area between two curves that share the pod's tips: the whole shell, or just its front.
struct PodShell: Shape {
    let layout: PodLayout
    let upperDip: CGFloat
    let lowerDip: CGFloat

    func path(in _: CGRect) -> Path {
        let w = layout.size.width, y = layout.tipY, a = PodLayout.shoulder
        let upper = PodLayout.controlDepth(for: upperDip), lower = PodLayout.controlDepth(for: lowerDip)
        var path = Path()
        path.move(to: CGPoint(x: 0, y: y))
        path.addCurve(
            to: CGPoint(x: w, y: y),
            control1: CGPoint(x: w * a, y: y + upper),
            control2: CGPoint(x: w * (1 - a), y: y + upper)
        )
        path.addCurve(
            to: CGPoint(x: 0, y: y),
            control1: CGPoint(x: w * (1 - a), y: y + lower),
            control2: CGPoint(x: w * a, y: y + lower)
        )
        path.closeSubpath()
        return path
    }
}

/// A highlight that follows the lip, stopping short of the tips.
struct PodSheen: Shape {
    let layout: PodLayout
    let dip: CGFloat

    func path(in _: CGRect) -> Path {
        let w = layout.size.width, y = layout.tipY, a = PodLayout.shoulder
        let depth = PodLayout.controlDepth(for: dip)
        var path = Path()
        path.move(to: CGPoint(x: 0, y: y))
        path.addCurve(
            to: CGPoint(x: w, y: y),
            control1: CGPoint(x: w * a, y: y + depth),
            control2: CGPoint(x: w * (1 - a), y: y + depth)
        )
        return path.trimmedPath(from: 0.12, to: 0.5)
    }
}

/// The stalk and its little leaf at one tip, and the hook at the other.
struct PodStem: Shape {
    let layout: PodLayout

    func path(in _: CGRect) -> Path {
        let p = layout.peaSize, y = layout.tipY, w = layout.size.width
        var path = Path()
        // Stalk: a short thick curve leaving the left tip.
        path.move(to: CGPoint(x: p * 0.16, y: y + p * 0.07))
        path.addQuadCurve(to: CGPoint(x: -p * 0.2, y: y - p * 0.26), control: CGPoint(x: -p * 0.12, y: y + p * 0.02))
        path.addQuadCurve(to: CGPoint(x: -p * 0.06, y: y - p * 0.31), control: CGPoint(x: -p * 0.16, y: y - p * 0.34))
        path.addQuadCurve(to: CGPoint(x: p * 0.22, y: y - p * 0.02), control: CGPoint(x: -p * 0.02, y: y - p * 0.1))
        path.closeSubpath()
        // Leaf lying back along the top of the shell.
        path.move(to: CGPoint(x: p * 0.08, y: y - p * 0.02))
        path.addQuadCurve(to: CGPoint(x: p * 0.56, y: y - p * 0.14), control: CGPoint(x: p * 0.26, y: y - p * 0.3))
        path.addQuadCurve(to: CGPoint(x: p * 0.08, y: y - p * 0.02), control: CGPoint(x: p * 0.36, y: y + p * 0.04))
        path.closeSubpath()
        // Hook at the far tip.
        path.move(to: CGPoint(x: w - p * 0.12, y: y + p * 0.06))
        path.addQuadCurve(to: CGPoint(x: w + p * 0.14, y: y - p * 0.1), control: CGPoint(x: w + p * 0.12, y: y + p * 0.06))
        path.addQuadCurve(to: CGPoint(x: w - p * 0.14, y: y - p * 0.02), control: CGPoint(x: w + p * 0.02, y: y - p * 0.02))
        path.closeSubpath()
        return path
    }
}

#if os(iOS)
    #Preview("Pods") {
        let looks: [MiloStyle] = [
            MiloStyle(accessoryID: "glasses"), MiloStyle(colorID: "peach", hatID: "beanie"),
            MiloStyle(colorID: "sky", accessoryID: "headphones"), MiloStyle(colorID: "lilac"),
            MiloStyle(colorID: "butter", hatID: "cap"), MiloStyle(colorID: "berry"),
        ]
        let people = looks.enumerated().map { PodMember(id: "\($0.offset)", name: "Sample \($0.offset)", style: $0.element) }
        return ScrollView {
            VStack(spacing: Spacing.xxl) {
                PodView(members: Array(people.prefix(1)), width: 320)
                PodView(members: Array(people.prefix(3)), mood: .celebrating, width: 320)
                PodView(members: people, overflow: 23, style: .plum, width: 320)
                PodView(members: [], isClosed: true, width: 200)
            }
            .padding()
        }
        .theme(.matcha)
    }
#endif
