import SwiftUI

/// The world of the onboarding time-lapse, drawn as one `Canvas` from a single number: `age`.
///
/// It is the same tree the person grew in onboarding. The stem is the garden's stem, and the leaves
/// the person's interests grew sit on the same slots (`LeafGeometry`); everything after that is
/// added to it: branches along the stem at fixed heights, leaves along each branch, pods, a canopy,
/// and a crowd of small Milos. All of it comes from stable indices (never random numbers drawn at
/// render time), so frame to frame nothing flips, jumps or re-rolls, and a branch only ever extends.
///
/// Hundreds of Milos are drawn as flat sprites inside this one canvas, with detail only when they
/// are big enough on screen to show it, instead of hundreds of live views.
///
/// This is an imagined future, not a prediction or anyone's real progress.
public struct LifetimeScene: View {
    private let leaves: [GardenState.Leaf]
    private let age: Double
    /// Seconds of motion for swaying and bobbing. Zero holds everything still (Reduce Motion).
    private let time: Double
    private let style: MiloStyle?
    private let milo: MiloAnimationState

    public init(
        leaves: [GardenState.Leaf],
        age: Double,
        time: Double = 0,
        style: MiloStyle? = nil,
        milo: MiloAnimationState = .happy
    ) {
        self.leaves = leaves
        self.age = min(6, max(0, age))
        self.time = time
        self.style = style
        self.milo = milo
    }

    public var body: some View {
        GeometryReader { proxy in
            let camera = LifetimeCamera(age: age, size: proxy.size)
            ZStack(alignment: .topLeading) {
                Canvas(rendersAsynchronously: false) { context, size in
                    LifetimeRenderer(leaves: leaves, age: age, time: time, size: size).draw(into: &context)
                }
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

    /// Points per world unit: zooms out as the tree and the village grow.
    var scale: CGFloat {
        let visibleHeight = LifetimeLayout.treeHeight(age: age) / LifetimeLayout.treeShare(age: age)
        return size.height / CGFloat(visibleHeight)
    }

    var groundY: CGFloat {
        size.height * 0.82
    }

    var userMiloSize: CGFloat {
        CGFloat(78 * LifetimeLayout.spriteScale(age: age))
    }

    func screen(x: Double, y: Double) -> CGPoint {
        CGPoint(x: size.width / 2 + CGFloat(x) * scale, y: groundY + CGFloat(y) * scale)
    }
}

enum LifetimeLayout {
    static let treeScales: [Double] = [1, 1.35, 1.7, 2.4, 3.6, 5.5, 12]
    /// How much of the screen's height the tree takes: it starts small beside its friends and
    /// ends vast but with sky and a whole village around it.
    static let treeShares: [Double] = [0.38, 0.4, 0.42, 0.44, 0.46, 0.46, 0.42]
    static let milosByAge: [Double] = [4, 6, 12, 30, 70, 160, 360]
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
        -66 * spriteScale(age: age)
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

    struct Branch: Equatable {
        let index: Int
        let t: Double
        let side: Double
        let angle: Double
        let length: Double
        /// Age at which it starts to extend.
        let starts: Double
    }

    /// Sixteen branches at fixed heights along the original stem, alternating sides, lower ones
    /// longer. Index is identity: branch 5 is always the same branch, in the same place.
    static let branches: [Branch] = (0 ..< 16).map { j in
        let t = min(0.95, 0.24 + 0.046 * Double(j))
        return Branch(
            index: j,
            t: t,
            side: j.isMultiple(of: 2) ? 1 : -1,
            angle: 46 + rnd(j, 1) * 24,
            length: (44 + 30 * rnd(j, 2)) * (1.25 - 0.7 * t),
            starts: 0.55 + 0.26 * Double(j)
        )
    }

    static func stemPoint(_ t: Double) -> CGPoint {
        let p = GardenPlant.point(t)
        return CGPoint(x: p.x - GardenView.root.x, y: p.y - GardenView.root.y)
    }

    /// Branch curve control points at full growth, in tree space.
    static func branchCurve(_ b: Branch, growth f: Double) -> (base: CGPoint, control: CGPoint, end: CGPoint) {
        let base = stemPoint(b.t)
        let a = (GardenPlant.heading(b.t) + b.side * b.angle) * .pi / 180
        let d = CGPoint(x: sin(a), y: -cos(a))
        let l = b.length * f
        return (
            base,
            CGPoint(x: base.x + d.x * l * 0.5, y: base.y + d.y * l * 0.5 - 10 * f),
            CGPoint(x: base.x + d.x * l, y: base.y + d.y * l - 6 * f)
        )
    }

    static func quad(_ p: (base: CGPoint, control: CGPoint, end: CGPoint), _ u: Double) -> CGPoint {
        let v = 1 - u
        return CGPoint(
            x: v * v * p.base.x + 2 * v * u * p.control.x + u * u * p.end.x,
            y: v * v * p.base.y + 2 * v * u * p.control.y + u * u * p.end.y
        )
    }

    static func tangent(_ p: (base: CGPoint, control: CGPoint, end: CGPoint), _ u: Double) -> CGPoint {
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
    /// what the camera can see at that moment, spread evenly (low-discrepancy, not random), so the
    /// crowd fills the view instead of piling up in a strip. Early arrivals stand near the tree.
    static let sprites: [Sprite] = {
        let count = Int(milosByAge.last ?? 0)
        let all = (0 ..< count).map { i -> Sprite in
            let spawn = spawnAge(forMilo: i)
            let half = visibleHalfWidth(age: spawn + 0.6)
            let m = spriteScale(age: spawn + 0.3)
            let lo = 46 * m
            let fx = pow(rnd(i, 81), 0.8)
            let fy = rnd(i, 82)
            var side: Double = rnd(i, 83) < 0.5 ? 1 : -1
            var x = side * (lo + (half * 0.9 - lo) * fx)
            if abs(x - userMiloX(age: spawn)) < 50 * m {
                side = -side
                x = side * (lo + (half * 0.9 - lo) * fx)
            }
            let depth = fy
            let ymax = 0.17 * treeHeight(age: spawn + 0.6) / treeShare(age: spawn + 0.6)
            return Sprite(
                index: i,
                x: x,
                ground: 6 + depth * ymax,
                depth: depth,
                size: 42 * m * (0.78 + 0.22 * depth),
                spawns: spawn,
                colorIndex: i % 7,
                activity: Int(rnd(i, 6) * 6)
            )
        }
        return all.sorted { $0.ground < $1.ground }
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

private struct LifetimeRenderer {
    let leaves: [GardenState.Leaf]
    let age: Double
    let time: Double
    let size: CGSize

    typealias L = LifetimeLayout

    private var camera: LifetimeCamera {
        LifetimeCamera(age: age, size: size)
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

    func draw(into context: inout GraphicsContext) {
        let cam = camera
        let dawn = L.clamp(age / 6)
        drawSky(into: &context, dawn: dawn, cam: cam)
        drawHills(into: &context, cam: cam)

        var world = context
        world.translateBy(x: size.width / 2, y: cam.groundY)
        world.scaleBy(x: cam.scale, y: cam.scale)

        drawGround(into: &world)
        drawSmallPlants(into: &world)
        drawVillage(into: &world)
        drawDistantTrees(into: &world)
        drawMilos(into: &world, cam: cam, behindTree: true)

        var tree = world
        let s = CGFloat(L.treeScale(age: age))
        tree.scaleBy(x: s, y: s)
        drawTree(into: &tree, s: Double(s))

        drawMilos(into: &world, cam: cam, behindTree: false)
        drawFloatingLeaves(into: &world, cam: cam)
    }

    // MARK: Sky and land

    private func drawSky(into context: inout GraphicsContext, dawn: Double, cam _: LifetimeCamera) {
        let top = mix(0xE9F1DD, 0xFFE3A8, dawn)
        let bottom = mix(0xFBF6E9, 0xFFF2D6, dawn)
        context.fill(
            Path(CGRect(origin: .zero, size: size)),
            with: .linearGradient(Gradient(colors: [top, bottom]), startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height * 0.85))
        )
        // The sun comes up as the years pass.
        let sunAlpha = L.grow(age, from: 3.5, over: 2.5)
        if sunAlpha > 0 {
            let center = CGPoint(x: size.width * 0.8, y: size.height * (0.3 - 0.12 * sunAlpha))
            let radius = size.width * (0.16 + 0.1 * sunAlpha)
            context.fill(
                Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)),
                with: .radialGradient(
                    Gradient(colors: [color(0xFFF1B8, 0.85 * sunAlpha), color(0xFFF1B8, 0)]),
                    center: center,
                    startRadius: 0,
                    endRadius: radius
                )
            )
        }
    }

    /// Two ranges of soft hills that move less than the foreground as the camera pulls back.
    private func drawHills(into context: inout GraphicsContext, cam: LifetimeCamera) {
        let reveal = L.grow(age, from: 1.5, over: 2)
        for (layer, spec) in [(0, (0xCFE0BC, 0.34, 0.55)), (1, (0xB9D3A3, 0.22, 0.75))] {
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
            context.fill(path, with: .color(color(spec.0, 0.75 * (0.4 + 0.6 * reveal))))
        }
    }

    private func drawGround(into context: inout GraphicsContext) {
        let half = Double(size.width) / Double(camera.scale) / 2 + 40
        let depth = Double(size.height) / Double(camera.scale)
        context.fill(
            Path(CGRect(x: -half, y: 0, width: half * 2, height: depth)),
            with: .linearGradient(
                Gradient(colors: [color(0x9CC27A), color(0x7FA862)]),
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

    // MARK: Small plants, village and distant trees

    private func drawSmallPlants(into context: inout GraphicsContext) {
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

    /// Small huts and garden rows: where the community lives, from Day 100 on.
    private func drawVillage(into context: inout GraphicsContext) {
        let m = L.spriteScale(age: age)
        for i in 0 ..< 10 {
            let appear = L.grow(age, from: 3.9 + 0.16 * Double(i), over: 0.7)
            guard appear > 0 else { continue }
            let side: Double = i.isMultiple(of: 2) ? -1 : 1
            let x = side * (260 + 90 * Double(i / 2) * 1.0 + 60 * L.rnd(i, 21)) * (0.9 + 0.5 * L.clamp(age - 3.5))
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
        }
    }

    /// Younger pea trees around the original, from Day 100: the same tree's offspring.
    private func drawDistantTrees(into context: inout GraphicsContext) {
        let s = L.treeScale(age: age)
        for i in 0 ..< 12 {
            let appear = L.grow(age, from: 4.0 + 0.2 * Double(i), over: 1.0)
            guard appear > 0 else { continue }
            let side: Double = i.isMultiple(of: 2) ? -1 : 1
            let x = side * (230 + 170 * Double(i / 2)) * (0.55 + 0.1 * s) * 0.8
            let height = (70 + 60 * L.rnd(i, 31)) * pow(s, 0.8) * appear
            let top = CGPoint(x: x + 8 * side, y: -height)
            var trunk = Path()
            trunk.move(to: CGPoint(x: x, y: 0))
            trunk.addQuadCurve(to: top, control: CGPoint(x: x - 14 * side, y: -height * 0.5))
            context.stroke(trunk, with: .color(color(0x4F7A33)), style: StrokeStyle(lineWidth: max(2, height * 0.05), lineCap: .round))
            for k in 0 ..< 5 {
                let angle = Double(k) * 1.25 + L.rnd(i, 32 + k) * 0.5
                let r = height * (0.2 + 0.05 * L.rnd(i, 40 + k))
                let c = CGPoint(x: top.x + cos(angle) * r * 0.9, y: top.y + sin(angle) * r * 0.6)
                context.fill(
                    Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r * 0.8, width: r * 2, height: r * 1.6)),
                    with: .color(GardenPalette.leaves[(i + k) % 4].color.opacity(0.9))
                )
            }
        }
    }

    // MARK: The tree

    private func drawTree(into context: inout GraphicsContext, s: Double) {
        let sway = time == 0 ? 0 : sin(time * 0.9) * 0.4
        // The original stem, the same curve the person watched grow.
        var stem = Path()
        stem.move(to: .zero)
        let p1 = L.stemPoint(0.33), p2 = L.stemPoint(0.66), p3 = L.stemPoint(1)
        let q1 = CGPoint(x: GardenPlant.p1.x - GardenView.root.x, y: GardenPlant.p1.y - GardenView.root.y)
        let q2 = CGPoint(x: GardenPlant.p2.x - GardenView.root.x, y: GardenPlant.p2.y - GardenView.root.y)
        _ = (p1, p2)
        stem.addCurve(to: p3, control1: q1, control2: q2)
        // The trunk thickens with age but stays the same line.
        let width = 4 + 2.6 * L.clamp(age / 2)
        context.stroke(stem, with: .color(GardenPalette.stem.color), style: StrokeStyle(lineWidth: width, lineCap: .round))

        // Canopy behind the leaves: soft clusters at each branch end, filling in over the years.
        let canopy = L.grow(age, from: 2.0, over: 2.5)
        for b in L.branches {
            let f = L.grow(age, from: b.starts, over: 1.4)
            guard f > 0 else { continue }
            let curve = L.branchCurve(b, growth: f)
            if canopy > 0 {
                let r = (16 + 10 * L.rnd(b.index, 51)) * canopy * f
                context.fill(
                    Path(ellipseIn: CGRect(x: curve.end.x - r + sway, y: curve.end.y - r * 0.8, width: r * 2, height: r * 1.6)),
                    with: .color(GardenPalette.leaves[b.index % 4].color.opacity(0.92))
                )
            }
        }

        for b in L.branches {
            let f = L.grow(age, from: b.starts, over: 1.4)
            guard f > 0 else { continue }
            let curve = L.branchCurve(b, growth: f)
            var path = Path()
            path.move(to: curve.base)
            path.addQuadCurve(to: curve.end, control: curve.control)
            context.stroke(
                path,
                with: .color(GardenPalette.stem.color),
                style: StrokeStyle(lineWidth: (2.4 - 1.2 * b.t) * (0.5 + 0.5 * f), lineCap: .round)
            )
            // Leaves along the branch, alternating sides, each at a fixed place on it.
            for m in 0 ..< 6 {
                let u = 0.3 + 0.14 * Double(m)
                let grown = L.grow(f, from: 0.12 + 0.1 * Double(m), over: 0.5)
                guard grown > 0 else { continue }
                let at = L.quad(curve, min(1, u))
                let t = L.tangent(curve, min(1, u))
                let side: Double = m.isMultiple(of: 2) ? 1 : -1
                let turn = (52 + 14 * L.rnd(b.index * 6 + m, 52)) * .pi / 180 * side
                let dir = CGPoint(x: t.x * cos(turn) - t.y * sin(turn), y: t.x * sin(turn) + t.y * cos(turn))
                let len = (11 + 6 * L.rnd(b.index * 6 + m, 53)) * grown
                fillLeaf(&context, base: CGPoint(x: at.x + sway * u, y: at.y), dir: dir, length: len, width: len * 0.5, tone: b.index + m)
            }
            // A leaf at the tip carries the branch on.
            let tip = L.tangent(curve, 1)
            fillLeaf(&context, base: curve.end, dir: tip, length: 12 * f, width: 6 * f, tone: b.index)
        }

        // The leaves the person's interests grew: same slots, same geometry, always there.
        for leaf in leaves {
            let g = LeafGeometry(leaf: leaf, crowd: leaves.count)
            var blade = Path()
            let a = g.attach
            func pt(_ along: CGFloat, _ across: CGFloat) -> CGPoint {
                CGPoint(
                    x: a.x - GardenView.root.x + g.direction.x * along + g.direction.y * across,
                    y: a.y - GardenView.root.y + g.direction.y * along - g.direction.x * across
                )
            }
            let origin = CGPoint(x: a.x - GardenView.root.x, y: a.y - GardenView.root.y)
            blade.move(to: origin)
            blade.addQuadCurve(to: pt(g.length, 0), control: pt(g.length * 0.45, g.width))
            blade.addQuadCurve(to: origin, control: pt(g.length * 0.45, -g.width))
            context.fill(blade, with: .color(GardenPalette.leaves[abs(leaf.tone) % 4].color))
            context.stroke(blade, with: .color(GardenPalette.stem.color), lineWidth: 0.9)
            var vein = Path()
            vein.move(to: pt(3, 0))
            vein.addLine(to: pt(g.length * 0.78, 0))
            context.stroke(vein, with: .color(leaf.accent.color.color), style: StrokeStyle(lineWidth: 1.2, lineCap: .round))
            var twig = Path()
            twig.move(to: CGPoint(x: g.base.x - GardenView.root.x, y: g.base.y - GardenView.root.y))
            twig.addLine(to: origin)
            context.stroke(twig, with: .color(GardenPalette.stem.color), style: StrokeStyle(lineWidth: 1.4, lineCap: .round))
        }

        // Pods from Day 10: they unfold and hang below their branches.
        for b in L.branches where b.index >= 2 && L.rnd(b.index, 61) > 0.25 {
            let grown = L.grow(age, from: 2.0 + 0.1 * Double(b.index), over: 1.2)
            guard grown > 0 else { continue }
            let curve = L.branchCurve(b, growth: L.grow(age, from: b.starts, over: 1.4))
            let at = L.quad(curve, 0.62)
            fillPod(
                &context,
                at: CGPoint(x: at.x, y: at.y + 2),
                size: 15 * grown,
                swing: time == 0 ? 0 : sin(time * 1.4 + Double(b.index)) * 0.08
            )
        }

        // Treehouses from Day 100.
        for j in [4, 7, 10] {
            let b = L.branches[j]
            let appear = L.grow(age, from: 4.2 + 0.2 * Double(j / 4), over: 0.8)
            guard appear > 0 else { continue }
            let curve = L.branchCurve(b, growth: L.grow(age, from: b.starts, over: 1.4))
            let at = L.quad(curve, 0.5)
            let w = 20 * appear, h = 14 * appear
            context.fill(Path(CGRect(x: at.x - w / 2, y: at.y - h, width: w, height: h)), with: .color(color(0xE9D3A7)))
            var roof = Path()
            roof.move(to: CGPoint(x: at.x - w * 0.62, y: at.y - h))
            roof.addLine(to: CGPoint(x: at.x, y: at.y - h * 1.65))
            roof.addLine(to: CGPoint(x: at.x + w * 0.62, y: at.y - h))
            roof.closeSubpath()
            context.fill(roof, with: .color(color(0xC27C52)))
            context.fill(
                Path(ellipseIn: CGRect(x: at.x - 2.4 * appear, y: at.y - h * 0.62, width: 4.8 * appear, height: 4.8 * appear)),
                with: .color(color(0x6E5139))
            )
        }
        _ = s
    }

    private func fillLeaf(_ context: inout GraphicsContext, base: CGPoint, dir: CGPoint, length: Double, width: Double, tone: Int) {
        guard length > 0.2 else { return }
        func pt(_ along: Double, _ across: Double) -> CGPoint {
            CGPoint(x: base.x + dir.x * along + dir.y * across, y: base.y + dir.y * along - dir.x * across)
        }
        var path = Path()
        path.move(to: base)
        path.addQuadCurve(to: pt(length, 0), control: pt(length * 0.45, width))
        path.addQuadCurve(to: base, control: pt(length * 0.45, -width))
        context.fill(path, with: .color(GardenPalette.leaves[abs(tone) % 4].color))
    }

    private func fillPod(_ context: inout GraphicsContext, at: CGPoint, size: Double, swing: Double) {
        var pod = context
        pod.translateBy(x: at.x, y: at.y)
        pod.rotate(by: .radians(0.5 + swing))
        let w = size * 1.9, h = size * 0.8
        var path = Path()
        path.move(to: CGPoint(x: 0, y: 0))
        path.addCurve(
            to: CGPoint(x: w, y: h * 0.1),
            control1: CGPoint(x: w * 0.25, y: -h * 0.4),
            control2: CGPoint(x: w * 0.75, y: -h * 0.4)
        )
        path.addCurve(to: CGPoint(x: 0, y: 0), control1: CGPoint(x: w * 0.85, y: h * 1.2), control2: CGPoint(x: w * 0.2, y: h * 1.1))
        pod.fill(path, with: .color(GardenPalette.pod.color))
        pod.stroke(path, with: .color(GardenPalette.podShade.color), lineWidth: 0.9)
        for i in 0 ..< 3 where size > 5 {
            let r = size * 0.19
            pod.fill(
                Path(ellipseIn: CGRect(x: w * (0.25 + 0.25 * Double(i)) - r, y: h * 0.1 - r, width: r * 2, height: r * 2)),
                with: .color(GardenPalette.leaves[2].color)
            )
        }
    }

    // MARK: Milos

    private static let miloColors: [Int] = [0x9CCB5E, 0x9CCB5E, 0x9CCB5E, 0xF2A98A, 0xBFA6E0, 0xEFD472, 0x8EC3E0]

    private func drawMilos(into context: inout GraphicsContext, cam: LifetimeCamera, behindTree: Bool) {
        let m = L.spriteScale(age: age)
        let pxPerUnit = Double(cam.scale)
        // Milos in the back half of the ground stand behind the tree, the rest in front of it.
        let midGround = 6 + 0.065 * L.treeHeight(age: age) / L.treeShare(age: age)
        if behindTree {
            for sprite in L.sprites where sprite.spawns <= age && sprite.ground < midGround {
                drawSprite(&context, sprite, m: m, px: pxPerUnit)
            }
        } else {
            // Friends perched on the branches, then the front row.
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
                    size: 0,
                    spawns: 0,
                    colorIndex: b.index % 7,
                    activity: 4
                )
                drawSprite(&context, sprite, m: m * 0.62 * appear, px: pxPerUnit, atY: at.y * s, perched: true)
            }
            for sprite in L.sprites where sprite.spawns <= age && sprite.ground >= midGround {
                drawSprite(&context, sprite, m: m, px: pxPerUnit)
            }
        }
    }

    private func drawSprite(
        _ context: inout GraphicsContext,
        _ sprite: L.Sprite,
        m: Double,
        px: Double,
        atY: Double? = nil,
        perched: Bool = false
    ) {
        let appear = perched || sprite.spawns <= 0 ? 1 : L.grow(age, from: sprite.spawns - 0.2, over: 0.5)
        guard appear > 0 else { return }
        let size = (perched ? 54 * m : sprite.size) * appear
        let screenSize = size * px
        guard screenSize > 1.5 else { return }
        let phase = time * 3 + Double(sprite.index)
        var bob = 0.0
        if time != 0 {
            switch sprite.activity {
            case 1: bob = -abs(sin(phase)) * size * 0.18
            case 2: bob = -abs(sin(phase * 0.9)) * size * 0.06
            default: bob = sin(phase * 0.6) * size * 0.015
            }
        }
        let x = sprite.x
        let ground = atY ?? sprite.ground
        let seated = sprite.activity == 4
        let h = size * (seated ? 0.86 : 0.96), w = size * 0.9
        let cx = x, bottom = ground + bob
        let body = Path(ellipseIn: CGRect(x: cx - w / 2, y: bottom - h, width: w, height: h))
        let fill = color(Self.miloColors[sprite.colorIndex])
        context.fill(body, with: .color(fill))
        // Eyes, at any size: they are what makes it a Milo.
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
        // Outline, a smile, and the little sprout on top.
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
        fillLeaf(
            &context,
            base: CGPoint(x: cx + w * 0.12, y: bottom - h - size * 0.2),
            dir: CGPoint(x: 0.8, y: -0.6),
            length: size * 0.2,
            width: size * 0.08,
            tone: 1
        )
        guard screenSize > 16 else { return }
        // Little things they are doing: lifting, reading, waving.
        switch sprite.activity {
        case 2:
            let lift = sin(phase * 0.9) * size * 0.08
            var bar = Path()
            bar.move(to: CGPoint(x: cx - w * 0.38, y: bottom - h * 1.04 + lift))
            bar.addLine(to: CGPoint(x: cx + w * 0.38, y: bottom - h * 1.04 + lift))
            context.stroke(bar, with: .color(GardenPalette.ink.color), style: StrokeStyle(lineWidth: size * 0.05, lineCap: .round))
            for side in [-1.0, 1.0] {
                context.fill(
                    Path(ellipseIn: CGRect(
                        x: cx + side * w * 0.38 - size * 0.06,
                        y: bottom - h * 1.04 + lift - size * 0.06,
                        width: size * 0.12,
                        height: size * 0.12
                    )),
                    with: .color(GardenPalette.ink.color)
                )
            }
        case 3:
            context.fill(
                Path(roundedRect: CGRect(x: cx - w * 0.22, y: bottom - h * 0.3, width: w * 0.44, height: h * 0.24), cornerRadius: 1),
                with: .color(color(0xD9634C))
            )
            context.fill(Path(CGRect(x: cx - 0.5, y: bottom - h * 0.3, width: 1, height: h * 0.24)), with: .color(color(0xFBF6E9)))
        case 5:
            var arm = Path()
            let a = time == 0 ? 0.3 : sin(phase * 1.6) * 0.4
            arm.move(to: CGPoint(x: cx + w * 0.46, y: bottom - h * 0.45))
            arm.addQuadCurve(
                to: CGPoint(x: cx + w * (0.7 + a * 0.15), y: bottom - h * 0.85),
                control: CGPoint(x: cx + w * 0.7, y: bottom - h * 0.55)
            )
            context.stroke(arm, with: .color(fill), style: StrokeStyle(lineWidth: size * 0.09, lineCap: .round))
        default:
            break
        }
    }

    // MARK: Floating leaves

    private func drawFloatingLeaves(into context: inout GraphicsContext, cam: LifetimeCamera) {
        let reveal = L.grow(age, from: 4.2, over: 1.5)
        guard reveal > 0, time != 0 else { return }
        let width = Double(size.width) / Double(cam.scale)
        let height = Double(size.height) / Double(cam.scale)
        for i in 0 ..< 18 {
            let speed = 0.025 + 0.03 * L.rnd(i, 71)
            let progress = (time * speed + L.rnd(i, 72)).truncatingRemainder(dividingBy: 1)
            let x = (progress * 1.2 - 0.6) * width + sin(time + Double(i)) * 24
            let y = -height * (0.8 - 0.8 * ((progress * 3 + L.rnd(i, 73)).truncatingRemainder(dividingBy: 1)))
            let spin = time * 1.3 + Double(i)
            let len = 9 * L.spriteScale(age: age) * reveal
            fillLeaf(&context, base: CGPoint(x: x, y: y), dir: CGPoint(x: cos(spin), y: sin(spin)), length: len, width: len * 0.45, tone: i)
        }
    }
}
