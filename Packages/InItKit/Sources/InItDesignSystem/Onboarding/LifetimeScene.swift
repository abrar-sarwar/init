import SwiftUI

/// The world of the onboarding time-lapse, drawn as one `Canvas` from a single number: `age`.
///
/// It is the same tree the person grew in onboarding. The stem is the garden's stem, and the leaves
/// their interests grew sit on the same slots (`LeafGeometry`); everything after that is added to
/// it: pairs of branches along the stem at fixed heights, sub-branches along each of those, leaf
/// clusters, pods on stalks, treehouses on branches. Every branch and leaf comes from a stable
/// index (never a number drawn at render time), so frame to frame nothing flips, jumps or re-rolls,
/// and a branch only ever extends from where it is attached.
///
/// Around the tree grow gardens, huts, younger pea trees in three generations and a crowd of small
/// Milos, drawn as flat sprites inside this one canvas, with detail only when they are big enough on
/// screen to show it, instead of hundreds of live views.
///
/// This is an imagined future, not a prediction or anyone's real progress.
public struct LifetimeScene: View {
    private let leaves: [GardenState.Leaf]
    /// One pea per chosen commitment, hanging beside its interest's leaf, as in the garden.
    private let peas: [GardenState.Pea]
    private let age: Double
    /// Seconds of motion for swaying and bobbing. Zero holds everything still (Reduce Motion).
    private let time: Double
    private let style: MiloStyle?
    private let milo: MiloAnimationState

    public init(
        leaves: [GardenState.Leaf],
        peas: [GardenState.Pea] = [],
        age: Double,
        time: Double = 0,
        style: MiloStyle? = nil,
        milo: MiloAnimationState = .happy,
        onlyRecorded: Bool = false,
        prepares: Bool = true
    ) {
        self.onlyRecorded = onlyRecorded
        self.prepares = prepares
        self.leaves = leaves
        self.peas = peas
        self.age = min(6, max(0, age))
        self.time = time
        self.style = style
        self.milo = milo
    }

    /// Live playback: never build a layer on the main thread. Until a layer's first recording is ready
    /// (the first few frames, while the scene is still fading in from nothing) it is left empty.
    /// Still pictures (previews, renders) draw directly.
    let onlyRecorded: Bool
    /// Whether this scene asks for its upcoming steps to be recorded. A copy held at the end of the
    /// year (to have its views made ahead of time) does not, so it never crowds out the beginning.
    let prepares: Bool

    /// Where the ground is on screen on the year's first day, as a share of the screen's height: the
    /// garden before it settles its soil there, so one dissolves into the other without a jump.
    public static let openingGroundShare: CGFloat = 0.66

    /// Records the layers a little ahead of the story, off the main thread (see `ScenePrerender`).
    @State private var prerender = ScenePrerender.shared

    /// Lets go of the recordings made for the finale.
    public static func releaseRecordings() {
        ScenePrerender.shared.clear()
    }

    public var body: some View {
        GeometryReader { proxy in
            let camera = LifetimeCamera(age: age, size: proxy.size)
            // What stands behind and in front of the tree changes slowly, so those two layers are
            // drawn about eleven times a second, a hair ahead of the clock, and carried to the exact
            // camera of this frame by a transform the GPU applies for free. The tree is drawn every
            // frame, so its growth never steps; the zoom never steps either, because of the transform.
            // Different, unrelated steps per layer, so their heavy frames rarely land together.
            let step = LifetimeLayerCanvas.backStep
            let frontStep = LifetimeLayerCanvas.backStep * 1.3
            let wantedBack = min(6, (age / step).rounded(.up) * step)
            // The front layer redraws half a step out of phase with the back one, so the two never
            // land on the same frame.
            let wantedFront = min(6, ((age - frontStep / 3) / frontStep).rounded(.up) * frontStep + frontStep / 3)
            // While the tree grows fast its picture is refreshed in small steps; once it is mostly grown
            // (only the seasons' colours still change, slowly) bigger steps look the same and cost far less.
            let treeStep = Self.treeStep(at: age)
            let wantedTree = min(6, (age / treeStep).rounded(.up) * treeStep)
            let _ = !prepares ? () : prepareAhead(
                size: proxy.size,
                back: (wantedBack, step),
                front: (wantedFront, frontStep),
                tree: wantedTree
            )
            // Each layer is two pictures recorded ahead of time: the step the story is heading for and
            // the one after it, the second fading in over the first as the story moves between them.
            // So growth and the seasons' colours change smoothly on every frame, never in jumps.
            ZStack(alignment: .topLeading) {
                blended(.back, toward: wantedBack, then: min(6, wantedBack + step), step: step, size: proxy.size)
                // The sun, placed exactly on every frame: never stepping or doubling with the sky.
                FinaleSun(age: age, size: proxy.size)
                // The tree sways as a whole from its roots, on the GPU, so it costs nothing per frame.
                blended(
                    .tree,
                    toward: wantedTree,
                    then: min(6, wantedTree + Self.treeStep(at: wantedTree)),
                    step: treeStep,
                    size: proxy.size
                )
                .rotationEffect(
                    .degrees(reducedClock ? 0 : 0.9 * sin(time * 1.1) * min(1, age / 1.5)),
                    anchor: UnitPoint(x: 0.5, y: camera.groundY / max(1, proxy.size.height))
                )
                blended(.front, toward: wantedFront, then: min(6, wantedFront + frontStep), step: frontStep, size: proxy.size)
                // Snow, petals, leaves and fireflies, live so they drift smoothly.
                FinaleParticles(age: age, time: time)
                // Three friends walk to the tree, climb into it and become its first pod: a Circle.
                PodGathering(age: age, camera: camera, reducedClock: reducedClock)
                // The person's own Milo, drawn by the real renderer so he is unmistakably him: beside
                // the base of the tree, bigger than the rest.
                let size = camera.userMiloSize
                MiloAvatarView(state: milo, size: size * camera.scale, style: style, grounded: true)
                    .position(camera.screen(x: LifetimeLayout.userMiloX(age: age), y: -size * 0.44))
                    .allowsHitTesting(false)
            }
        }
        .accessibilityHidden(true)
    }

    private var reducedClock: Bool {
        time == 0
    }

    /// One layer as a blend of two recordings: `toward`, the step the story is heading for, under
    /// `then`, the step after, which fades in as the story closes on `toward`. When the story reaches
    /// it the pair moves on by one, and the picture on screen is the same just before and just after.
    /// The two pictures live in two slots that alternate, so each recording is painted only once.
    /// Both are always ahead of the story, so the camera only ever shrinks them to fit: no edge shows.
    @ViewBuilder
    private func blended(_ layer: LifetimeLayer, toward: Double, then: Double, step: Double, size: CGSize) -> some View {
        let fade = then > toward ? max(0, min(1, 1 - (toward - age) / step)) : 0
        // The step itself; failing that (the background fell behind) a step either side of it, the
        // see-through tree also from behind. Never a picture from further away in the year.
        let low = prerender.nearest(layer, to: toward, within: step * 0.51, notBefore: age)
            ?? prerender.nearest(layer, to: toward, within: step * 1.6, notBefore: layer == .tree ? -.infinity : age - step)
        let found = prerender.nearest(layer, to: then, within: step * 0.51, notBefore: age)
        let high = found.flatMap { f in (low.map { f.age > $0.age } ?? true) ? f : nil }
        // With nothing close enough ready, the layer is drawn here after all (correct, if slower),
        // except in the first moments, while the scene is still fading in from nothing.
        // A copy that records nothing (the warm-up held at the end) never draws on the spot either.
        let lowOnlyRecorded = onlyRecorded && (age < 0.05 || !prepares)
        let lowAge = low?.age ?? toward
        let highAge = high?.age ?? then
        let lowSlot = Int((lowAge / step).rounded()) & 1
        ZStack(alignment: .topLeading) {
            ForEach(0 ..< 2, id: \.self) { slot in
                let isLow = slot == lowSlot
                LifetimeLayerCanvas(
                    layer: layer, leaves: leaves, peas: peas, age: isLow ? lowAge : highAge, time: 0,
                    recording: isLow ? low?.recording : high?.recording,
                    onlyRecorded: isLow ? lowOnlyRecorded : (onlyRecorded || high == nil)
                )
                .equatable()
                .carried(from: isLow ? lowAge : highAge, to: age, size: size)
                .opacity(isLow ? 1 : fade)
                .zIndex(isLow ? 0 : 1)
            }
        }
    }

    /// The tree's refresh step at a point in the story: small while it grows fast, larger once grown.
    static func treeStep(at age: Double) -> Double {
        age < LifetimeLayerCanvas.grownAge ? 0.04 : LifetimeLayerCanvas.grownStep
    }

    /// Asks for the next stretch of each layer to be recorded in the background, well before it is on
    /// screen, so by the time the story gets there the picture is ready and only has to be painted.
    private func prepareAhead(size: CGSize, back: (Double, Double), front: (Double, Double), tree: Double) {
        guard size.width > 0, size.height > 0 else { return }
        prerender.use(.init(leaves: leaves, peas: peas, size: size))
        let horizon = 1.2
        func run(_ start: Double, _ step: Double) -> [Double] {
            stride(from: start, through: min(6, start + horizon), by: step).map { min(6, $0) }
        }
        var treeAges: [Double] = []
        var next = tree
        while next <= min(6, tree + horizon) + 0.0001 {
            treeAges.append(min(6, next))
            let step = Self.treeStep(at: next)
            next = min(6.0001, ((next + step) / step).rounded(.up) * step)
            if next > 6 {
                break
            }
        }
        if treeAges.last.map({ $0 < 6 }) ?? true, tree + horizon >= 6 {
            treeAges.append(6)
        }
        let keep = age - 0.05
        prerender.prepare(.tree, ages: treeAges, time: 0, forgetBefore: min(tree, keep))
        prerender.prepare(.back, ages: run(back.0, back.1), time: 0, forgetBefore: min(back.0, keep))
        prerender.prepare(.front, ages: run(front.0, front.1), time: 0, forgetBefore: min(front.0, keep))
    }
}

/// One layer of the scene as its own canvas. `Equatable`, so SwiftUI leaves it alone (and does not
/// redraw it) while its inputs are unchanged.
struct LifetimeLayerCanvas: View, Equatable {
    static let step = 0.05

    /// How far the story moves between redraws of the layers behind and in front of the tree.
    static var backStep: Double {
        #if DEBUG
            if let arg = ProcessInfo.processInfo.arguments.first(where: { $0.hasPrefix("--ui-test-back-step=") }),
               let value = Double(arg.dropFirst("--ui-test-back-step=".count)) {
                return value
            }
        #endif
        return 0.14
    }

    static var grownAge: Double {
        debugValue("--ui-test-grown-age=") ?? 3.0
    }

    static var grownStep: Double {
        debugValue("--ui-test-grown-step=") ?? 0.1
    }

    private static func debugValue(_ prefix: String) -> Double? {
        #if DEBUG
            if let arg = ProcessInfo.processInfo.arguments.first(where: { $0.hasPrefix(prefix) }) {
                return Double(arg.dropFirst(prefix.count))
            }
        #endif
        return nil
    }

    let layer: LifetimeLayer
    let leaves: [GardenState.Leaf]
    let peas: [GardenState.Pea]
    let age: Double
    let time: Double
    /// The layer recorded ahead of time, when it is ready: then painting it is all that is left to do.
    var recording: SceneRecording?
    /// Draw nothing rather than build the layer here when it has not been recorded yet.
    var onlyRecorded = false

    nonisolated static func == (a: Self, b: Self) -> Bool {
        a.onlyRecorded == b.onlyRecorded && a.layer == b.layer && a.age == b.age && a.time == b.time && a.leaves == b.leaves && a.peas == b
            .peas
            && (a.recording == nil) == (b.recording == nil)
    }

    var body: some View {
        Canvas { context, size in
            if let recording {
                recording.replay(into: &context)
            } else if !onlyRecorded {
                LifetimeRenderer(leaves: leaves, peas: peas, age: age, time: time, size: size, layer: layer).draw(into: &context)
            }
        }
    }
}

private extension View {
    /// Carries a layer drawn for camera `from` to the camera of `to`. `from` is never behind `to`, so
    /// the picture only ever grows to meet the screen and no edge is ever exposed.
    func carried(from: Double, to: Double, size: CGSize) -> some View {
        let a = LifetimeCamera(age: from, size: size)
        let b = LifetimeCamera(age: to, size: size)
        let k = a.scale > 0 ? b.scale / a.scale : 1
        return scaleEffect(k, anchor: UnitPoint(x: 0.5, y: size.height > 0 ? a.groundY / size.height : 0.5))
            .offset(x: (a.centerX - b.centerX) * b.scale, y: b.groundY - a.groundY)
    }
}

// MARK: - Layout and camera

/// Where the camera is: how many screen points one world unit is, and where the ground sits.
struct LifetimeCamera {
    let age: Double
    let size: CGSize

    /// Tree size multiplier, interpolated geometrically between milestones.
    var treeScale: Double {
        LifetimeLayout.treeScale(age: age)
    }

    /// Points per world unit: zooms out as the tree and the village grow. Set by the tree's height
    /// on screen, but never so close that the person's own Milo is cropped: a tall, narrow phone
    /// shows less width than a wide one, so width can be the tighter limit.
    var scale: CGFloat {
        let visibleHeight = LifetimeLayout.treeHeight(age: age) / LifetimeLayout.treeShare(age: age)
        let byHeight = size.height / CGFloat(visibleHeight)
        let reach = (76 + 39) * LifetimeLayout.spriteScale(age: age) + 16
        let byWidth = size.width / CGFloat(2 * reach)
        let wide = min(byHeight, byWidth)
        // Close up, but never so close that Milo (centred between him and the sprout) is cut off.
        let m = LifetimeLayout.spriteScale(age: age)
        let milosFarSide = (76 + 39) * m + Double(centerX) + 10 / max(0.0001, Double(wide))
        let fits = Double(size.width / 2) / max(1, milosFarSide * Double(wide))
        return wide * CGFloat(min(Self.closeUp(age: age), max(1, fits)))
    }

    /// The world x at the middle of the screen: while the camera is close it centres between Milo and
    /// the sprout, then on the tree.
    var centerX: CGFloat {
        CGFloat(-34 * LifetimeLayout.spriteScale(age: age) * Self.closeness(age: age))
    }

    /// 1 while the camera is close on Milo and the sprout, easing to 0 for the wide view.
    static func closeness(age: Double) -> Double {
        1 - TimelapseTimeline.smooth(age / 1.5)
    }

    /// How much closer than the wide view the camera wants to be: it opens close on Milo and the sprout
    /// (where it moved in from the garden) and eases out to the wide view over the first stretch of
    /// the year.
    static func closeUp(age: Double) -> Double {
        1 + 0.75 * closeness(age: age)
    }

    /// Where the ground is on screen: near the bottom, from the first day. The year opens close on
    /// the sprout and Milo, where the camera moved in from the garden, and pulls back as the tree grows.
    var groundY: CGFloat {
        size.height * (0.82 - (0.82 - LifetimeScene.openingGroundShare) * Self.closeness(age: age))
    }

    var userMiloSize: CGFloat {
        CGFloat(78 * LifetimeLayout.spriteScale(age: age))
    }

    func screen(x: Double, y: Double) -> CGPoint {
        CGPoint(x: size.width / 2 + (CGFloat(x) - centerX) * scale, y: groundY + CGFloat(y) * scale)
    }
}

enum LifetimeLayout {
    static let treeScales: [Double] = [1, 1.3, 1.7, 2.3, 3.0, 3.9, 5.0]
    /// How much of the screen's height the tree takes: it starts small beside its friends and
    /// ends vast but with sky and a whole village around it.
    static let treeShares: [Double] = [0.42, 0.43, 0.44, 0.45, 0.46, 0.46, 0.44]
    /// How many Milos have arrived at each milestone. Bounded: a year is a few dozen friends, and the
    /// drawing cost grows with this number every frame.
    static let milosByAge: [Double] = [3, 4, 6, 8, 10, 12, 14]
    static var stemHeight: Double {
        Double(GardenView.root.y - GardenPlant.p3.y)
    }

    static func interpolate(_ table: [Double], age: Double, geometric: Bool = true) -> Double {
        let clamped = min(Double(table.count - 1), max(0, age))
        let lower = min(table.count - 2, Int(clamped.rounded(.down)))
        let f = clamped - Double(lower)
        if geometric {
            return exp(log(table[lower]) + (log(table[lower + 1]) - log(table[lower])) * f)
        }
        return table[lower] + (table[lower + 1] - table[lower]) * f
    }

    static func treeScale(age: Double) -> Double {
        interpolate(treeScales, age: age)
    }

    static func treeShare(age: Double) -> Double {
        interpolate(treeShares, age: age, geometric: false)
    }

    static func treeHeight(age: Double) -> Double {
        stemHeight * treeScale(age: age)
    }

    /// Characters grow a little as the world does, but far slower than the tree, so a crowd of them
    /// reads as many small people rather than a few giants.
    static func spriteScale(age: Double) -> Double {
        pow(treeScale(age: age), 0.55)
    }

    static func userMiloX(age: Double) -> Double {
        -76 * spriteScale(age: age)
    }

    /// Deterministic 0..<1 from two integers.
    static func rnd(_ i: Int, _ salt: Int) -> Double {
        var x = UInt64(truncatingIfNeeded: i &* 7919 &+ salt &* 104_729 &+ 12_345)
        x ^= x >> 33
        x = x &* 0xFF51AFD7ED558CCD
        x ^= x >> 33
        x = x &* 0xC4CEB9FE1A85EC53
        x ^= x >> 33
        return Double(x % 10_000) / 10_000
    }

    static func clamp(_ x: Double) -> Double {
        min(1, max(0, x))
    }

    /// 0 until `start`, then eases up to 1 over `span` of age.
    static func grow(_ age: Double, from start: Double, over span: Double = 1) -> Double {
        let t = clamp((age - start) / span)
        return t * t * (3 - 2 * t)
    }

    // MARK: Branches (tree space: the garden's own coordinates, relative to the root)

    typealias Curve = (base: CGPoint, control: CGPoint, end: CGPoint)

    struct Branch: Equatable {
        let index: Int
        let t: Double
        let side: Double
        let angle: Double
        let length: Double
        /// Age at which it starts to extend.
        let starts: Double
    }

    /// Sixteen main branches, in eight pairs: each pair leaves the stem at the same height, one to
    /// each side, lower pairs longer. Index is identity: branch 5 is always the same branch.
    static let branches: [Branch] = (0 ..< 16).map { j in
        let pair = j / 2
        let t = min(0.95, 0.2 + 0.095 * Double(pair))
        return Branch(
            index: j,
            t: t,
            side: j.isMultiple(of: 2) ? 1 : -1,
            angle: 46 + rnd(j, 1) * 20,
            length: (48 + 26 * rnd(j, 2)) * (1.3 - 0.75 * t),
            starts: 0.5 + 0.5 * Double(pair) + 0.12 * rnd(j, 7)
        )
    }

    /// Three sub-branches on every main branch.
    struct SubBranch: Equatable {
        let parent: Int
        let m: Int
        let u: Double
        let side: Double
        let angle: Double
        let lengthFactor: Double
        let starts: Double
    }

    /// Built in typed steps: as one expression, Xcode 26's type checker gives up on it.
    static let subBranches: [SubBranch] = branches.flatMap { (b: Branch) -> [SubBranch] in
        (0 ..< 3).map { (m: Int) -> SubBranch in
            let seed: Int = b.index * 3 + m
            let step = Double(m)
            let side: Double = (b.index + m).isMultiple(of: 2) ? 1 : -1
            let angle: Double = 34 + 22 * rnd(seed, 8)
            let lengthFactor: Double = 0.46 - 0.07 * step + 0.08 * rnd(seed, 9)
            let starts: Double = b.starts + 0.7 + 0.22 * step
            return SubBranch(
                parent: b.index,
                m: m,
                u: 0.38 + 0.2 * step,
                side: side,
                angle: angle,
                lengthFactor: lengthFactor,
                starts: starts
            )
        }
    }

    static func stemPoint(_ t: Double) -> CGPoint {
        let p = GardenPlant.point(t)
        return CGPoint(x: p.x - GardenView.root.x, y: p.y - GardenView.root.y)
    }

    /// Branch curve at growth `f` (0...1), in tree space. It always starts on the stem.
    static func branchCurve(_ b: Branch, growth f: Double) -> Curve {
        let base = stemPoint(b.t)
        let a = (GardenPlant.heading(b.t) + b.side * b.angle) * .pi / 180
        let d = CGPoint(x: sin(a), y: -cos(a))
        let l = b.length * f
        return (
            base,
            CGPoint(x: base.x + d.x * l * 0.5, y: base.y + d.y * l * 0.5 - 10 * f),
            CGPoint(x: base.x + d.x * l, y: base.y + d.y * l - 7 * f)
        )
    }

    /// A sub-branch grows from wherever its parent currently is at `u`, so it is always attached.
    static func subCurve(_ s: SubBranch, parent: Curve, growth f: Double) -> Curve {
        let base = quad(parent, s.u)
        let t = tangent(parent, s.u)
        let turn = s.side * s.angle * .pi / 180
        let d = CGPoint(x: t.x * cos(turn) - t.y * sin(turn), y: t.x * sin(turn) + t.y * cos(turn))
        let parentLength = branches[s.parent].length
        let l = parentLength * s.lengthFactor * f
        return (
            base,
            CGPoint(x: base.x + d.x * l * 0.5, y: base.y + d.y * l * 0.5 - 4 * f),
            CGPoint(x: base.x + d.x * l, y: base.y + d.y * l - 3 * f)
        )
    }

    static func quad(_ p: Curve, _ u: Double) -> CGPoint {
        let v = 1 - u
        return CGPoint(
            x: v * v * p.base.x + 2 * v * u * p.control.x + u * u * p.end.x,
            y: v * v * p.base.y + 2 * v * u * p.control.y + u * u * p.end.y
        )
    }

    static func tangent(_ p: Curve, _ u: Double) -> CGPoint {
        let v = 1 - u
        let dx = 2 * v * (p.control.x - p.base.x) + 2 * u * (p.end.x - p.control.x)
        let dy = 2 * v * (p.control.y - p.base.y) + 2 * u * (p.end.y - p.control.y)
        let n = max(0.001, (dx * dx + dy * dy).squareRoot())
        return CGPoint(x: dx / n, y: dy / n)
    }

    // MARK: Milos

    struct Sprite {
        let index: Int
        let x: Double
        /// Distance below the ground line (world units): bigger is nearer the viewer.
        let ground: Double
        /// 0 = back row, 1 = front row.
        let depth: Double
        let size: Double
        let spawns: Double
        let colorIndex: Int
        let activity: Int
    }

    /// Roughly how much world is on screen across, at `age`, for a typical phone.
    static func visibleHalfWidth(age: Double) -> Double {
        0.56 * treeHeight(age: age) / treeShare(age: age) / 2
    }

    /// The crowd, in drawing order (back to front). Each Milo is placed once, when it arrives, inside
    /// what the camera can see at that moment, and not on top of anyone already there: up to thirty
    /// candidate spots are tried, so the crowd spreads over the ground in depth instead of piling
    /// up. Early arrivals stand near the tree.
    static let sprites: [Sprite] = {
        let count = Int(milosByAge.last ?? 0)
        var placed: [Sprite] = []
        for i in 0 ..< count {
            let spawn = spawnAge(forMilo: i)
            let half = visibleHalfWidth(age: spawn + 0.6)
            let m = spriteScale(age: spawn + 0.3)
            let lo = 46 * m
            let ymax = 0.15 * treeHeight(age: spawn + 0.6) / treeShare(age: spawn + 0.6)
            var best: Sprite?
            var bestGap = -Double.infinity
            for attempt in 0 ..< 60 {
                let side: Double = rnd(i, 100 + attempt * 4) < 0.5 ? 1 : -1
                let fx = pow(rnd(i, 101 + attempt * 4), 0.85)
                let depth = rnd(i, 102 + attempt * 4)
                let x = side * (lo + (half * 0.98 - lo) * fx)
                let size = 30 * m * (0.7 + 0.3 * depth)
                let candidate = Sprite(
                    index: i,
                    x: x,
                    ground: 6 + depth * ymax,
                    depth: depth,
                    size: size,
                    spawns: spawn,
                    colorIndex: i % 7,
                    activity: Int(rnd(i, 6) * 9)
                )
                // Keep clear of the person's own Milo at the base of the tree.
                var gap = abs(x - userMiloX(age: spawn)) - 60 * m
                for other in placed {
                    let dx = candidate.x - other.x
                    let dy = (candidate.ground - other.ground) * 1.4
                    let distance = (dx * dx + dy * dy).squareRoot() - 0.78 * (candidate.size + other.size) / 2
                    gap = min(gap, distance)
                }
                if gap > bestGap {
                    bestGap = gap
                    best = candidate
                }
                if gap >= 0 {
                    break
                }
            }
            if let best {
                placed.append(best)
            }
        }
        return placed.sorted { $0.ground < $1.ground }
    }()

    static func spawnAge(forMilo i: Int) -> Double {
        // The age at which `milosByAge` first exceeds i.
        for step in 0 ..< milosByAge.count - 1 where Double(i) < milosByAge[step + 1] {
            let lower = milosByAge[step], upper = milosByAge[step + 1]
            return Double(step) + clamp((Double(i) - lower + 1) / max(1, upper - lower)) * 0.9
        }
        return Double(milosByAge.count - 1)
    }

    /// How many of the crowd have arrived by `age`.
    static func miloCount(age: Double) -> Int {
        sprites.filter { $0.spawns <= age }.count
    }
}

// MARK: - Renderer

/// The scene is drawn as three stacked layers, so each is rasterised on its own: what stands behind
/// the tree, the tree, and what stands in front of it.
enum LifetimeLayer: CaseIterable {
    case back
    case tree
    case front
}

struct LifetimeRenderer {
    let leaves: [GardenState.Leaf]
    let peas: [GardenState.Pea]
    let age: Double
    let time: Double
    let size: CGSize
    var layer: LifetimeLayer?

    typealias L = LifetimeLayout

    private var camera: LifetimeCamera {
        LifetimeCamera(age: age, size: size)
    }

    /// The season the scene is in: the night garden, then a year from today's season round to it again.
    private var look: YearLook {
        YearLook.at(progress: age / 6)
    }

    private func color(_ hex: Int, _ opacity: Double = 1) -> Color {
        ColorValue(hex: UInt32(hex)).color.opacity(opacity)
    }

    private func mix(_ a: Int, _ b: Int, _ t: Double) -> Color {
        func part(_ v: Int, _ shift: Int) -> Double {
            Double((v >> shift) & 0xFF) / 255
        }
        return Color(
            red: part(a, 16) + (part(b, 16) - part(a, 16)) * t,
            green: part(a, 8) + (part(b, 8) - part(a, 8)) * t,
            blue: part(a, 0) + (part(b, 0) - part(a, 0)) * t
        )
    }

    func draw(into context: inout some ScenePainter) {
        let cam = camera
        let dawn = L.clamp(age / 6)
        func timed(_ name: String, _ body: () -> Void) {
            #if DEBUG
                LifetimeProfile.enabled ? LifetimeProfile.measure(name, body) : body()
            #else
                body()
            #endif
        }
        func wants(_ l: LifetimeLayer) -> Bool {
            layer == nil || layer == l
        }
        if wants(.back) {
            timed("sky") { drawSky(into: &context, dawn: dawn) }
            timed("clouds") { drawClouds(into: &context) }
            timed("hills") { drawHills(into: &context, cam: cam) }
        }

        var world = context
        world.translateBy(x: size.width / 2 - cam.centerX * cam.scale, y: cam.groundY)
        world.scaleBy(x: cam.scale, y: cam.scale)

        if wants(.back) {
            timed("ground") { drawGround(into: &world) }
            timed("gen2") { drawGenerations(into: &world, generations: [2]) }
            timed("gen1") { drawGenerations(into: &world, generations: [1]) }
            timed("milosBehind") { drawMilos(into: &world, cam: cam, behindTree: true) }
        }

        var tree = world
        let s = CGFloat(L.treeScale(age: age))
        tree.scaleBy(x: s, y: s)
        if wants(.tree) {
            timed("TREE") { TreeArtist(age: age, time: time, leaves: leaves, peas: peas, look: look).drawHero(into: &tree) }
            // The peas sitting in its branches are part of the tree's layer, so they sway with it.
            timed("perched") { drawPerched(&world, m: L.spriteScale(age: age), px: Double(cam.scale)) }
        }

        if wants(.front) {
            timed("gen0") { drawGenerations(into: &world, generations: [0]) }
            timed("milosFront") { drawMilos(into: &world, cam: cam, behindTree: false) }
            timed("foreground") { drawForeground(into: &context, cam: cam) }
        }
        #if DEBUG
            if LifetimeProfile.enabled {
                LifetimeProfile.frameDone()
            }
        #endif
    }

    // MARK: Sky and land

    private func drawSky(into context: inout some ScenePainter, dawn _: Double) {
        let look = look
        context.fill(
            Path(CGRect(origin: .zero, size: size)),
            with: .linearGradient(
                Gradient(colors: [look.skyTop.color(), look.skyBottom.color()]),
                startPoint: .zero,
                endPoint: CGPoint(x: 0, y: size.height * 0.85)
            )
        )
        // The sun (the moon of the dark garden at first) is not part of this picture: it moves on
        // every frame, so it is drawn live on its own (`FinaleSun`).
    }

    /// A few soft clouds drifting slowly, from Day 30.
    private func drawClouds(into context: inout some ScenePainter) {
        let reveal = L.grow(age, from: 0.4, over: 1.2)
        guard reveal > 0 else { return }
        let look = look
        let cloud = YearLook.RGB(0x9DB8A8).mixed(YearLook.RGB(0xFFFFFF), look.daylight)
        let cloudAlpha = 0.12 + 0.43 * look.daylight
        for i in 0 ..< 4 {
            let speed = 6 + 5 * L.rnd(i, 91)
            let travel = time == 0 ? 0 : time * speed
            let span = size.width + 200
            let x = (L.rnd(i, 92) * span + travel).truncatingRemainder(dividingBy: span) - 100
            let y = size.height * (0.1 + 0.2 * L.rnd(i, 93))
            let w = size.width * (0.22 + 0.16 * L.rnd(i, 94))
            for k in 0 ..< 4 {
                let kw = w * (0.45 + 0.2 * Double(k % 2))
                context.fill(
                    Path(ellipseIn: CGRect(x: x + Double(k) * w * 0.26, y: y - Double(k % 2) * w * 0.06, width: kw, height: kw * 0.45)),
                    with: .color(cloud.color(cloudAlpha * reveal))
                )
            }
        }
    }

    /// Two ranges of soft hills that move less than the foreground as the camera pulls back, with a
    /// row of tiny pea trees along the far one once the world is old enough.
    private func drawHills(into context: inout some ScenePainter, cam: LifetimeCamera) {
        let reveal = L.grow(age, from: 0.0, over: 1.2)
        let look = look
        for (layer, spec) in [(0, (look.hillFar, 0.34, 0.55)), (1, (look.hillNear, 0.22, 0.75))] {
            let parallax = pow(Double(cam.scale), spec.2) * 6
            let base = cam.groundY - 2
            let height = CGFloat(size.height * spec.1 * (0.35 + 0.65 * reveal)) * CGFloat(0.9 + 0.1 * parallax / 6)
            var path = Path()
            path.move(to: CGPoint(x: 0, y: base))
            let steps = 8
            for i in 0 ... steps {
                let x = size.width * Double(i) / Double(steps)
                let wave = sin(Double(i) * 1.3 + Double(layer) * 2) * 0.5 + 0.5
                path.addLine(to: CGPoint(x: x, y: base - height * (0.35 + 0.65 * wave)))
            }
            path.addLine(to: CGPoint(x: size.width, y: base))
            path.closeSubpath()
            context.fill(path, with: .color(spec.0.color(0.95 * (0.4 + 0.6 * reveal))))
            let trees = L.grow(age, from: 2.0, over: 2.4)
            if layer == 0, trees > 0 {
                for i in 0 ..< 18 {
                    let x = size.width * (Double(i) + 0.5 * L.rnd(i, 95)) / 18
                    let wave = sin(x / size.width * Double(steps) * 1.3) * 0.5 + 0.5
                    let y = base - height * (0.35 + 0.65 * wave) + 3
                    let r = 4.5 * trees * (0.7 + 0.6 * L.rnd(i, 96))
                    context.fill(
                        Path(ellipseIn: CGRect(x: x - r, y: y - r * 1.6, width: r * 2, height: r * 1.8)),
                        with: .color(look.hillNear.mixed(YearLook.RGB(0x0F2A1A), 0.25).color(0.9))
                    )
                }
            }
        }
    }

    private func drawGround(into context: inout some ScenePainter) {
        let half = Double(size.width) / Double(camera.scale) / 2 + 40
        let depth = Double(size.height) / Double(camera.scale)
        context.fill(
            Path(CGRect(x: -half, y: 0, width: half * 2, height: depth)),
            with: .linearGradient(
                Gradient(colors: [look.ground.color(), look.groundDeep.color()]),
                startPoint: CGPoint(x: 0, y: 0),
                endPoint: CGPoint(x: 0, y: depth * 0.3)
            )
        )
        let s = L.treeScale(age: age)
        context.fill(
            Path(ellipseIn: CGRect(x: -60 * s, y: -9 * s, width: 120 * s, height: 22 * s)),
            with: .color(GardenPalette.soil.color)
        )
        context.fill(
            Path(ellipseIn: CGRect(x: -38 * s, y: -7 * s, width: 70 * s, height: 7 * s)),
            with: .color(GardenPalette.soilLight.color)
        )
    }

    // MARK: Small plants, gardens, village

    private func drawSmallPlants(into context: inout some ScenePainter) {
        let m = L.spriteScale(age: age)
        for i in 0 ..< 48 {
            let appear = L.grow(age, from: 0.6 + 4.6 * L.rnd(i, 11), over: 0.8)
            guard appear > 0 else { continue }
            let x = (L.rnd(i, 12) - 0.5) * 2 * (140 + 1000 * pow(L.rnd(i, 13), 1.4) * L.clamp(age / 5))
            let y = 10 + L.rnd(i, 14) * 90 * m
            let h = (14 + 12 * L.rnd(i, 15)) * m * appear
            var path = Path()
            path.move(to: CGPoint(x: x, y: y))
            path.addQuadCurve(to: CGPoint(x: x - h * 0.4, y: y - h), control: CGPoint(x: x - h * 0.1, y: y - h * 0.5))
            path.move(to: CGPoint(x: x, y: y))
            path.addQuadCurve(to: CGPoint(x: x + h * 0.45, y: y - h * 0.85), control: CGPoint(x: x + h * 0.2, y: y - h * 0.4))
            context.stroke(path, with: .color(color(0x4F7A33)), style: StrokeStyle(lineWidth: 2.4 * m, lineCap: .round))
            if i % 4 == 0 {
                let r = 3.4 * m * appear
                context.fill(
                    Path(ellipseIn: CGRect(x: x - h * 0.4 - r, y: y - h - r, width: r * 2, height: r * 2)),
                    with: .color(color([0xD9634C, 0xE0A93B, 0xC9B3E6][i % 3]))
                )
            }
        }
    }

    /// Raised garden beds with rows of sprouts: small gardens, from Day 30.
    private func drawGardenBeds(into context: inout some ScenePainter) {
        let m = L.spriteScale(age: age)
        for i in 0 ..< 8 {
            let appear = L.grow(age, from: 3.2 + 0.35 * Double(i), over: 0.8)
            guard appear > 0 else { continue }
            let side: Double = i.isMultiple(of: 2) ? -1 : 1
            let reach = 170 + 120 * Double(i / 2) + 40 * L.rnd(i, 97)
            let x = side * reach * (0.8 + 0.5 * L.clamp(age - 3))
            let y = 52 * m + 46 * m * L.rnd(i, 98)
            let w = 96 * m * appear, h = 18 * m * appear
            context.fill(
                Path(roundedRect: CGRect(x: x - w / 2, y: y, width: w, height: h), cornerRadius: 3 * m),
                with: .color(GardenPalette.soilDark.color)
            )
            context.fill(
                Path(roundedRect: CGRect(x: x - w / 2, y: y, width: w, height: h * 0.35), cornerRadius: 3 * m),
                with: .color(GardenPalette.soil.color)
            )
            for k in 0 ..< 6 {
                let px = x - w / 2 + w * (Double(k) + 0.5) / 6
                let ph = (16 + 8 * L.rnd(i * 6 + k, 99)) * m * appear
                var sprout = Path()
                let lean: Double = k.isMultiple(of: 2) ? 4 : -4
                sprout.move(to: CGPoint(x: px, y: y + h * 0.2))
                sprout.addQuadCurve(to: CGPoint(x: px + lean * m, y: y - ph), control: CGPoint(x: px, y: y - ph * 0.5))
                context.stroke(sprout, with: .color(color(0x4F7A33)), style: StrokeStyle(lineWidth: 2 * m, lineCap: .round))
                let r = 4 * m * appear
                context.fill(
                    Path(ellipseIn: CGRect(x: px - r, y: y - ph - r * 0.6, width: r * 2, height: r * 1.3)),
                    with: .color(GardenPalette.leaves[k % 4].color)
                )
            }
        }
    }

    /// Small huts: where the community lives, from Day 100 on.
    private func drawVillage(into context: inout some ScenePainter) {
        let m = L.spriteScale(age: age)
        for i in 0 ..< 10 {
            let appear = L.grow(age, from: 3.9 + 0.16 * Double(i), over: 0.7)
            guard appear > 0 else { continue }
            let side: Double = i.isMultiple(of: 2) ? -1 : 1
            let reach = 260 + 90 * Double(i / 2) + 60 * L.rnd(i, 21)
            let x = side * reach * (0.9 + 0.5 * L.clamp(age - 3.5))
            let w = 46 * m * appear, h = 30 * m * appear
            let y = -4 + 28 * m * L.rnd(i, 22)
            context.fill(Path(CGRect(x: x - w / 2, y: y - h, width: w, height: h)), with: .color(color(0xE9D3A7)))
            var roof = Path()
            roof.move(to: CGPoint(x: x - w * 0.62, y: y - h))
            roof.addLine(to: CGPoint(x: x, y: y - h - h * 0.7))
            roof.addLine(to: CGPoint(x: x + w * 0.62, y: y - h))
            roof.closeSubpath()
            context.fill(roof, with: .color(color(i % 3 == 0 ? 0xC27C52 : 0xD9634C)))
            context.fill(Path(CGRect(x: x - w * 0.09, y: y - h * 0.5, width: w * 0.18, height: h * 0.5)), with: .color(color(0x8C6A4A)))
            context.fill(Path(CGRect(x: x + w * 0.16, y: y - h * 0.8, width: w * 0.2, height: h * 0.22)), with: .color(color(0xFFE9A8)))
        }
    }

    /// Younger pea trees around the original, in three generations: the same tree's offspring.
    /// Generation 0 stands in front, 1 beside, 2 far behind; each is smaller than the one before.
    private func drawGenerations(into context: inout some ScenePainter, generations: [Int]) {
        let s = L.treeScale(age: age)
        for gen in generations {
            let start = 3.8 + 0.5 * Double(gen)
            for i in 0 ..< 5 {
                let appear = L.grow(age, from: start + 0.18 * Double(i), over: 1.1)
                guard appear > 0 else { continue }
                let side: Double = i.isMultiple(of: 2) ? -1 : 1
                let share: Double = gen == 0 ? 0.3 : (gen == 1 ? 0.2 : 0.12)
                let height = L.stemHeight * s * share * (0.85 + 0.3 * L.rnd(i + gen * 7, 31))
                let spreadBase: Double = gen == 0 ? 0.34 : (gen == 1 ? 0.5 : 0.7)
                let spread = spreadBase + 0.13 * Double(i / 2)
                let x = side * L.visibleHalfWidth(age: 6) * spread * (0.6 + 0.4 * L.clamp(age / 6))
                let y: Double = gen == 0 ? 8 * s : (gen == 1 ? -2 : -3 * s)
                var tree = context
                tree.translateBy(x: x, y: y)
                let scale = height / L.stemHeight * appear
                tree.scaleBy(x: scale * (side < 0 ? 1 : -1), y: scale)
                TreeArtist(age: 5.1, time: time, leaves: [], detail: .mini, seed: gen * 10 + i, look: look).drawHero(into: &tree)
            }
        }
    }

    // MARK: Milos

    private static let miloColors: [Int] = [0x9CCB5E, 0x9CCB5E, 0x9CCB5E, 0xF2A98A, 0xBFA6E0, 0xEFD472, 0x8EC3E0]

    private func drawMilos(into context: inout some ScenePainter, cam: LifetimeCamera, behindTree: Bool) {
        let m = L.spriteScale(age: age)
        let pxPerUnit = Double(cam.scale)
        // Milos in the back half of the ground stand behind the tree, the rest in front of it.
        let midGround = 6 + 0.065 * L.treeHeight(age: age) / L.treeShare(age: age)
        if behindTree {
            for sprite in L.sprites where sprite.spawns <= age && sprite.ground < midGround {
                drawSprite(&context, sprite, px: pxPerUnit)
            }
        } else {
            for sprite in L.sprites where sprite.spawns <= age && sprite.ground >= midGround {
                drawSprite(&context, sprite, px: pxPerUnit)
            }
        }
        // A soft light under the person's own Milo, so he is easy to find in the crowd.
        let glow = L.grow(age, from: 3, over: 1.5)
        if !behindTree, glow > 0 {
            let x = L.userMiloX(age: age)
            let w = 120 * m
            context.fill(
                Path(ellipseIn: CGRect(x: x - w / 2, y: -w * 0.07, width: w, height: w * 0.18)),
                with: .color(color(0xFFF3C4, 0.55 * glow))
            )
        }
    }

    /// Friends sitting on the branches, at the same places the branches are, scaled with the tree.
    private func drawPerched(_ context: inout some ScenePainter, m: Double, px: Double) {
        let s = L.treeScale(age: age)
        for b in L.branches where b.index.isMultiple(of: 3) {
            let appear = L.grow(age, from: 3.2 + 0.18 * Double(b.index), over: 0.7)
            guard appear > 0 else { continue }
            let curve = L.branchCurve(b, growth: L.grow(age, from: b.starts, over: 1.4))
            let at = L.quad(curve, 0.88)
            let sprite = L.Sprite(
                index: 400 + b.index,
                x: at.x * s,
                ground: 0,
                depth: 1,
                size: 54 * m * 0.62,
                spawns: 0,
                colorIndex: b.index % 7,
                activity: 4
            )
            drawSprite(&context, sprite, px: px, atY: at.y * s, appearOverride: appear)
        }
    }

    private func drawSprite(
        _ context: inout some ScenePainter,
        _ sprite: L.Sprite,
        px: Double,
        atY: Double? = nil,
        appearOverride: Double? = nil
    ) {
        let appear = appearOverride ?? (sprite.spawns <= 0 ? 1 : L.grow(age, from: sprite.spawns - 0.2, over: 0.5))
        guard appear > 0 else { return }
        let size = sprite.size * appear
        let screenSize = size * px
        guard screenSize > 1.5 else { return }
        let phase = time * 3 + Double(sprite.index)
        var bob = 0.0
        if time != 0 {
            switch sprite.activity {
            case 1: bob = -abs(sin(phase)) * size * 0.18
            case 2: bob = -abs(sin(phase * 0.9)) * size * 0.06
            case 7: bob = -abs(sin(phase * 1.4)) * size * 0.14
            default: bob = sin(phase * 0.6) * size * 0.015
            }
        }
        let seated = sprite.activity == 4
        let h = size * (seated ? 0.86 : 0.96), w = size * 0.9
        let cx = sprite.x, bottom = (atY ?? sprite.ground) + bob
        let body = Path(ellipseIn: CGRect(x: cx - w / 2, y: bottom - h, width: w, height: h))
        let fill = color(Self.miloColors[sprite.colorIndex])
        // Shadow, then body.
        context.fill(
            Path(ellipseIn: CGRect(x: cx - w * 0.42, y: bottom - size * 0.04, width: w * 0.84, height: size * 0.1)),
            with: .color(color(0x2E3A26, 0.14))
        )
        context.fill(body, with: .color(fill))
        let eye = max(size * 0.05, 0.4)
        let eyeY = bottom - h * 0.56
        if seated {
            for side in [-1.0, 1.0] {
                var lid = Path()
                lid.move(to: CGPoint(x: cx + side * w * 0.2 - eye * 1.4, y: eyeY))
                lid.addQuadCurve(
                    to: CGPoint(x: cx + side * w * 0.2 + eye * 1.4, y: eyeY),
                    control: CGPoint(x: cx + side * w * 0.2, y: eyeY + eye * 1.6)
                )
                context.stroke(lid, with: .color(GardenPalette.ink.color), lineWidth: max(0.5, eye * 0.7))
            }
        } else {
            for side in [-1.0, 1.0] {
                context.fill(
                    Path(ellipseIn: CGRect(x: cx + side * w * 0.2 - eye, y: eyeY - eye, width: eye * 2, height: eye * 2.2)),
                    with: .color(GardenPalette.ink.color)
                )
            }
        }
        guard screenSize > 9 else { return }
        context.stroke(body, with: .color(GardenPalette.ink.color.opacity(0.45)), lineWidth: max(0.5, size * 0.025))
        var smile = Path()
        smile.move(to: CGPoint(x: cx - w * 0.1, y: bottom - h * 0.36))
        smile.addQuadCurve(to: CGPoint(x: cx + w * 0.1, y: bottom - h * 0.36), control: CGPoint(x: cx, y: bottom - h * 0.28))
        context.stroke(smile, with: .color(GardenPalette.ink.color), style: StrokeStyle(lineWidth: max(0.5, size * 0.03), lineCap: .round))
        var sprout = Path()
        sprout.move(to: CGPoint(x: cx, y: bottom - h))
        sprout.addQuadCurve(
            to: CGPoint(x: cx + w * 0.12, y: bottom - h - size * 0.2),
            control: CGPoint(x: cx - w * 0.04, y: bottom - h - size * 0.12)
        )
        context.stroke(
            sprout,
            with: .color(GardenPalette.stem.color),
            style: StrokeStyle(lineWidth: max(0.6, size * 0.04), lineCap: .round)
        )
        // Milo's own sprout leaf keeps its green whatever the season.
        TreeArtist(age: 0, time: 0, leaves: []).fillLeafNow(
            &context,
            base: CGPoint(x: cx + w * 0.12, y: bottom - h - size * 0.2),
            dir: CGPoint(x: 0.8, y: -0.6),
            length: size * 0.2,
            width: size * 0.08,
            tone: 1
        )
        guard screenSize > 15 else { return }
        drawActivity(&context, sprite, size: size, w: w, h: h, cx: cx, bottom: bottom, fill: fill, phase: phase)
    }

    /// What a Milo is doing: lifting, reading, waving, watering a plant, cheering, chatting.
    private func drawActivity(
        _ context: inout some ScenePainter,
        _ sprite: L.Sprite,
        size: Double,
        w: Double,
        h: Double,
        cx: Double,
        bottom: Double,
        fill: Color,
        phase: Double
    ) {
        let ink = GardenPalette.ink.color
        func arm(_ side: Double, tipX: Double, tipY: Double) {
            var path = Path()
            path.move(to: CGPoint(x: cx + side * w * 0.46, y: bottom - h * 0.45))
            path.addQuadCurve(
                to: CGPoint(x: cx + side * w * tipX, y: bottom - h * tipY),
                control: CGPoint(x: cx + side * w * (tipX + 0.1), y: bottom - h * 0.5)
            )
            context.stroke(path, with: .color(fill), style: StrokeStyle(lineWidth: size * 0.09, lineCap: .round))
        }
        switch sprite.activity {
        case 2:
            let lift = time == 0 ? 0 : sin(phase * 0.9) * size * 0.08
            var bar = Path()
            bar.move(to: CGPoint(x: cx - w * 0.38, y: bottom - h * 1.04 + lift))
            bar.addLine(to: CGPoint(x: cx + w * 0.38, y: bottom - h * 1.04 + lift))
            context.stroke(bar, with: .color(ink), style: StrokeStyle(lineWidth: size * 0.05, lineCap: .round))
            for side in [-1.0, 1.0] {
                context.fill(
                    Path(ellipseIn: CGRect(
                        x: cx + side * w * 0.38 - size * 0.06,
                        y: bottom - h * 1.04 + lift - size * 0.06,
                        width: size * 0.12,
                        height: size * 0.12
                    )),
                    with: .color(ink)
                )
            }
        case 3:
            context.fill(
                Path(roundedRect: CGRect(x: cx - w * 0.22, y: bottom - h * 0.3, width: w * 0.44, height: h * 0.24), cornerRadius: 1),
                with: .color(color(0xD9634C))
            )
            context.fill(Path(CGRect(x: cx - 0.5, y: bottom - h * 0.3, width: 1, height: h * 0.24)), with: .color(color(0xFBF6E9)))
        case 5:
            let a = time == 0 ? 0.3 : sin(phase * 1.6) * 0.4
            arm(1, tipX: 0.7 + a * 0.15, tipY: 0.85)
        case 6:
            // Watering: a can tipped over a plant, a few drops falling.
            let canX = cx + w * 0.62, canY = bottom - h * 0.5
            context.fill(
                Path(
                    roundedRect: CGRect(x: canX - size * 0.1, y: canY - size * 0.08, width: size * 0.22, height: size * 0.16),
                    cornerRadius: 1.5
                ),
                with: .color(color(0x6FA6C9))
            )
            var spout = Path()
            spout.move(to: CGPoint(x: canX + size * 0.12, y: canY))
            spout.addLine(to: CGPoint(x: canX + size * 0.26, y: canY + size * 0.06))
            context.stroke(spout, with: .color(color(0x6FA6C9)), style: StrokeStyle(lineWidth: size * 0.04, lineCap: .round))
            arm(1, tipX: 0.68, tipY: 0.5)
            for d in 0 ..< 3 {
                let fall = time == 0 ? 0.5 : (phase * 0.4 + Double(d) * 0.33).truncatingRemainder(dividingBy: 1)
                context.fill(
                    Path(ellipseIn: CGRect(
                        x: canX + size * (0.28 + 0.03 * Double(d)),
                        y: canY + size * (0.08 + 0.3 * fall),
                        width: size * 0.04,
                        height: size * 0.06
                    )),
                    with: .color(color(0x6FA6C9, 0.8 * (1 - fall)))
                )
            }
        case 7:
            arm(1, tipX: 0.62, tipY: 1.05)
            arm(-1, tipX: 0.62, tipY: 1.05)
        case 8:
            // Chatting: a small speech bubble with three dots.
            let bx = cx + w * 0.5, by = bottom - h * 1.12
            context.fill(
                Path(ellipseIn: CGRect(x: bx - size * 0.2, y: by - size * 0.14, width: size * 0.4, height: size * 0.28)),
                with: .color(color(0xFFFFFF, 0.95))
            )
            for d in 0 ..< 3 {
                let lit = time == 0 ? 1.0 : (sin(phase * 1.2 - Double(d) * 0.9) * 0.5 + 0.5)
                context.fill(
                    Path(ellipseIn: CGRect(
                        x: bx - size * 0.11 + size * 0.11 * Double(d),
                        y: by - size * 0.03,
                        width: size * 0.06,
                        height: size * 0.06
                    )),
                    with: .color(ink.opacity(0.35 + 0.6 * lit))
                )
            }
        default:
            break
        }
    }

    // MARK: Floating leaves and foreground

    /// What drifts through the air, by season: fireflies in the dark garden, blossom petals in spring,
    /// pollen in summer, falling leaves in autumn, snow in winter, petals again at the end. At most
    /// 26 in all, drawn in screen space, and none at all under Reduce Motion.
    /// What falls through the air, by the season it is: fireflies at night, petals with the
    /// blossom, leaves in autumn, snow in winter. Drawn live on every frame (`FinaleParticles`).
    func drawSeasonParticles(into context: inout some ScenePainter) {
        guard time != 0 else { return }
        let look = look
        let fireflies = max(0, min(1, 1 - look.daylight * 1.6))
        let petals = look.blossom
        let leaves = max(0, min(1, look.bare * 4)) * (1 - look.snow)
        let snow = look.snow
        let w = Double(size.width), h = Double(size.height)
        for i in 0 ..< 26 {
            let phase = L.rnd(i, 71)
            let speed = 0.035 + 0.05 * L.rnd(i, 72)
            let fall = (time * speed + phase).truncatingRemainder(dividingBy: 1)
            let drift = sin(time * (0.5 + L.rnd(i, 73)) + Double(i)) * 22
            let x = L.rnd(i, 74) * w + drift
            let share = Double(i) / 26
            if share < fireflies * 0.55 {
                let y = h * (0.4 + 0.35 * L.rnd(i, 75)) + cos(time * 0.6 + Double(i)) * 14
                let glow = 0.3 + 0.7 * max(0, sin(time * 1.1 + phase * 6))
                context.fill(
                    Path(ellipseIn: CGRect(x: x - 7, y: y - 7, width: 14, height: 14)),
                    with: .color(Color(red: 0.93, green: 0.97, blue: 0.6).opacity(0.1 * glow))
                )
                context.fill(
                    Path(ellipseIn: CGRect(x: x - 1.6, y: y - 1.6, width: 3.2, height: 3.2)),
                    with: .color(Color(red: 0.96, green: 1, blue: 0.7).opacity(0.3 + 0.6 * glow))
                )
            } else if share < petals * 0.7 {
                let y = fall * (h + 20) - 10
                let spin = time * 1.4 + Double(i)
                context.fill(
                    Path(ellipseIn: CGRect(x: x - 3.2, y: y - 1.8, width: 6.4 * abs(cos(spin)) + 2, height: 3.6)),
                    with: .color(YearLook.RGB(0xF8B8D0).color(0.85))
                )
            } else if share < leaves * 0.8 {
                let y = fall * (h + 20) - 10
                let spin = time * 1.2 + Double(i)
                let tone = [0xE07A2B, 0xC9561F, 0xE9A33A][i % 3]
                var leaf = context
                leaf.translateBy(x: x, y: y)
                leaf.rotate(by: .radians(spin))
                leaf.fill(
                    Path(ellipseIn: CGRect(x: -5, y: -2.4, width: 10, height: 4.8)),
                    with: .color(YearLook.RGB(UInt32(tone)).color(0.9))
                )
            } else if share < snow {
                let y = fall * (h + 20) - 10
                context.fill(Path(ellipseIn: CGRect(x: x - 1.8, y: y - 1.8, width: 3.6, height: 3.6)), with: .color(.white.opacity(0.85)))
            }
        }
    }

    /// Dark grass at the bottom corners, in screen space: a layer in front of everything that moves
    /// less than the world does, from Day 100.
    private func drawForeground(into context: inout some ScenePainter, cam _: LifetimeCamera) {
        let reveal = L.grow(age, from: 3.8, over: 1.5)
        guard reveal > 0 else { return }
        for i in 0 ..< 26 {
            let left = i < 13
            let k = Double(i % 13)
            let x = left ? k * size.width * 0.018 : size.width - k * size.width * 0.018
            let h = (22 + 26 * L.rnd(i, 75)) * reveal
            let lean = (L.rnd(i, 76) - 0.5) * 12
            var blade = Path()
            blade.move(to: CGPoint(x: x - 4, y: size.height + 2))
            blade.addQuadCurve(to: CGPoint(x: x + lean, y: size.height - h), control: CGPoint(x: x + lean * 0.3, y: size.height - h * 0.5))
            blade.addQuadCurve(to: CGPoint(x: x + 4, y: size.height + 2), control: CGPoint(x: x + lean * 0.3 + 3, y: size.height - h * 0.4))
            context.fill(blade, with: .color(color(0x4F7A33, 0.9)))
        }
    }
}

// MARK: - The tree

/// Draws a pea tree in tree space (the garden's own coordinates, relative to the root, y down).
/// The hero tree is the one the person grew, so it carries their leaves; minis are its offspring.
struct TreeArtist {
    enum Detail { case hero, mini }

    let age: Double
    let time: Double
    let leaves: [GardenState.Leaf]
    var peas: [GardenState.Pea] = []
    var detail: Detail = .hero
    var seed = 0
    /// The season: foliage colour, how bare the boughs are, snow.
    var look: YearLook = .neutral
    /// Leaves and blossoms are gathered here and filled a few shapes at a time (one per colour)
    /// instead of one fill per leaf: hundreds of leaves become a handful of drawing operations.
    let batch = FoliageBatch()

    typealias L = LifetimeLayout

    private func color(_ hex: Int, _ opacity: Double = 1) -> Color {
        ColorValue(hex: UInt32(hex)).color.opacity(opacity)
    }

    /// Wind: higher parts lean further. Zero under Reduce Motion.
    private var sway: Double {
        time == 0 ? 0 : sin(time * 0.9 + Double(seed)) * 3.2
    }

    private func swayed(_ p: CGPoint) -> CGPoint {
        CGPoint(x: p.x + sway * Double(-p.y) / 180, y: p.y)
    }

    private func swayedCurve(_ c: L.Curve) -> L.Curve {
        (swayed(c.base), swayed(c.control), swayed(c.end))
    }

    /// A leaf seen from the side: its midrib arcs up and out and the tip droops, the upper surface is
    /// lit and the underside shows as a darker edge, with a midrib on the larger ones. Leaves lie
    /// closer to horizontal than the branch they grow from, as real ones do.
    func fillLeaf(
        _ context: inout some ScenePainter,
        base: CGPoint,
        dir rawDir: CGPoint,
        length rawLength: Double,
        width rawWidth: Double,
        tone: Int
    ) {
        // Kept smaller than the branch spacing, so the canopy reads as many leaves, not a few big ones.
        let length = rawLength * 0.72, width = rawWidth * 0.72
        guard length > 0.2, !look.hasFallen(tone &* 31 &+ Int(base.x * 7)) else { return }
        // Pull the direction toward horizontal.
        let flat = CGPoint(x: rawDir.x * 1.3, y: rawDir.y * 0.6)
        let norm = max(0.0001, (flat.x * flat.x + flat.y * flat.y).squareRoot())
        let dir = CGPoint(x: flat.x / norm, y: flat.y / norm)
        // "Up" on screen, perpendicular to the leaf.
        let a = CGPoint(x: -dir.y, y: dir.x)
        let up = a.y <= 0 ? a : CGPoint(x: dir.y, y: -dir.x)
        func mid(_ t: Double) -> CGPoint {
            let lift = sin(Double.pi * t) * length * 0.16 - t * t * length * 0.12
            return CGPoint(x: base.x + dir.x * length * t + up.x * lift, y: base.y + dir.y * length * t + up.y * lift)
        }
        func edge(_ t: Double, _ side: Double) -> CGPoint {
            let m = mid(t)
            let w = width * sin(Double.pi * pow(t, 0.75)) * (side > 0 ? 0.95 : 0.5)
            return CGPoint(x: m.x + up.x * w * side, y: m.y + up.y * w * side)
        }
        let steps = 8
        // A smooth line through points: quadratic curves through the midpoints, so no corners.
        func smooth(_ points: [CGPoint], into path: inout Path) {
            guard points.count > 1 else { return }
            for i in 1 ..< points.count - 1 {
                let m = CGPoint(x: (points[i].x + points[i + 1].x) / 2, y: (points[i].y + points[i + 1].y) / 2)
                path.addQuadCurve(to: m, control: points[i])
            }
            path.addLine(to: points[points.count - 1])
        }
        let upper = (0 ... steps).map { edge(Double($0) / Double(steps), 1) }
        let lower = (0 ... steps).map { edge(Double(steps - $0) / Double(steps), -1) }
        let slot = abs(tone) % 4
        batch.blades[slot].move(to: base)
        smooth(upper, into: &batch.blades[slot])
        smooth(lower, into: &batch.blades[slot])
        batch.blades[slot].closeSubpath()
        // The underside: a darker sliver along the lower edge.
        batch.under.move(to: base)
        smooth((0 ... steps).map { mid(Double($0) / Double(steps)) }, into: &batch.under)
        smooth(lower, into: &batch.under)
        batch.under.closeSubpath()
        if length > 9 {
            batch.ribs.move(to: mid(0.06))
            for i in 1 ... steps {
                batch.ribs.addLine(to: mid(0.06 + 0.8 * Double(i) / Double(steps)))
            }
        }
    }

    /// Snow settled on the tree in winter: a soft drift on top of every leafy cluster and along the
    /// crown, white over a faint blue shade, all in two fills. Drawn under the lights and baubles.
    func drawSnowOnBoughs(_ context: inout some ScenePainter, canopy: Double, lush: Double) {
        let snow = look.snow * L.grow(age, from: 1.2, over: 0.8)
        guard snow > 0.05, canopy > 0 else { return }
        var white = Path()
        var shade = Path()
        func drift(_ center: CGPoint, _ r: Double, _ k: Int) {
            guard r > 2.5 else { return }
            let w = r * (0.75 + 0.45 * L.rnd(k, 81))
            let h = r * (0.22 + 0.12 * L.rnd(k, 83))
            let top = CGPoint(x: center.x + (L.rnd(k, 82) - 0.5) * r * 0.4, y: center.y - r * 0.52)
            let left = CGPoint(x: top.x - w / 2, y: top.y + h * 0.3)
            let right = CGPoint(x: top.x + w / 2, y: top.y + h * 0.3)
            // A rounded top and a gently scalloped underside, like snow sitting on leaves.
            var p = Path()
            p.move(to: left)
            p.addQuadCurve(to: right, control: CGPoint(x: top.x, y: top.y - h * 1.2))
            p.addQuadCurve(
                to: CGPoint(x: top.x + w * 0.12, y: top.y + h * 0.55),
                control: CGPoint(x: top.x + w * 0.35, y: top.y + h * 0.75)
            )
            p.addQuadCurve(to: left, control: CGPoint(x: top.x - w * 0.3, y: top.y + h * 0.95))
            p.closeSubpath()
            white.addPath(p)
            shade.addEllipse(in: CGRect(x: top.x - w * 0.44, y: top.y + h * 0.1, width: w * 0.88, height: h * 0.75))
        }
        for b in L.branches {
            let f = L.grow(age, from: b.starts, over: 1.4)
            guard f > 0 else { continue }
            let c = swayedCurve(L.branchCurve(b, growth: f))
            let r = (15 + 9 * L.rnd(b.index + seed, 51)) * canopy * f * (1 + 0.4 * lush)
            drift(c.end, r, b.index * 7 + seed)
            if detail == .hero {
                drift(L.quad(c, 0.62), r * 0.5, b.index * 7 + seed + 3)
            }
        }
        let crown = L.grow(age, from: 3.4, over: 2)
        for k in 0 ..< 7 where crown > 0 {
            let p = swayed(L.stemPoint(0.6 + 0.062 * Double(k)))
            let r = (14 + 8 * L.rnd(k + seed, 55)) * crown * (1 + 0.3 * lush)
            let dx = (L.rnd(k + seed, 56) - 0.5) * 26 * crown
            drift(CGPoint(x: p.x + dx, y: p.y), r, k * 11 + seed + 40)
        }
        context.fill(shade, with: .color(Color(red: 0.72, green: 0.8, blue: 0.9).opacity(0.75 * snow)))
        context.fill(white, with: .color(Color(red: 0.97, green: 0.98, blue: 1).opacity(0.96 * snow)))
    }

    /// Winter dresses the tree: a string of warm lights along each branch, baubles at the branch ends
    /// and a star on top. The lights twinkle as the tree is redrawn through the season.
    func drawFestive(_ context: inout some ScenePainter, top: CGPoint) {
        let f = look.festive * L.grow(age, from: 2.2, over: 0.8)
        guard f > 0.02 else { return }
        let bulbs: [Color] = [
            Color(red: 1, green: 0.88, blue: 0.55), Color(red: 1, green: 0.45, blue: 0.42),
            Color(red: 0.55, green: 0.85, blue: 1), Color(red: 0.75, green: 0.95, blue: 0.5)
        ]
        // All bulbs of one colour are one shape, and each colour pulses together, like a real string of
        // lights: four glows and four cores for the whole tree, however many bulbs it has.
        var glows = [Path](repeating: Path(), count: bulbs.count)
        var cores = [Path](repeating: Path(), count: bulbs.count)
        var lit = 0
        for b in L.branches {
            let g = L.grow(age, from: b.starts, over: 1.4)
            guard g > 0.4 else { continue }
            let c = swayedCurve(L.branchCurve(b, growth: g))
            for m in 0 ..< 4 {
                let u = 0.28 + 0.21 * Double(m)
                let p = L.quad(c, u)
                let at = CGPoint(x: p.x + (L.rnd(b.index * 4 + m, 71) - 0.5) * 8, y: p.y + 3 + L.rnd(b.index * 4 + m, 72) * 4)
                glows[lit % bulbs.count].addEllipse(in: CGRect(x: at.x - 5, y: at.y - 5, width: 10, height: 10))
                cores[lit % bulbs.count].addEllipse(in: CGRect(x: at.x - 1.8, y: at.y - 1.8, width: 3.6, height: 3.6))
                lit += 1
            }
            // A bauble hanging from every other branch end.
            guard b.index.isMultiple(of: 2) else { continue }
            let tones: [Color] = [
                Color(red: 0.85, green: 0.2, blue: 0.24), Color(red: 0.95, green: 0.76, blue: 0.3), Color(
                    red: 0.24,
                    green: 0.48,
                    blue: 0.85
                )
            ]
            let hang = CGPoint(x: c.end.x, y: c.end.y + 6)
            var string = Path()
            string.move(to: c.end)
            string.addLine(to: hang)
            context.stroke(string, with: .color(.white.opacity(0.5 * f)), lineWidth: 0.5)
            context.fill(
                Path(ellipseIn: CGRect(x: hang.x - 3.6, y: hang.y, width: 7.2, height: 7.2)),
                with: .color(tones[(b.index / 2) % tones.count].opacity(f))
            )
            context.fill(
                Path(ellipseIn: CGRect(x: hang.x - 2.2, y: hang.y + 1.2, width: 2.2, height: 2.2)),
                with: .color(.white.opacity(0.6 * f))
            )
        }
        for (i, bulb) in bulbs.enumerated() {
            let twinkle = 0.5 + 0.5 * sin(age * 31 + Double(i) * 1.9)
            context.fill(glows[i], with: .color(bulb.opacity(0.32 * twinkle * f)))
            context.fill(cores[i], with: .color(bulb.opacity((0.65 + 0.35 * twinkle) * f)))
        }
        // The star.
        // Above the crown, which rises past the top of the trunk as the tree fills in.
        let star = CGPoint(x: top.x, y: top.y - 10 - 24 * L.grow(age, from: 3.4, over: 2))
        context.fill(
            Path(ellipseIn: CGRect(x: star.x - 14, y: star.y - 14, width: 28, height: 28)),
            with: .color(Color(red: 1, green: 0.9, blue: 0.5).opacity(0.3 * f))
        )
        var points = Path()
        for i in 0 ..< 10 {
            let a = -Double.pi / 2 + Double(i) * .pi / 5
            let radius = i.isMultiple(of: 2) ? 10.0 : 4.2
            let pt = CGPoint(x: star.x + cos(a) * radius, y: star.y + sin(a) * radius)
            if i == 0 {
                points.move(to: pt)
            } else {
                points.addLine(to: pt)
            }
        }
        points.closeSubpath()
        context.fill(points, with: .color(Color(red: 1, green: 0.84, blue: 0.3).opacity(f)))
    }

    /// Fills everything gathered so far, then starts afresh.
    func flushFoliage(_ context: inout some ScenePainter) {
        for slot in 0 ..< 4 where !batch.blades[slot].isEmpty {
            context.fill(batch.blades[slot], with: .color(look.leaf(slot)))
        }
        if !batch.under.isEmpty {
            context.fill(batch.under, with: .color(.black.opacity(0.2)))
        }
        if !batch.ribs.isEmpty {
            context.stroke(batch.ribs, with: .color(.black.opacity(0.18)), lineWidth: 0.6)
        }
        if !batch.petals.isEmpty {
            context.fill(batch.petals, with: .color(Color(red: 1, green: 0.86, blue: 0.92).opacity(0.95 * look.blossom)))
        }
        if !batch.hearts.isEmpty {
            context.fill(batch.hearts, with: .color(Color(red: 0.98, green: 0.62, blue: 0.72).opacity(look.blossom)))
        }
        batch.reset()
    }

    /// One leaf, filled at once (for the odd leaf outside the tree, like a sprout on a pea).
    func fillLeafNow(_ context: inout some ScenePainter, base: CGPoint, dir: CGPoint, length: Double, width: Double, tone: Int) {
        fillLeaf(&context, base: base, dir: dir, length: length, width: width, tone: tone)
        flushFoliage(&context)
    }

    /// A cluster of individual leaves fanned around `center`, layered so the ones at the top catch the
    /// light, with a few small five-petal blossoms among them when the tree is in flower.
    func foliage(_ context: inout some ScenePainter, center: CGPoint, radius: Double, seed: Int, full: Double) {
        guard radius > 1.5, full > 0.05 else { return }
        let count = min(16, 7 + Int(radius / 3))
        for i in 0 ..< count {
            let a = Double(i) / Double(count) * 2 * .pi + L.rnd(seed + i, 81) * 0.8
            let reach = radius * (0.35 + 0.55 * L.rnd(seed + i, 82))
            let base = CGPoint(x: center.x + cos(a) * reach * 0.6, y: center.y + sin(a) * reach * 0.48)
            let dir = CGPoint(x: cos(a), y: sin(a) * 0.8 - 0.25)
            let len = radius * (0.5 + 0.25 * L.rnd(seed + i, 83))
            fillLeaf(&context, base: base, dir: dir, length: len / 0.72, width: len * 0.42 / 0.72, tone: seed + i)
        }
        // Blossoms: in the thaw and the last spring, small flowers open across the canopy.
        let bloom = look.blossom
        guard bloom > 0.05 else { return }
        let flowers = Int(Double(count) * 0.7 * bloom)
        for i in 0 ..< flowers {
            let a = L.rnd(seed + i, 91) * 2 * .pi
            let reach = radius * 0.75 * L.rnd(seed + i, 92)
            let c = CGPoint(x: center.x + cos(a) * reach, y: center.y + sin(a) * reach * 0.7)
            let pr = max(0.8, radius * 0.11)
            for petal in 0 ..< 5 {
                let pa = Double(petal) / 5 * 2 * .pi + L.rnd(seed + i, 93)
                let pc = CGPoint(x: c.x + cos(pa) * pr, y: c.y + sin(pa) * pr)
                batch.petals.addEllipse(in: CGRect(x: pc.x - pr, y: pc.y - pr, width: pr * 2, height: pr * 2))
            }
            batch.hearts.addEllipse(in: CGRect(x: c.x - pr * 0.55, y: c.y - pr * 0.55, width: pr * 1.1, height: pr * 1.1))
        }
    }

    /// A branch as a filled shape that tapers from `w0` to `w1`, so it reads as wood, not a line.
    private func taper(_ context: inout some ScenePainter, _ c: L.Curve, w0: Double, w1: Double, tone: Color) {
        let steps = 7
        var left: [CGPoint] = [], right: [CGPoint] = []
        for i in 0 ... steps {
            let u = Double(i) / Double(steps)
            let p = L.quad(c, u)
            let t = L.tangent(c, u)
            let w = (w0 + (w1 - w0) * u) / 2
            left.append(CGPoint(x: p.x - t.y * w, y: p.y + t.x * w))
            right.append(CGPoint(x: p.x + t.y * w, y: p.y - t.x * w))
        }
        var path = Path()
        path.move(to: left[0])
        for p in left.dropFirst() {
            path.addLine(to: p)
        }
        for p in right.reversed() {
            path.addLine(to: p)
        }
        path.closeSubpath()
        context.fill(path, with: .color(tone))
    }

    /// A fan of leaves around a point, pointing the way the branch does.
    private func cluster(
        _ context: inout some ScenePainter,
        at p: CGPoint,
        direction t: CGPoint,
        count: Int,
        size: Double,
        grown: Double,
        tone: Int
    ) {
        guard grown > 0 else { return }
        for k in 0 ..< count {
            let spread = (Double(k) / Double(max(1, count - 1)) - 0.5) * 2.2
            let turn = spread * 0.9 + 0.1 * L.rnd(tone * 13 + k, 41)
            let d = CGPoint(x: t.x * cos(turn) - t.y * sin(turn), y: t.x * sin(turn) + t.y * cos(turn))
            let len = size * (0.85 + 0.3 * L.rnd(tone * 13 + k, 42)) * grown
            fillLeaf(&context, base: p, dir: d, length: len, width: len * 0.5, tone: tone + k)
        }
    }

    func drawHero(into context: inout some ScenePainter) {
        let isHero = detail == .hero
        let bark = color(0x4F7A33)
        let dark = color(0x3E6228)

        // Roots flare at the base of the trunk.
        if isHero {
            for side in [-1.0, 1.0] {
                var root = Path()
                root.move(to: CGPoint(x: side * 3, y: -4))
                root.addQuadCurve(to: CGPoint(x: side * 24, y: 2), control: CGPoint(x: side * 10, y: 2))
                root.addQuadCurve(to: CGPoint(x: side * 4, y: 3), control: CGPoint(x: side * 12, y: 5))
                context.fill(root, with: .color(dark))
            }
        }

        // Trunk: the original stem, thickening with age.
        // The trunk only reaches as high as the highest branch that has started, so a young plant
        // never shows a bare pole above its leaves.
        let reach = min(1, max(0.34, (L.branches.filter { L.grow(age, from: $0.starts, over: 1.4) > 0 }.map(\.t).max() ?? 0) + 0.1))
        let width = isHero ? 4 + 5.5 * L.clamp(age / 4) : 5
        // Drawn in three bands that narrow toward the top, so the trunk tapers like a real one and
        // never ends in a blunt pole.
        let points = (0 ... 16).map { swayed(L.stemPoint(reach * Double($0) / 16)) }
        for (range, scale) in [(0 ... 11, 1.0), (10 ... 14, 0.74), (13 ... 16, 0.5)] as [(ClosedRange<Int>, Double)] {
            var band = Path()
            band.move(to: points[range.lowerBound])
            for i in range.dropFirst() {
                band.addLine(to: points[i])
            }
            context.stroke(band, with: .color(bark), style: StrokeStyle(lineWidth: width * scale, lineCap: .round, lineJoin: .round))
        }

        // The crown: dark leafy mass behind the branches, filling in with the years.
        let canopy = L.grow(age, from: 2, over: 2.8)
        let lush = L.grow(age, from: 4, over: 2)
        if canopy > 0 {
            for b in L.branches {
                let f = L.grow(age, from: b.starts, over: 1.4)
                guard f > 0 else { continue }
                let c = swayedCurve(L.branchCurve(b, growth: f))
                // In winter the canopy thins to almost nothing, and snow settles on what is left.
                let full = 1 - 0.95 * look.bare
                let r = (15 + 9 * L.rnd(b.index + seed, 51)) * canopy * f * (1 + 0.4 * lush) * full
                // A soft shaded mass for depth, then real leaves (and blossoms in spring) over it, so the
                // canopy reads as foliage and never as coloured circles.
                context.fill(
                    Path(ellipseIn: CGRect(x: c.end.x - r * 0.85, y: c.end.y - r * 0.66, width: r * 1.7, height: r * 1.32)),
                    with: look.canopy(b.index + 1, center: c.end, radius: r, opacity: 0.38 * full)
                )
                foliage(&context, center: c.end, radius: r, seed: b.index * 13 + seed, full: full)
            }
            // The crown along the top of the stem fills in later, so the stem never reads as beads.
            let crown = L.grow(age, from: 3.4, over: 2)
            for k in 0 ..< 7 where crown > 0 {
                let p = swayed(L.stemPoint(0.6 + 0.062 * Double(k)))
                let r = (14 + 8 * L.rnd(k + seed, 55)) * crown * (1 + 0.3 * lush) * (1 - 0.85 * look.bare)
                let dx = (L.rnd(k + seed, 56) - 0.5) * 26 * crown
                context.fill(
                    Path(ellipseIn: CGRect(x: p.x + dx - r * 0.85, y: p.y - r * 0.68, width: r * 1.7, height: r * 1.36)),
                    with: look.canopy(k + 1, center: CGPoint(x: p.x + dx, y: p.y), radius: r, opacity: 0.38 * (1 - 0.8 * look.bare))
                )
                foliage(&context, center: CGPoint(x: p.x + dx, y: p.y), radius: r, seed: k * 17 + 5 + seed, full: 1 - 0.8 * look.bare)
            }
        }

        // Main branches and their sub-branches, each attached where its parent is.
        let mains = isHero ? L.branches : L.branches.filter { $0.index % 4 < 2 }
        for b in mains {
            let f = L.grow(age, from: b.starts, over: 1.4)
            guard f > 0 else { continue }
            let parentCurve = L.branchCurve(b, growth: f)
            let c = swayedCurve(parentCurve)
            taper(&context, c, w0: (3.6 - 1.8 * b.t) * (0.5 + 0.5 * f), w1: 0.8, tone: bark)
            // Leaves along the main branch, each at a fixed place on it.
            for m in 0 ..< 5 {
                let u = 0.3 + 0.15 * Double(m)
                let grown = L.grow(f, from: 0.12 + 0.1 * Double(m), over: 0.5)
                guard grown > 0 else { continue }
                let at = L.quad(c, u), t = L.tangent(c, u)
                let side: Double = m.isMultiple(of: 2) ? 1 : -1
                let turn = (52 + 14 * L.rnd(b.index * 6 + m, 52)) * .pi / 180 * side
                let dir = CGPoint(x: t.x * cos(turn) - t.y * sin(turn), y: t.x * sin(turn) + t.y * cos(turn))
                let len = (11 + 6 * L.rnd(b.index * 6 + m, 53)) * grown
                fillLeaf(&context, base: at, dir: dir, length: len, width: len * 0.5, tone: b.index + m)
            }
            cluster(&context, at: c.end, direction: L.tangent(c, 1), count: 5, size: 15, grown: f, tone: b.index)
            guard isHero else { continue }
            for sub in L.subBranches where sub.parent == b.index {
                let sf = L.grow(age, from: sub.starts, over: 1.1)
                guard sf > 0 else { continue }
                let sc = swayedCurve(L.subCurve(sub, parent: parentCurve, growth: sf))
                taper(&context, sc, w0: 1.8 * (0.5 + 0.5 * sf), w1: 0.5, tone: bark)
                for m in 0 ..< 3 {
                    let u = 0.35 + 0.28 * Double(m)
                    let g = L.grow(sf, from: 0.1 + 0.15 * Double(m), over: 0.5)
                    guard g > 0 else { continue }
                    let at = L.quad(sc, u), t = L.tangent(sc, u)
                    let side: Double = m.isMultiple(of: 2) ? 1 : -1
                    let turn = 55 * .pi / 180 * side
                    let dir = CGPoint(x: t.x * cos(turn) - t.y * sin(turn), y: t.x * sin(turn) + t.y * cos(turn))
                    let len = 10 * g
                    fillLeaf(&context, base: at, dir: dir, length: len, width: len * 0.5, tone: sub.parent * 3 + sub.m + m)
                }
                cluster(&context, at: sc.end, direction: L.tangent(sc, 1), count: 4, size: 11, grown: sf, tone: sub.parent * 3 + sub.m)
            }
        }

        // Everything gathered so far goes down now: canopy, branch leaves and blossoms over the wood.
        flushFoliage(&context)
        drawSnowOnBoughs(&context, canopy: canopy, lush: lush)
        guard isHero else { return }
        drawFestive(&context, top: swayed(L.stemPoint(reach)))

        // The leaves the person's interests grew: same slots, same branchlets, always there.
        for leaf in leaves {
            do {
                let side = GardenState.leafSide(slot: leaf.slot)
                let g = LeafGeometry(leaf: leaf, side: side, crowd: leaves.count)
                let origin = swayed(CGPoint(x: g.attach.x - GardenView.root.x, y: g.attach.y - GardenView.root.y))
                let stemAt = swayed(CGPoint(x: g.base.x - GardenView.root.x, y: g.base.y - GardenView.root.y))
                func pt(_ along: CGFloat, _ across: CGFloat) -> CGPoint {
                    CGPoint(
                        x: origin.x + g.direction.x * along + g.direction.y * across,
                        y: origin.y + g.direction.y * along - g.direction.x * across
                    )
                }
                var twig = Path()
                twig.move(to: stemAt)
                twig.addLine(to: origin)
                context.stroke(twig, with: .color(GardenPalette.stem.color), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                // The same curved, side-on leaf as in the garden, moved with the sway.
                // Three quarters of their garden size, scaled about where they attach, so they sit in
                // proportion with the grown tree.
                let shift = CGAffineTransform(translationX: -g.attach.x, y: -g.attach.y)
                    .concatenating(CGAffineTransform(scaleX: 0.75, y: 0.75))
                    .concatenating(CGAffineTransform(translationX: origin.x, y: origin.y))
                let curve = LeafCurve(geometry: g, blade: 1)
                let tone = (abs(leaf.tone) + (side > 0 ? 0 : 1)) % 4
                context.fill(curve.outline().applying(shift), with: .color(GardenPalette.leaves[tone].color))
                context.fill(curve.underside().applying(shift), with: .color(.black.opacity(0.22)))
                context.fill(curve.upperHalf().applying(shift), with: .color(.white.opacity(0.14)))
                context.stroke(curve.outline().applying(shift), with: .color(GardenPalette.stem.color), lineWidth: 0.9)
                context.stroke(curve.midrib().applying(shift), with: .color(GardenPalette.stem.color.opacity(0.7)), lineWidth: 1)
            }
        }

        // The person's commitments: one pea each, on a stalk beside the leaf of its interest, at the
        // same fixed spot as in the garden. At most eight spots per leaf, so this is a handful of
        // circles and never a collection that grows.
        for pea in peas {
            let from: CGPoint
            let side: Double
            if let slot = pea.anchorSlot {
                side = GardenState.leafSide(slot: slot)
                let attach = LeafGeometry(slot: slot, side: side, crowd: leaves.count).attach
                from = swayed(CGPoint(x: attach.x - GardenView.root.x, y: attach.y - GardenView.root.y))
            } else {
                side = 1
                from = swayed(L.stemPoint(0.45))
            }
            let offset = GardenState.peaOffset(index: pea.index)
            let center = CGPoint(x: from.x + side * offset.x, y: from.y + offset.y)
            var stalk = Path()
            stalk.move(to: from)
            stalk.addLine(to: CGPoint(x: center.x, y: center.y - 4))
            context.stroke(stalk, with: .color(GardenPalette.stem.color), style: StrokeStyle(lineWidth: 1.3, lineCap: .round))
            context.fill(
                Path(ellipseIn: CGRect(x: center.x - 5, y: center.y - 5, width: 10, height: 10)),
                with: .color(GardenPalette.leaves[2].color)
            )
            context.stroke(
                Path(ellipseIn: CGRect(x: center.x - 5, y: center.y - 5, width: 10, height: 10)),
                with: .color(GardenPalette.podShade.color),
                lineWidth: 1
            )
            context.fill(
                Path(ellipseIn: CGRect(x: center.x - 2.8, y: center.y - 3.4, width: 3, height: 3)),
                with: .color(.white.opacity(0.5))
            )
        }

        // A handful of pea pods, the tree's Circles: peas growing together. Never more than six, spread
        // over different branches, arriving one by one from about Day 100.
        var podIndex = 0
        for sub in L.subBranches where L.rnd(sub.parent * 3 + sub.m, 61) > 0.55 {
            guard podIndex < 6 else { break }
            podIndex += 1
            let grown = L.grow(age, from: 2.0 + 0.3 * Double(podIndex), over: 1.2)
            guard grown > 0, !look.hasFallen(podIndex &* 97) else { continue }
            let parentBranch = L.branches[sub.parent]
            let parent = L.branchCurve(parentBranch, growth: L.grow(age, from: parentBranch.starts, over: 1.4))
            let sc = swayedCurve(L.subCurve(sub, parent: parent, growth: L.grow(age, from: sub.starts, over: 1.1)))
            let at = L.quad(sc, 0.7)
            let swing = time == 0 ? 0 : sin(time * 1.4 + Double(podIndex)) * 0.1
            drawPod(&context, from: at, size: 14 * grown, swing: swing)
        }

        // Treehouses on branches, with the rope that holds them from Day 100.
        for j in [] as [Int] { // treehouses retired: the finale is about the tree, not decorations

            let b = L.branches[j]
            let appear = L.grow(age, from: 4.0 + 0.15 * Double(j / 4), over: 0.9)
            guard appear > 0 else { continue }
            let c = swayedCurve(L.branchCurve(b, growth: L.grow(age, from: b.starts, over: 1.4)))
            let at = L.quad(c, 0.52)
            let w = 22 * appear, h = 15 * appear
            let dropY = at.y + 9 * appear
            for dx in [-1.0, 1.0] {
                var rope = Path()
                rope.move(to: CGPoint(x: at.x + dx * w * 0.42, y: dropY))
                rope.addLine(to: CGPoint(x: at.x + dx * 2, y: at.y))
                context.stroke(rope, with: .color(color(0x9A7B4F)), lineWidth: 0.9)
            }
            context.fill(
                Path(roundedRect: CGRect(x: at.x - w * 0.6, y: dropY, width: w * 1.2, height: 2.4 * appear), cornerRadius: 1),
                with: .color(color(0x8C6A4A))
            )
            context.fill(Path(CGRect(x: at.x - w / 2, y: dropY - h, width: w, height: h)), with: .color(color(0xE9D3A7)))
            var roof = Path()
            roof.move(to: CGPoint(x: at.x - w * 0.62, y: dropY - h))
            roof.addLine(to: CGPoint(x: at.x, y: dropY - h * 1.65))
            roof.addLine(to: CGPoint(x: at.x + w * 0.62, y: dropY - h))
            roof.closeSubpath()
            context.fill(roof, with: .color(color(0xC27C52)))
            context.fill(
                Path(ellipseIn: CGRect(x: at.x - 2.4 * appear, y: dropY - h * 0.62, width: 4.8 * appear, height: 4.8 * appear)),
                with: .color(color(0x6E5139))
            )
            context.fill(
                Path(CGRect(x: at.x + w * 0.16, y: dropY - h * 0.85, width: w * 0.2, height: h * 0.22)),
                with: .color(color(0xFFE9A8))
            )
        }
    }

    /// A pea pod hanging from a thin stalk.
    /// A pea pod hanging on its stalk: a plump, curved shell, shaded so it has volume, split open
    /// along the top to show three round peas with little sleepy faces (the friends who became it),
    /// and a tiny curled sepal where it meets the stalk.
    private func drawPod(_ context: inout some ScenePainter, from anchor: CGPoint, size: Double, swing: Double) {
        var pod = context
        pod.translateBy(x: anchor.x, y: anchor.y)
        pod.rotate(by: .radians(swing))
        var stalk = Path()
        stalk.move(to: .zero)
        stalk.addQuadCurve(to: CGPoint(x: size * 0.1, y: size * 0.55), control: CGPoint(x: size * 0.18, y: size * 0.2))
        pod.stroke(stalk, with: .color(color(0x4F7A33)), style: StrokeStyle(lineWidth: max(0.5, size * 0.08), lineCap: .round))
        pod.translateBy(x: size * 0.1, y: size * 0.55)
        pod.rotate(by: .radians(1.25))
        let w = size * 2.0, h = size * 0.9
        // The shell: fuller in the middle, pointed at the far end, curving like a real pod.
        var shell = Path()
        shell.move(to: CGPoint(x: 0, y: 0))
        shell.addCurve(
            to: CGPoint(x: w, y: h * 0.05),
            control1: CGPoint(x: w * 0.2, y: -h * 0.62),
            control2: CGPoint(x: w * 0.8, y: -h * 0.58)
        )
        shell.addCurve(to: CGPoint(x: 0, y: 0), control1: CGPoint(x: w * 0.82, y: h * 0.95), control2: CGPoint(x: w * 0.18, y: h * 0.9))
        shell.closeSubpath()
        pod.fill(
            shell,
            with: .linearGradient(
                // Pods stay pea-green whatever the season.
                Gradient(colors: [color(0xA9D06E), color(0x7DB24A), color(0x5E9A3F)]),
                startPoint: CGPoint(x: w * 0.4, y: -h * 0.6),
                endPoint: CGPoint(x: w * 0.6, y: h * 0.8)
            )
        )
        // The split along the top, opening to show the peas.
        var seam = Path()
        seam.move(to: CGPoint(x: w * 0.1, y: -h * 0.12))
        seam.addCurve(
            to: CGPoint(x: w * 0.9, y: -h * 0.08),
            control1: CGPoint(x: w * 0.3, y: -h * 0.5),
            control2: CGPoint(x: w * 0.7, y: -h * 0.48)
        )
        seam.addCurve(
            to: CGPoint(x: w * 0.1, y: -h * 0.12),
            control1: CGPoint(x: w * 0.7, y: h * 0.12),
            control2: CGPoint(x: w * 0.3, y: h * 0.12)
        )
        pod.fill(seam, with: .color(color(0x2F5A2A, 0.85)))
        if size > 4 {
            for i in 0 ..< 3 {
                let r = size * 0.21
                let c = CGPoint(x: w * (0.28 + 0.22 * Double(i)), y: -h * 0.14)
                let ball = CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)
                pod.fill(
                    Path(ellipseIn: ball),
                    with: .radialGradient(
                        Gradient(colors: [color(0xB8E07A), color(0x7DB24A)]),
                        center: CGPoint(x: c.x - r * 0.35, y: c.y - r * 0.35),
                        startRadius: 0,
                        endRadius: r * 1.3
                    )
                )
                if size > 9 {
                    // Sleepy faces: two closed eyes and a smile.
                    for side in [-1.0, 1.0] {
                        var eye = Path()
                        eye.move(to: CGPoint(x: c.x + side * r * 0.38 - r * 0.16, y: c.y - r * 0.05))
                        eye.addQuadCurve(
                            to: CGPoint(x: c.x + side * r * 0.38 + r * 0.16, y: c.y - r * 0.05),
                            control: CGPoint(x: c.x + side * r * 0.38, y: c.y + r * 0.12)
                        )
                        pod.stroke(eye, with: .color(GardenPalette.ink.color), lineWidth: max(0.4, r * 0.1))
                    }
                    var smile = Path()
                    smile.move(to: CGPoint(x: c.x - r * 0.2, y: c.y + r * 0.3))
                    smile.addQuadCurve(to: CGPoint(x: c.x + r * 0.2, y: c.y + r * 0.3), control: CGPoint(x: c.x, y: c.y + r * 0.5))
                    pod.stroke(smile, with: .color(GardenPalette.ink.color), lineWidth: max(0.4, r * 0.1))
                }
            }
        }
        pod.stroke(shell, with: .color(color(0x3E6228)), lineWidth: max(0.6, size * 0.07))
        // A small curled sepal where it hangs from the stalk.
        var sepal = Path()
        sepal.move(to: CGPoint(x: 0, y: 0))
        sepal.addQuadCurve(to: CGPoint(x: size * 0.35, y: -size * 0.25), control: CGPoint(x: size * 0.05, y: -size * 0.35))
        pod.stroke(sepal, with: .color(color(0x4F7A33)), style: StrokeStyle(lineWidth: max(0.5, size * 0.08), lineCap: .round))
    }
}

#if DEBUG
    /// Debug builds only: how long each part of the scene takes to draw, averaged over frames and
    /// written to a file next to the frame-pacing numbers. This is a CPU timing of the drawing
    /// calls, not a frame rate.
    enum LifetimeProfile {
        /// Only for the finale demo used by measurements; never during a real onboarding.
        static let enabled = ProcessInfo.processInfo.arguments.contains("--ui-test-ending-demo")

        private nonisolated(unsafe) static var totals: [String: Double] = [:]
        private nonisolated(unsafe) static var frames = 0
        private static let lock = NSLock()

        /// `--ui-test-scene-skip=TREE,gen0` leaves those parts out; `--ui-test-scene-only=TREE` draws only those.
        private static let skip: Set<String> = names("--ui-test-scene-skip=")
        private static let only: Set<String> = names("--ui-test-scene-only=")

        private static func names(_ prefix: String) -> Set<String> {
            ProcessInfo.processInfo.arguments.first { $0.hasPrefix(prefix) }
                .map { Set($0.dropFirst(prefix.count).split(separator: ",").map(String.init)) } ?? []
        }

        static func measure(_ name: String, _ body: () -> Void) {
            if skip.contains(name) || (!only.isEmpty && !only.contains(name)) {
                return
            }
            let start = DispatchTime.now().uptimeNanoseconds
            body()
            let ms = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
            lock.lock()
            totals[name, default: 0] += ms
            lock.unlock()
        }

        static func frameDone() {
            lock.lock()
            frames += 1
            if frames % 60 == 0, let url = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
                .appendingPathComponent("scene-cost.txt") {
                let all = totals.values.reduce(0, +) / Double(frames)
                let lines = totals.sorted { $0.value > $1.value }
                    .map { "\($0.key): \(String(format: "%.2f", $0.value / Double(frames))) ms" }
                try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? (["frames drawn: \(frames)", "total per frame: \(String(format: "%.2f", all)) ms"] + lines)
                    .joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
            }
            lock.unlock()
        }
    }
#endif

/// Three peas walk together to the foot of the tree, hop up into it one after another and become
/// the first pea pod as it grows there: friends turning into a Circle. Only on screen for that
/// moment of the year, and the pod is drawn by the tree itself, at the same place.
struct PodGathering: View {
    let age: Double
    let camera: LifetimeCamera
    let reducedClock: Bool

    typealias L = LifetimeLayout

    /// Where the first pod hangs, in tree units (the same branch the tree's pod loop picks first).
    static let podAnchor: CGPoint? = {
        guard let sub = L.subBranches.first(where: { L.rnd($0.parent * 3 + $0.m, 61) > 0.55 }) else { return nil }
        let parent = L.branchCurve(L.branches[sub.parent], growth: 1)
        return L.quad(L.subCurve(sub, parent: parent, growth: 1), 0.7)
    }()

    private static let styles = [
        MiloStyle(colorID: "peach", accessoryID: "glasses"),
        MiloStyle(colorID: "lilac", hatID: "beanie"),
        MiloStyle(colorID: "butter", accessoryID: "bow"),
    ]

    var body: some View {
        if let anchor = Self.podAnchor, age > 1.5, age < 2.9 {
            let treeScale = L.treeScale(age: age)
            let target = camera.screen(x: Double(anchor.x) * treeScale, y: Double(anchor.y) * treeScale + 10)
            let size = camera.userMiloSize * 0.5 * camera.scale
            ForEach(0 ..< 3, id: \.self) { i in
                let p = min(1, max(0, (age - 1.6 - 0.12 * Double(i)) / 0.95))
                if p > 0, p < 1 {
                    let walk = min(1, p / 0.5)
                    let hop = max(0, (p - 0.5) / 0.5)
                    // On the ground: in from the right, side by side, to the foot of the trunk.
                    let groundStart = camera.screen(x: 150 + Double(i) * 22, y: 0)
                    let trunkFoot = camera.screen(x: 14 + Double(i) * 10, y: 0)
                    let onGround = CGPoint(
                        x: groundStart.x + (trunkFoot.x - groundStart.x) * walk,
                        y: groundStart.y - size * 0.45
                    )
                    // Then up in an arc into the branch, shrinking into the pod.
                    let arc = sin(Double.pi * hop) * Double(size) * 1.4
                    let point = CGPoint(
                        x: onGround.x + (target.x - onGround.x) * hop,
                        y: onGround.y + (target.y - onGround.y) * hop - arc
                    )
                    MiloAvatarView(
                        state: hop > 0 ? .excited : .walking,
                        size: size,
                        style: Self.styles[i],
                        animated: !reducedClock,
                        seed: 40 + i,
                        grounded: hop == 0
                    )
                    .scaleEffect(1 - 0.65 * hop)
                    .opacity(hop > 0.8 ? (1 - hop) / 0.2 : 1)
                    .position(point)
                    .allowsHitTesting(false)
                }
            }
        }
    }
}

/// Leaf and blossom shapes gathered while a tree is drawn, filled together afterwards.
final class FoliageBatch {
    var blades = [Path](repeating: Path(), count: 4)
    var under = Path()
    var ribs = Path()
    var petals = Path()
    var hearts = Path()

    func reset() {
        blades = [Path](repeating: Path(), count: 4)
        under = Path()
        ribs = Path()
        petals = Path()
        hearts = Path()
    }
}

/// The moon of the dark garden that becomes the sun as the year turns, with a soft halo, rising a
/// little across the sky. Drawn live, one soft circle, so it glides instead of stepping with the sky
/// picture behind it.
struct FinaleSun: View {
    let age: Double
    let size: CGSize

    var body: some View {
        let p = min(1, max(0, age / 6))
        let look = YearLook.at(progress: p)
        let sun = YearLook.RGB(0xE9F0C0).mixed(YearLook.RGB(0xFFE9A8), min(1, p / 0.2))
        let arc = sin(Double.pi * p)
        let center = CGPoint(x: size.width * (0.8 - 0.1 * arc), y: size.height * (0.27 - 0.07 * arc))
        let radius = size.width * (0.16 + 0.1 * min(1, p / 0.3))
        Circle()
            .fill(RadialGradient(
                colors: [sun.color(0.95), sun.color(0.3 * (0.4 + 0.6 * look.daylight)), sun.color(0)],
                center: .center,
                startRadius: 0,
                endRadius: radius
            ))
            .frame(width: radius * 2, height: radius * 2)
            .position(center)
            .allowsHitTesting(false)
    }
}

/// The season's falling things (snow, petals, leaves, fireflies), live on every frame so they drift
/// smoothly. A couple of dozen small shapes: cheap to draw each frame.
struct FinaleParticles: View {
    let age: Double
    let time: Double

    var body: some View {
        Canvas { context, size in
            LifetimeRenderer(leaves: [], peas: [], age: age, time: time, size: size, layer: .front)
                .drawSeasonParticles(into: &context)
        }
        .allowsHitTesting(false)
    }
}
