import SwiftUI

/// The onboarding garden: a patch of soil, the plant growing from it, and Milo beside it.
///
/// Drawn in a fixed 360 × 230 design space and scaled to the width it is given, so the plant and
/// Milo keep their relationship on every screen size. The view frames only what is there: from just
/// above the tallest thing (Milo, the plant, the cane) down to the soil, plus any `headroom` asked
/// for (room for Milo's speech bubble). So the garden itself gets taller as the plant grows, and an
/// early, small garden doesn't leave an empty sky. `zoom` crops in around the middle, for the
/// moments where Milo is the hero.
///
/// Everything shown comes from `GardenState`; changes animate (the stem grows by drawing more of
/// its path, a leaf unfurls from the point it grows from), and under Reduce Motion they simply appear.
public struct GardenView: View {
    private let state: GardenState
    private let milo: MiloAnimationState
    private let miloStyle: MiloStyle?
    /// Where Milo stands, as a fraction of the width. He walks there when it changes.
    private let miloX: CGFloat
    /// Fades Milo out, for the moment before he walks in.
    private let showsMilo: Bool
    /// Milo is watering the plant: a stream falls from his can to the roots and the plant stirs.
    private let isWatering: Bool
    /// A slow zoom out at the very end, so the whole garden is in view.
    private let isWide: Bool
    private let zoom: CGFloat
    /// Extra room above the tallest thing, in design units (the design is 230 tall).
    private let headroom: CGFloat
    /// Milo steps out in front, larger, even when his friends are together in the pod: the ending,
    /// where he turns to the person.
    private let featuresMilo: Bool
    /// Moves Milo off his spot (design units) and sizes him, for an entrance that is not just a walk
    /// to `miloX`: the welcome has him circle in toward the middle.
    private let miloOffset: CGSize
    private let miloScale: CGFloat
    /// Degrees Milo is turned, for the spin of his entrance.
    private let miloSpin: Double
    /// How much of the ground, plant and soil is shown: the welcome fades the garden in around him.
    private let groundOpacity: Double
    @Environment(\.reducedMotionEnabled) private var reduceMotion

    public static let designSize = CGSize(width: 360, height: 230)
    static let ground: CGFloat = 198
    static let root = CGPoint(x: 226, y: 196)

    public init(
        state: GardenState,
        milo: MiloAnimationState = .happy,
        miloStyle: MiloStyle? = nil,
        miloX: CGFloat = 0.3,
        showsMilo: Bool = true,
        isWatering: Bool = false,
        isWide: Bool = false,
        zoom: CGFloat = 1,
        headroom: CGFloat = 8,
        featuresMilo: Bool = false,
        miloOffset: CGSize = .zero,
        miloScale: CGFloat = 1,
        miloSpin: Double = 0,
        groundOpacity: Double = 1
    ) {
        self.state = state
        self.milo = milo
        self.miloStyle = miloStyle
        self.miloX = miloX
        self.showsMilo = showsMilo
        self.isWatering = isWatering
        self.isWide = isWide
        self.zoom = max(0.5, zoom)
        self.headroom = headroom
        self.featuresMilo = featuresMilo
        self.miloOffset = miloOffset
        self.miloScale = miloScale
        self.miloSpin = miloSpin
        self.groundOpacity = groundOpacity
    }

    /// The highest point anything in the garden reaches, in design units from the top.
    static func contentTop(_ state: GardenState, showsMilo: Bool) -> CGFloat {
        var top = ground - 14
        if showsMilo, !state.companionsTogether {
            top = min(top, ground - 34 - 46)
        }
        if state.companionsTogether {
            top = min(top, ground - 92)
        } else if state.companions > 0 {
            top = min(top, ground - 50)
        }
        if state.isPlanted {
            let tip = GardenPlant.point(state.growth).y - (state.hasBud ? 26 : 34)
            top = min(top, tip)
        }
        if state.hasSupport {
            top = min(top, 22)
        }
        return max(0, top)
    }

    /// How much of the design is shown, top to bottom.
    private var visibleTop: CGFloat {
        max(0, Self.contentTop(state, showsMilo: showsMilo) - headroom)
    }

    private var visibleHeight: CGFloat {
        Self.designSize.height - visibleTop
    }

    private var visibleWidth: CGFloat {
        Self.designSize.width / zoom
    }

    public var body: some View {
        GeometryReader { proxy in
            let k = proxy.size.width / visibleWidth
            ZStack(alignment: .topLeading) {
                GardenGround(k: k).opacity(groundOpacity)
                if state.hasSupport {
                    GardenSupport(k: k)
                        .transition(.asymmetric(insertion: .scale(scale: 0.2, anchor: .bottom).combined(with: .opacity), removal: .opacity))
                }
                // Friends stand behind the plant, so its leaves are never covered by them.
                GardenGathering(gathering: state.gathering, k: k)
                GardenPlant(state: state, k: k)
                    .opacity(groundOpacity)
                    // The plant stirs and stretches a little while it is watered.
                    .scaleEffect(isWatering ? 1.025 : 1, anchor: UnitPoint(x: Self.root.x / Self.designSize.width, y: 0.86))
                    .animation(reduceMotion ? nil : .spring(response: 0.9, dampingFraction: 0.5), value: isWatering)
                if isWatering, showsMilo {
                    GardenWaterStream(
                        from: CGPoint(x: miloX * Self.designSize.width + 72, y: Self.ground - 54),
                        k: k,
                        reduceMotion: reduceMotion
                    )
                    .transition(.opacity)
                    .accessibilityHidden(true)
                }
                companions(k: k)
                // Where Milo stands at rest, reported even while he is hidden, so a view outside the
                // garden (the welcome's icon) can bring him to exactly this spot.
                let restSize: CGFloat = featuresMilo ? 92 : 78
                Color.clear
                    .frame(width: restSize * k, height: restSize * k)
                    .anchorPreference(key: GardenMiloAnchorKey.self, value: .bounds) { $0 }
                    .position(x: miloX * Self.designSize.width * k, y: (Self.ground - restSize * 0.44) * k)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                if showsMilo, !state.companionsTogether || featuresMilo {
                    let size: CGFloat = featuresMilo ? 92 : 78
                    MiloAvatarView(state: milo, size: size * k, style: miloStyle, grounded: true)
                        .rotationEffect(.degrees(miloSpin))
                        .scaleEffect(miloScale, anchor: .bottom)
                        .position(
                            x: (miloX * Self.designSize.width + miloOffset.width) * k,
                            y: (Self.ground - size * 0.44 + miloOffset.height) * k
                        )
                        .transition(.opacity)
                        .accessibilityHidden(true)
                }
            }
            .frame(width: Self.designSize.width * k, height: Self.designSize.height * k, alignment: .topLeading)
            .scaleEffect(isWide ? 0.92 : 1, anchor: .bottom)
            // Show the visible window: centred across, and from `visibleTop` down to the soil.
            .offset(x: (proxy.size.width - Self.designSize.width * k) / 2, y: -visibleTop * k)
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
        }
        .aspectRatio(visibleWidth / visibleHeight, contentMode: .fit)
        .clipped()
        .animation(Motion.scene(reduceMotion: reduceMotion), value: state)
        .animation(Motion.scene(reduceMotion: reduceMotion), value: miloX)
        .animation(Motion.scene(reduceMotion: reduceMotion), value: isWide)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.description(of: state))
        .accessibilityIdentifier("garden")
    }

    // MARK: Companions

    /// Sample peas. They stand for "your people" in the illustration and are never anyone real.
    static let companionStyles = [
        MiloStyle(colorID: "peach", accessoryID: "scarf"),
        MiloStyle(colorID: "lilac", hatID: "beanie"),
        MiloStyle(colorID: "butter", accessoryID: "glasses"),
    ]

    @ViewBuilder
    private func companions(k: CGFloat) -> some View {
        if state.companionsTogether {
            // Everyone in one pod, Milo included: different peas, growing together.
            // When Milo has stepped out in front, the pod holds his friends and waits for him.
            let milo = featuresMilo ? [] : [PodMember(
                id: "milo",
                name: "Milo",
                style: miloStyle ?? .classic,
                isViewer: true,
                state: .proud
            )]
            let members = milo + Self.companionStyles.prefix(max(1, state.companions)).enumerated().map { index, style in
                PodMember(id: "sample-\(index)", name: "A friend", style: style, state: index == 1 ? .waving : .happy)
            }
            PodView(members: members, style: .garden, mood: .calm, width: (featuresMilo ? 136 : 160) * k, maximumPeaSize: 42 * k)
                .position(x: (featuresMilo ? 104 : 96) * k, y: (Self.ground - (featuresMilo ? 52 : 46)) * k)
                .transition(.scale(scale: 0.6, anchor: .bottom).combined(with: .opacity))
                .accessibilityHidden(true)
        } else {
            let spots: [(x: CGFloat, state: MiloAnimationState)] = [(28, .waving), (322, .happy), (176, .curious)]
            ForEach(0 ..< state.companions, id: \.self) { index in
                MiloAvatarView(state: spots[index].state, size: 46 * k, style: Self.companionStyles[index], animated: true, seed: index + 3)
                    .position(x: spots[index].x * k, y: (Self.ground - 20) * k)
                    .transition(.move(edge: index == 0 ? .leading : .trailing).combined(with: .opacity))
                    .accessibilityHidden(true)
            }
        }
    }

    /// What the garden shows, in words, for VoiceOver.
    static func description(of state: GardenState) -> String {
        guard state.isPlanted else { return "A patch of soil" }
        var parts = [state.growth < 0.1 ? "A seed in the soil" : "A young pea plant"]
        if !state.leaves.isEmpty {
            parts.append(state.leaves.count == 1 ? "with one leaf" : "with \(state.leaves.count) leaves")
        }
        if state.hasBud {
            parts.append("a bud at the top")
        }
        if state.hasSupport {
            parts.append("a cane to climb")
        }
        if !state.peas.isEmpty {
            parts.append(state.peas.count == 1 ? "one pea for a commitment" : "\(state.peas.count) peas for commitments")
        }
        if state.hasPod {
            parts.append("and a pea pod")
        }
        return parts.joined(separator: ", ")
    }
}

// MARK: - Ground

/// The soil the plant grows from and the line of the ground, with a few tufts.
private struct GardenGround: View {
    let k: CGFloat

    var body: some View {
        ZStack(alignment: .topLeading) {
            // The ground line runs the full width with a gentle rise and fall.
            Path { path in
                path.move(to: CGPoint(x: 0, y: GardenView.ground * k))
                path.addCurve(
                    to: CGPoint(x: 360 * k, y: (GardenView.ground - 2) * k),
                    control1: CGPoint(x: 120 * k, y: (GardenView.ground - 6) * k),
                    control2: CGPoint(x: 240 * k, y: (GardenView.ground + 5) * k)
                )
            }
            .stroke(GardenPalette.ink.color.opacity(0.35), style: StrokeStyle(lineWidth: 1.4 * k, lineCap: .round))
            // The mound of turned soil.
            Ellipse().fill(GardenPalette.soil.color)
                .frame(width: 118 * k, height: 24 * k)
                .position(x: GardenView.root.x * k, y: (GardenView.ground + 4) * k)
            Ellipse().fill(GardenPalette.soilLight.color)
                .frame(width: 70 * k, height: 7 * k)
                .position(x: (GardenView.root.x - 14) * k, y: (GardenView.ground - 2) * k)
            ForEach(Array([(42.0, 1.0), (150.0, -1.0), (318.0, 1.0)].enumerated()), id: \.offset) { _, tuft in
                GardenTuft(k: k, flip: tuft.1).position(x: tuft.0 * k, y: (GardenView.ground - 5) * k)
            }
        }
    }
}

private struct GardenTuft: View {
    let k: CGFloat
    let flip: Double

    var body: some View {
        Path { path in
            path.move(to: CGPoint(x: 4 * k, y: 10 * k))
            path.addQuadCurve(to: CGPoint(x: 0, y: 0), control: CGPoint(x: 0, y: 6 * k))
            path.move(to: CGPoint(x: 6 * k, y: 10 * k))
            path.addQuadCurve(to: CGPoint(x: 9 * k, y: 1 * k), control: CGPoint(x: 9 * k, y: 7 * k))
            path.move(to: CGPoint(x: 5 * k, y: 10 * k))
            path.addLine(to: CGPoint(x: 5 * k, y: 2 * k))
        }
        .stroke(GardenPalette.stem.color.opacity(0.7), style: StrokeStyle(lineWidth: 1.3 * k, lineCap: .round))
        .frame(width: 10 * k, height: 10 * k)
        .scaleEffect(x: flip)
    }
}

// MARK: - Support

/// A bamboo cane with a few turns of twine, for the vine to climb.
private struct GardenSupport: View {
    let k: CGFloat

    var body: some View {
        ZStack(alignment: .topLeading) {
            Path { path in
                path.move(to: CGPoint(x: 252 * k, y: 200 * k))
                path.addLine(to: CGPoint(x: 246 * k, y: 26 * k))
            }
            .stroke(GardenPalette.cane.color, style: StrokeStyle(lineWidth: 5 * k, lineCap: .round))
            ForEach([60.0, 112.0, 164.0], id: \.self) { y in
                Path { path in
                    path.move(to: CGPoint(x: 243 * k, y: y * k))
                    path.addQuadCurve(to: CGPoint(x: 254 * k, y: (y + 4) * k), control: CGPoint(x: 249 * k, y: (y + 7) * k))
                }
                .stroke(GardenPalette.twine.color, style: StrokeStyle(lineWidth: 1.6 * k, lineCap: .round))
            }
        }
    }
}

// MARK: - Plant

/// The stem, its leaves, a bud and a pod.
struct GardenPlant: View {
    let state: GardenState
    let k: CGFloat

    /// The stem's curve, from the soil to its full height.
    static let p0 = GardenView.root
    static let p1 = CGPoint(x: 204, y: 136)
    static let p2 = CGPoint(x: 258, y: 84)
    static let p3 = CGPoint(x: 232, y: 18)

    /// A point `t` of the way along the stem, in design units.
    static func point(_ t: Double) -> CGPoint {
        let u = 1 - t
        let a = u * u * u, b = 3 * u * u * t, c = 3 * u * t * t, d = t * t * t
        return CGPoint(
            x: a * p0.x + b * p1.x + c * p2.x + d * p3.x,
            y: a * p0.y + b * p1.y + c * p2.y + d * p3.y
        )
    }

    /// The stem's direction at `t`, in degrees from pointing straight up.
    static func heading(_ t: Double) -> Double {
        let u = 1 - t
        let dx = 3 * u * u * (p1.x - p0.x) + 6 * u * t * (p2.x - p1.x) + 3 * t * t * (p3.x - p2.x)
        let dy = 3 * u * u * (p1.y - p0.y) + 6 * u * t * (p2.y - p1.y) + 3 * t * t * (p3.y - p2.y)
        return atan2(dx, -dy) * 180 / .pi
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            if state.isPlanted, state.growth < 0.12 {
                // Just planted: the seed shows above the soil.
                MiloSeed(s: 90 * k).position(x: Self.p0.x * k, y: (Self.p0.y - 3) * k)
                    .transition(.opacity)
            }
            OnboardingStem(k: k, growth: state.isPlanted ? state.growth : 0)
                .fill(GardenPalette.stem.color)
            OnboardingStem(k: k, growth: state.isPlanted ? state.growth : 0, highlight: true)
                .fill(Color.white.opacity(0.16))
            if state.isPlanted, state.leaves.isEmpty, state.growth > 0.02 {
                // Before the first interest: the two small seed leaves of a new sprout.
                let tip = Self.point(state.growth)
                ForEach([-1.0, 1.0], id: \.self) { side in
                    Ellipse().fill(GardenPalette.leaves[0].color)
                        .overlay(Ellipse().stroke(GardenPalette.stem.color.opacity(0.7), lineWidth: 0.8 * k))
                        .frame(width: 11 * k, height: 6 * k)
                        .rotationEffect(.degrees(side * 28))
                        .position(x: (tip.x + side * 6) * k, y: (tip.y - 1) * k)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            ForEach(state.leaves) { leaf in
                // One leaf per interest, alternating sides up the stem.
                GardenLeaf(leaf: leaf, side: GardenState.leafSide(slot: leaf.slot), k: k, crowd: state.leaves.count)
                    .transition(.opacity)
            }
            if state.growth > 0.35 {
                // A tendril curling off the stem, as peas do.
                MiloTendril()
                    .stroke(GardenPalette.stem.color, style: StrokeStyle(lineWidth: 1.6 * k, lineCap: .round))
                    .frame(width: 18 * k, height: 22 * k)
                    .position(x: (Self.point(0.33).x + 10) * k, y: (Self.point(0.33).y - 10) * k)
                    .transition(.opacity)
            }
            ForEach(state.peas) { pea in
                GardenPea(pea: pea, leafCount: state.leaves.count, k: k)
            }
            if state.peas.isEmpty, state.hasPod {
                let attach = Self.point(0.62)
                GardenPod(k: k)
                    .rotationEffect(.degrees(28), anchor: .topLeading)
                    .position(x: (attach.x + 26) * k, y: (attach.y + 16) * k)
                    .transition(.scale(scale: 0.1, anchor: .topLeading).combined(with: .opacity))
            }
            if state.hasBud {
                let tip = Self.point(state.growth)
                GardenBud(k: k)
                    .rotationEffect(.degrees(Self.heading(state.growth)), anchor: .bottom)
                    .position(x: tip.x * k, y: (tip.y - 9) * k)
                    .transition(.scale(scale: 0.1, anchor: .bottom).combined(with: .opacity))
            }
        }
    }
}

/// The stem as a filled shape that is thick at the soil and thin at the tip, following the same
/// curve the leaves are placed on, so anything attached to the stem stays attached. `highlight`
/// draws just the lit left edge for a little roundness.
private struct OnboardingStem: Shape {
    let k: CGFloat
    var growth: Double
    var highlight = false

    var animatableData: Double {
        get { growth }
        set { growth = newValue }
    }

    /// Thick at the soil and thin at the tip, whatever the height: a young sprout is slender and
    /// thickens at the base as it grows, never ending in a blunt stub.
    static func width(at t: Double, growth: Double) -> Double {
        let base = 4.4 + 3.2 * min(1, growth / 0.6)
        let tip = 2.2
        return base + (tip - base) * min(1, t / max(0.01, growth))
    }

    func path(in _: CGRect) -> Path {
        var path = Path()
        guard growth > 0.005 else { return path }
        let steps = max(4, Int(growth * 40))
        var left: [CGPoint] = [], right: [CGPoint] = []
        for i in 0 ... steps {
            let t = growth * Double(i) / Double(steps)
            let c = GardenPlant.point(t)
            let h = GardenPlant.heading(t) * .pi / 180
            let w = Self.width(at: t, growth: growth) / 2
            // Perpendicular to the heading.
            left.append(CGPoint(x: (c.x - cos(h) * w) * k, y: (c.y - sin(h) * w) * k))
            right.append(CGPoint(x: (c.x + cos(h) * w) * k, y: (c.y + sin(h) * w) * k))
        }
        if highlight {
            let inner = left.enumerated().map { i, p -> CGPoint in
                let q = right[i]
                return CGPoint(x: p.x + (q.x - p.x) * 0.38, y: p.y + (q.y - p.y) * 0.38)
            }
            path.move(to: left[0])
            for p in left.dropFirst() {
                path.addLine(to: p)
            }
            for p in inner.reversed() {
                path.addLine(to: p)
            }
            path.closeSubpath()
            return path
        }
        path.move(to: left[0])
        for p in left.dropFirst() {
            path.addLine(to: p)
        }
        // A rounded tip, then back down the other side.
        if let last = right.last, let l = left.last {
            path.addQuadCurve(
                to: last,
                control: CGPoint(
                    x: (l.x + last.x) / 2 + (GardenPlant.point(growth + 0.01).x - GardenPlant.point(growth).x) * k * 4,
                    y: (l.y + last.y) / 2 + (GardenPlant.point(growth + 0.01).y - GardenPlant.point(growth).y) * k * 4
                )
            )
        }
        for p in right.reversed().dropFirst() {
            path.addLine(to: p)
        }
        path.closeSubpath()
        return path
    }
}

/// One leaf, attached to the stem by a short twig. Where it sits comes from its slot alone: the
/// height along the stem, the side, the angle and the length are all fixed for that slot, so a leaf
/// never moves when other leaves are added or removed. It is drawn directly at its place in the
/// garden's space (no rotating or mirroring a pre-drawn leaf), so the side it is on is the side it
/// is drawn on.
private struct GardenLeaf: View {
    let leaf: GardenState.Leaf
    let side: Double
    let k: CGFloat
    /// How many leaves the plant has: many leaves are drawn a little smaller.
    let crowd: Int
    @Environment(\.reducedMotionEnabled) private var reduceMotion
    /// 0 = just budded, 1 = unfurled. Springs past 1 a touch, so a new leaf settles into place.
    @State private var unfurl: Double = 0

    var body: some View {
        let geometry = LeafGeometry(leaf: leaf, side: side, crowd: crowd)
        let tone = GardenPalette.leaves[(abs(leaf.tone) + (side > 0 ? 0 : 1)) % GardenPalette.leaves.count].color
        GardenLeafShape(geometry: geometry, unfurl: unfurl, k: k)
            .fill(tone)
            .overlay(
                // The underside, seen along the lower edge: a deeper tone.
                GardenLeafShape(geometry: geometry, unfurl: unfurl, k: k, part: .under)
                    .fill(Color.black.opacity(0.22))
            )
            .overlay(
                // The upper surface catching the light.
                GardenLeafShape(geometry: geometry, unfurl: unfurl, k: k, part: .upper)
                    .fill(Color.white.opacity(0.16))
            )
            .overlay(
                GardenLeafShape(geometry: geometry, unfurl: unfurl, k: k)
                    .stroke(GardenPalette.stem.color.opacity(0.85), style: StrokeStyle(lineWidth: 1 * k, lineCap: .round, lineJoin: .round))
            )
            .overlay(
                GardenLeafVein(geometry: geometry, unfurl: unfurl, k: k)
                    .stroke(GardenPalette.stem.color.opacity(0.7), style: StrokeStyle(lineWidth: 0.9 * k, lineCap: .round))
            )
            .allowsHitTesting(false)
            .onAppear {
                if reduceMotion {
                    unfurl = 1
                } else {
                    // The right-hand leaf opens first and the left follows a beat later.
                    withAnimation(.spring(response: 0.7, dampingFraction: 0.6).delay(side > 0 ? 0 : 0.14)) { unfurl = 1 }
                }
            }
    }
}

/// Where a leaf attaches and where it points, in design units. Pure and deterministic.
struct LeafGeometry: Equatable {
    let base: CGPoint
    /// Unit direction the leaf points in.
    let direction: CGPoint
    let twig: CGFloat
    let length: CGFloat
    let width: CGFloat

    init(leaf: GardenState.Leaf, side: Double? = nil, crowd: Int) {
        self.init(slot: leaf.slot, side: side ?? GardenState.leafSide(slot: leaf.slot), crowd: crowd)
    }

    init(slot: Int, side: Double, crowd: Int) {
        let t = GardenState.leafPosition(slot: slot)
        let variation = GardenState.leafVariation(slot: slot, side: side)
        let scale = crowd > 5 ? max(0.68, 1 - Double(crowd - 5) * 0.03) : 1
        // Degrees clockwise from straight up: the stem's heading, then out to the leaf's side.
        let angle = (GardenPlant.heading(t) + side * (64 + variation.angle)) * .pi / 180
        base = GardenPlant.point(t)
        direction = CGPoint(x: sin(angle), y: -cos(angle))
        twig = 15 * scale
        length = 34 * scale * variation.length
        width = 13 * scale
    }

    /// Where the branchlet ends and the leaf begins.
    var attach: CGPoint {
        CGPoint(x: base.x + direction.x * twig, y: base.y + direction.y * twig - 2)
    }
}

/// The curved midrib of a leaf seen from the side, with the outline either side of it. The midrib
/// arcs up and out from the branchlet and the tip droops a little, like a real leaf holding its own
/// weight; the upper surface (toward the light) is fuller than the underside, which is what makes it
/// read as a leaf seen edge-on instead of a flat shape stuck on the stem.
struct LeafCurve {
    let geometry: LeafGeometry
    /// 0...1: how far the blade has opened.
    let blade: CGFloat

    /// A point along the midrib, 0 at the branchlet and 1 at the tip.
    func mid(_ t: CGFloat) -> CGPoint {
        let g = geometry
        let l = g.length * blade
        let d = g.direction
        // The way "up" bends the leaf: perpendicular to its direction, toward the top of the screen.
        let n = up
        // A cubic from the attach point: out along `direction`, lifting in the middle, dropping at the end.
        let p0 = g.attach
        let p1 = CGPoint(x: p0.x + d.x * l * 0.33 + n.x * l * 0.2, y: p0.y + d.y * l * 0.33 + n.y * l * 0.2)
        let p2 = CGPoint(x: p0.x + d.x * l * 0.7 + n.x * l * 0.2, y: p0.y + d.y * l * 0.7 + n.y * l * 0.2)
        let p3 = CGPoint(x: p0.x + d.x * l * 0.98 + n.x * l * 0.04, y: p0.y + d.y * l * 0.98 + n.y * l * 0.04)
        let u = 1 - t
        return CGPoint(
            x: u * u * u * p0.x + 3 * u * u * t * p1.x + 3 * u * t * t * p2.x + t * t * t * p3.x,
            y: u * u * u * p0.y + 3 * u * u * t * p1.y + 3 * u * t * t * p2.y + t * t * t * p3.y
        )
    }

    /// The unit normal that points toward the top of the screen.
    var up: CGPoint {
        let d = geometry.direction
        let a = CGPoint(x: -d.y, y: d.x)
        return a.y <= 0 ? a : CGPoint(x: d.y, y: -d.x)
    }

    /// Half the width of the blade at `t`, on the upper (`+1`) or lower (`-1`) side.
    func width(_ t: CGFloat, side: CGFloat) -> CGFloat {
        let base = geometry.width * blade
        let profile = sin(.pi * pow(t, 0.75))
        return base * profile * (side > 0 ? 1.0 : 0.5)
    }

    func edge(_ t: CGFloat, side: CGFloat) -> CGPoint {
        let m = mid(t)
        let w = width(t, side: side)
        return CGPoint(x: m.x + up.x * w * side, y: m.y + up.y * w * side)
    }

    static let steps = 12

    func outline() -> Path {
        var path = Path()
        path.move(to: mid(0))
        for i in 1 ... Self.steps {
            path.addLine(to: edge(CGFloat(i) / CGFloat(Self.steps), side: 1))
        }
        for i in stride(from: Self.steps, through: 0, by: -1) {
            path.addLine(to: edge(CGFloat(i) / CGFloat(Self.steps), side: -1))
        }
        path.closeSubpath()
        return path
    }

    /// The upper surface only: the lit half.
    func upperHalf() -> Path {
        var path = Path()
        path.move(to: mid(0))
        for i in 1 ... Self.steps {
            path.addLine(to: edge(CGFloat(i) / CGFloat(Self.steps), side: 1))
        }
        for i in stride(from: Self.steps, through: 0, by: -1) {
            path.addLine(to: mid(CGFloat(i) / CGFloat(Self.steps)))
        }
        path.closeSubpath()
        return path
    }

    /// The underside seen along the lower edge, darker.
    func underside() -> Path {
        var path = Path()
        path.move(to: mid(0))
        for i in 1 ... Self.steps {
            path.addLine(to: mid(CGFloat(i) / CGFloat(Self.steps)))
        }
        for i in stride(from: Self.steps, through: 0, by: -1) {
            path.addLine(to: edge(CGFloat(i) / CGFloat(Self.steps), side: -1))
        }
        path.closeSubpath()
        return path
    }

    func midrib() -> Path {
        var path = Path()
        path.move(to: mid(0.04))
        for i in 1 ... Self.steps {
            path.addLine(to: mid(0.04 + 0.86 * CGFloat(i) / CGFloat(Self.steps)))
        }
        return path
    }

    /// Side veins branching toward the upper edge.
    func veins() -> Path {
        var path = Path()
        for t in [0.3, 0.52, 0.72] as [CGFloat] {
            path.move(to: mid(t))
            path.addLine(to: edge(min(0.95, t + 0.14), side: 1).blended(with: mid(min(0.95, t + 0.14)), 0.25))
        }
        return path
    }
}

private extension CGPoint {
    func blended(with other: CGPoint, _ fraction: CGFloat) -> CGPoint {
        CGPoint(x: x + (other.x - x) * fraction, y: y + (other.y - y) * fraction)
    }
}

/// The leaf's branchlet, then its blade. `unfurl` first extends the branchlet (curving gently upward),
/// then opens the blade from its end.
private struct GardenLeafShape: Shape {
    let geometry: LeafGeometry
    var unfurl: Double
    let k: CGFloat
    /// Which part of the blade to draw: the whole outline, the lit upper half or the darker underside.
    enum Part { case whole, upper, under }
    var part = Part.whole

    var animatableData: Double {
        get { unfurl }
        set { unfurl = newValue }
    }

    func path(in _: CGRect) -> Path {
        let g = geometry
        let twigT = CGFloat(min(1, max(0, unfurl / 0.4)))
        let blade = CGFloat(max(0, (unfurl - 0.3) / 0.7))
        func scaled(_ p: CGPoint) -> CGPoint {
            CGPoint(x: p.x * k, y: p.y * k)
        }
        let transform = CGAffineTransform(scaleX: k, y: k)
        if part != .whole {
            guard blade > 0.01 else { return Path() }
            let curve = LeafCurve(geometry: g, blade: blade)
            return (part == .upper ? curve.upperHalf() : curve.underside()).applying(transform)
        }
        // Along the branchlet: a quad curve from the stem to `attach`, drawn as far as it has grown.
        let end = CGPoint(x: g.base.x + (g.attach.x - g.base.x) * twigT, y: g.base.y + (g.attach.y - g.base.y) * twigT)
        let control = CGPoint(
            x: g.base.x + (g.attach.x - g.base.x) * 0.5 * twigT,
            y: g.base.y + (g.attach.y - g.base.y) * 0.5 * twigT - 2.5 * twigT
        )
        var path = Path()
        path.move(to: scaled(g.base))
        path.addQuadCurve(to: scaled(end), control: scaled(control))
        guard blade > 0.01 else { return path }
        path.addPath(LeafCurve(geometry: g, blade: blade).outline().applying(transform))
        return path
    }
}

private struct GardenLeafVein: Shape {
    let geometry: LeafGeometry
    var unfurl: Double
    let k: CGFloat

    var animatableData: Double {
        get { unfurl }
        set { unfurl = newValue }
    }

    func path(in _: CGRect) -> Path {
        let blade = CGFloat(max(0, (unfurl - 0.5) / 0.5))
        guard blade > 0.01 else { return Path() }
        let curve = LeafCurve(geometry: geometry, blade: blade)
        var path = curve.midrib()
        path.addPath(curve.veins())
        return path.applying(CGAffineTransform(scaleX: k, y: k))
    }
}

/// A closed pea-flower bud with two small sepals.
private struct GardenBud: View {
    let k: CGFloat

    var body: some View {
        ZStack(alignment: .bottom) {
            Ellipse().fill(GardenPalette.bud.color)
                .overlay(Ellipse().stroke(GardenPalette.budShade.color, lineWidth: 1.4 * k))
                .frame(width: 13 * k, height: 18 * k)
                .offset(y: -4 * k)
            ForEach([-1.0, 1.0], id: \.self) { side in
                LeafShape().fill(GardenPalette.stem.color)
                    .frame(width: 9 * k, height: 5 * k)
                    .scaleEffect(x: side)
                    .rotationEffect(.degrees(side * -20))
                    .offset(x: CGFloat(side) * 4 * k)
            }
        }
        .frame(width: 22 * k, height: 24 * k)
    }
}

/// A pea pod hanging from the vine: a curved pod with pointed ends, open along its seam so three
/// peas show.
private struct GardenPod: View {
    let k: CGFloat

    var body: some View {
        ZStack {
            PeaPodOutline().fill(GardenPalette.pod.color)
                .overlay(PeaPodOutline().stroke(GardenPalette.podShade.color, lineWidth: 1.5 * k))
            ForEach(0 ..< 3, id: \.self) { index in
                Circle().fill(GardenPalette.leaves[2].color)
                    .overlay(Circle().stroke(GardenPalette.podShade.color, lineWidth: 1 * k))
                    .frame(width: 11 * k)
                    .offset(x: CGFloat(index - 1) * 12 * k, y: (index == 1 ? -3.5 : -2) * k)
            }
            // The seam, drawn over the peas' lower halves so they sit inside the pod.
            Path { path in
                path.move(to: CGPoint(x: 6 * k, y: 12 * k))
                path.addQuadCurve(to: CGPoint(x: 50 * k, y: 12 * k), control: CGPoint(x: 28 * k, y: 20 * k))
            }
            .stroke(GardenPalette.podShade.color, style: StrokeStyle(lineWidth: 1.6 * k, lineCap: .round))
        }
        .frame(width: 56 * k, height: 24 * k)
    }
}

/// A pod's outline: pointed at both ends, fuller below, with a slight upward curve.
private struct PeaPodOutline: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * w, y: rect.minY + y * h)
        }
        var path = Path()
        path.move(to: p(0, 0.25))
        path.addCurve(to: p(1, 0.2), control1: p(0.25, 0.0), control2: p(0.75, -0.05))
        path.addCurve(to: p(0, 0.25), control1: p(0.85, 1.15), control2: p(0.2, 1.1))
        path.closeSubpath()
        return path
    }
}

// MARK: - Peas

/// One pea: it grows on a short stalk from the branchlet of the leaf its commitment belongs to (the
/// interest it came from), at a fixed spot there. It bounces in once when it first appears, and
/// nothing else moves when another pea is added or taken away. A pea with no leaf hangs from the
/// stem.
private struct GardenPea: View {
    let pea: GardenState.Pea
    let leafCount: Int
    let k: CGFloat
    @Environment(\.reducedMotionEnabled) private var reduceMotion
    /// 0 = a bud on the branchlet, 1 = full size; springs past 1 for the bounce.
    @State private var grown: Double = 0
    /// Degrees of swing about the branchlet: starts out to one side and settles at rest.
    @State private var swing: Double = 0
    /// 0 → 1 over the little sparkle that confirms the commitment.
    @State private var sparkle: Double = 1

    private var anchor: (point: CGPoint, side: Double) {
        guard let slot = pea.anchorSlot else {
            return (GardenPlant.point(0.45), 1)
        }
        let side = GardenState.leafSide(slot: slot)
        return (LeafGeometry(slot: slot, side: side, crowd: leafCount).attach, side)
    }

    var body: some View {
        let (from, side) = anchor
        let offset = GardenState.peaOffset(index: pea.index)
        let target = CGPoint(x: from.x + side * offset.x, y: from.y + offset.y)
        let center = CGPoint(x: from.x + (target.x - from.x) * grown, y: from.y + (target.y - from.y) * grown)
        // The face appears once the pea is mostly grown, so it is a bud, then a pea, then a someone.
        let face = min(1, max(0, (grown - 0.55) / 0.35))
        ZStack {
            Path { path in
                path.move(to: CGPoint(x: from.x * k, y: from.y * k))
                path.addLine(to: CGPoint(x: center.x * k, y: (center.y - 5) * k))
            }
            .stroke(GardenPalette.stem.color, style: StrokeStyle(lineWidth: 1.3 * k, lineCap: .round))
            ZStack {
                Circle()
                    .fill(RadialGradient(
                        colors: [GardenPalette.leaves[2].color, GardenPalette.pod.color],
                        center: UnitPoint(x: 0.32, y: 0.28), startRadius: 0, endRadius: 8 * k
                    ))
                    .overlay(Circle().stroke(GardenPalette.podShade.color, lineWidth: 0.9 * k))
                    .overlay(alignment: .topLeading) {
                        Circle().fill(.white.opacity(0.5)).frame(width: 3 * k, height: 3 * k).offset(x: 2.6 * k, y: 2 * k)
                    }
                // A face that fades in: two eyes and a small smile.
                HStack(spacing: 3.2 * k) {
                    Circle().fill(GardenPalette.ink.color).frame(width: 1.5 * k, height: 1.5 * k)
                    Circle().fill(GardenPalette.ink.color).frame(width: 1.5 * k, height: 1.5 * k)
                }
                .offset(y: -0.6 * k)
                .opacity(face)
                Path { p in
                    p.move(to: CGPoint(x: 0, y: 0))
                    p.addQuadCurve(to: CGPoint(x: 3.4 * k, y: 0), control: CGPoint(x: 1.7 * k, y: 1.8 * k))
                }
                .stroke(GardenPalette.ink.color, style: StrokeStyle(lineWidth: 0.8 * k, lineCap: .round))
                .frame(width: 3.4 * k, height: 2 * k)
                .offset(y: 2.4 * k)
                .opacity(face)
            }
            .frame(width: 13 * k, height: 13 * k)
            .scaleEffect(max(0.05, grown))
            .position(x: center.x * k, y: center.y * k)
            // A few specks of light as it arrives.
            ForEach(0 ..< 5, id: \.self) { i in
                Capsule().fill(Color(red: 1, green: 0.93, blue: 0.6))
                    .frame(width: 1.4 * k, height: 3 * k)
                    .offset(y: -(7 + 7 * sparkle) * k)
                    .rotationEffect(.degrees(Double(i) * 72))
                    .position(x: center.x * k, y: center.y * k)
                    .opacity((1 - sparkle) * (grown > 0.8 ? 1 : 0))
            }
        }
        .modifier(SwingAnchor(point: CGPoint(x: from.x * k, y: from.y * k), degrees: swing * side))
        .allowsHitTesting(false)
        .onAppear {
            if reduceMotion {
                grown = 1
                sparkle = 1
            } else {
                sparkle = 0
                withAnimation(.spring(response: 0.55, dampingFraction: 0.5)) { grown = 1 }
                withAnimation(.easeOut(duration: 0.7).delay(0.35)) { sparkle = 1 }
                swing = 16
                withAnimation(.spring(response: 0.9, dampingFraction: 0.3).delay(0.45)) { swing = 0 }
            }
        }
        .accessibilityHidden(true)
    }
}

/// Rotates its content about a point, so a pea swings from the branchlet it hangs from.
private struct SwingAnchor: ViewModifier {
    let point: CGPoint
    let degrees: Double

    func body(content: Content) -> some View {
        content.transformEffect(
            CGAffineTransform(translationX: point.x, y: point.y)
                .rotated(by: CGFloat(degrees) * .pi / 180)
                .translatedBy(x: -point.x, y: -point.y)
                .concatenating(.identity)
        )
    }
}

// MARK: - Watering

/// Water falling from Milo's can to the roots: a short stream of drops, each on its own phase.
/// Drawn on a 30 fps timeline, and still (a few drops hanging in the air) under Reduce Motion.
private struct GardenWaterStream: View {
    let from: CGPoint
    let k: CGFloat
    let reduceMotion: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: reduceMotion)) { context in
            let t = reduceMotion ? 0.5 : context.date.timeIntervalSinceReferenceDate
            Canvas { canvas, _ in
                let fall = max(24, GardenView.ground - 4 - from.y)
                for index in 0 ..< 7 {
                    let phase = reduceMotion ? Double(index) / 7 : (t * 1.1 + Double(index) / 7).truncatingRemainder(dividingBy: 1)
                    let y = from.y + fall * phase
                    // The stream bends down and slightly toward the roots as it falls.
                    // The stream leans toward the plant's roots as it falls, and lands there.
                    let x = from.x + (GardenView.root.x - 2 - from.x) * phase * phase + (index.isMultiple(of: 2) ? 1.2 : -1.2)
                    let drop = CGRect(x: (x - 1.8) * k, y: y * k, width: 3.6 * k, height: 6 * k)
                    canvas.fill(Path(ellipseIn: drop), with: .color(Color(red: 0.43, green: 0.65, blue: 0.79).opacity(0.9 - 0.4 * phase)))
                }
                // Where it lands: a small ring in the soil.
                let ring = CGRect(x: (GardenView.root.x - 12) * k, y: (GardenView.ground - 3) * k, width: 24 * k, height: 5 * k)
                canvas.stroke(
                    Path(ellipseIn: ring),
                    with: .color(Color(red: 0.43, green: 0.65, blue: 0.79).opacity(0.55)),
                    lineWidth: 1.2 * k
                )
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Visitors

/// The friends and community that join Milo's garden, depending on how the person wants to grow.
/// They are illustrations, never real people: each walks in from the edge, greets Milo, and tends a
/// little plant of their own (one brings a watering can).
private struct GardenGathering: View {
    let gathering: GardenState.Gathering
    let k: CGFloat

    struct Visitor: Identifiable {
        let id: String
        let x: CGFloat
        let state: MiloAnimationState
        let plotX: CGFloat?
        let delay: Double
        let size: CGFloat
        let lift: CGFloat
    }

    static func visitors(for gathering: GardenState.Gathering) -> [Visitor] {
        switch gathering {
        case .none, .alone:
            []
        case .friends:
            [
                Visitor(id: "f0", x: 286, state: .watering, plotX: 326, delay: 0.1, size: 46, lift: 0),
                Visitor(id: "f1", x: 32, state: .waving, plotX: nil, delay: 0.5, size: 46, lift: 0),
            ]
        case .circle:
            [
                Visitor(id: "c0", x: 286, state: .watering, plotX: 326, delay: 0.1, size: 46, lift: 0),
                Visitor(id: "c1", x: 32, state: .waving, plotX: nil, delay: 0.4, size: 46, lift: 0),
                // The third stands just behind Milo, toward his right, so the group reads as gathered round him.
                Visitor(id: "c2", x: 172, state: .waving, plotX: nil, delay: 0.7, size: 40, lift: 20),
            ]
        }
    }

    var body: some View {
        ForEach(Self.visitors(for: gathering)) { visitor in
            GardenVisitorView(visitor: visitor, index: Int(visitor.id.dropFirst()) ?? 0, k: k)
        }
    }
}

private struct GardenVisitorView: View {
    let visitor: GardenGathering.Visitor
    let index: Int
    let k: CGFloat
    @Environment(\.reducedMotionEnabled) private var reduceMotion
    @State private var here = false
    @State private var settled = false

    private var startX: CGFloat {
        visitor.x < 180 ? -40 : 400
    }

    var body: some View {
        let ground = GardenView.ground - visitor.lift
        ZStack(alignment: .topLeading) {
            if let plotX = visitor.plotX {
                GardenPlot(grown: settled, k: k)
                    .position(x: plotX * k, y: (ground - 3) * k)
            }
            MiloAvatarView(
                state: settled ? visitor.state : .walking,
                size: visitor.size * k,
                style: GardenView.companionStyles[(index + 1) % GardenView.companionStyles.count],
                animated: true,
                seed: index + 5,
                grounded: true
            )
            .position(x: (here ? visitor.x : startX) * k, y: (ground - visitor.size * 0.44) * k)
        }
        .task {
            if reduceMotion {
                here = true
                settled = true
                return
            }
            try? await Task.sleep(for: .seconds(visitor.delay))
            withAnimation(.easeOut(duration: 1.4)) { here = true }
            try? await Task.sleep(for: .seconds(1.4))
            withAnimation(.spring(response: 0.6, dampingFraction: 0.7)) { settled = true }
        }
        .accessibilityHidden(true)
    }
}

/// A friend's own little plant: a mound of soil with a sprout that grows once they have arrived.
private struct GardenPlot: View {
    let grown: Bool
    let k: CGFloat

    var body: some View {
        ZStack {
            Ellipse().fill(GardenPalette.soil.color).frame(width: 30 * k, height: 8 * k)
            Ellipse().fill(GardenPalette.soilLight.color.opacity(0.6)).frame(width: 18 * k, height: 3 * k).offset(y: -1 * k)
            ZStack {
                Capsule().fill(GardenPalette.stem.color).frame(width: 2.4 * k, height: 12 * k).offset(y: -6 * k)
                Ellipse().fill(GardenPalette.leaves[0].color).frame(width: 9 * k, height: 5 * k)
                    .rotationEffect(.degrees(-30)).offset(x: -5 * k, y: -12 * k)
                Ellipse().fill(GardenPalette.leaves[2].color).frame(width: 9 * k, height: 5 * k)
                    .rotationEffect(.degrees(30)).offset(x: 5 * k, y: -14 * k)
            }
            .scaleEffect(grown ? 1 : 0.05, anchor: .bottom)
        }
    }
}

/// Where Milo stands in a `GardenView` when at rest: the frame a Milo of the garden's size fills there.
public struct GardenMiloAnchorKey: PreferenceKey {
    public static var defaultValue: Anchor<CGRect>? {
        nil
    }

    public static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = value ?? nextValue()
    }
}
