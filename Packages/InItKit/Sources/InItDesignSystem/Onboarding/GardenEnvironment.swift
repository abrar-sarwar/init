import SwiftUI

/// The living world behind onboarding: sky, hills, trees, drifting light and falling leaves.
///
/// Three layers, so that most of it never redraws:
/// - `GardenBackdrop` is drawn once per mood (an `Equatable` view with no clock) and holds the sky,
///   distant hills, background trees, flowers and mushrooms.
/// - `GardenAmbient` is the only animated layer: a handful of clouds, fireflies and leaves and some
///   swaying grass, at a low frame rate, paused when the screen is inactive or Reduce Motion is on.
/// - The plant, Milo and the other characters are drawn by their own views on top.
///
/// `mood` (0...1) is how far through onboarding the person is: the light warms and the hills fill
/// in as it rises. It is quantised so a change redraws the backdrop a few times, not every frame.
public struct OnboardingGardenScene: View {
    public var mood: Double
    public var horizon: CGFloat
    /// Where the ground really is, in points from the top of the screen, when something else (the
    /// garden band) decides it. Takes the place of `horizon`.
    public var horizonY: CGFloat?

    @Environment(\.colorScheme) private var scheme
    @Environment(\.reducedMotionEnabled) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    /// - Parameters:
    ///   - mood: progress through onboarding, 0 at the welcome, 1 at the finale.
    ///   - horizon: where the ground meets the hills, as a fraction of the height.
    public init(mood: Double = 0, horizon: CGFloat = 0.34, horizonY: CGFloat? = nil) {
        self.mood = mood
        self.horizon = horizon
        self.horizonY = horizonY
    }

    public var body: some View {
        GeometryReader { proxy in
            // The ground line follows the real garden, quantised to whole points so the cached
            // backdrop only redraws when it truly moves.
            let h = horizonY
                .map { ($0 / max(1, proxy.size.height + proxy.safeAreaInsets.top + proxy.safeAreaInsets.bottom)).rounded(toPlaces: 3) } ??
                horizon
            ZStack {
                GardenBackdrop(step: GardenBackdrop.quantise(mood), horizon: h, isDark: scheme == .dark)
                    .equatable()
                GardenAmbient(isDark: scheme == .dark, horizon: h, isPaused: reduceMotion || scenePhase != .active)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - Palette

/// Colours of the environment. A richer reading of the Matcha greens, not the UI surface colours:
/// scenery has its own depth ramp so far things are bluer and darker, near things warmer.
struct GardenLook: Equatable {
    var skyTop: Color, skyMid: Color, skyGlow: Color
    var hillFar: Color, hillMid: Color, hillNear: Color
    var treeFar: Color, treeNear: Color
    var light: Color

    static func make(isDark: Bool, step: Int) -> GardenLook {
        // Warmth rises with progress (0...4): the glow moves from cool moonlit to golden.
        let t = Double(step) / 4
        if isDark {
            return GardenLook(
                skyTop: Color(red: 0.045, green: 0.075, blue: 0.065),
                skyMid: Color(red: 0.075 + 0.04 * t, green: 0.13 + 0.03 * t, blue: 0.10),
                skyGlow: Color(red: 0.20 + 0.20 * t, green: 0.33 + 0.10 * t, blue: 0.20 - 0.02 * t),
                hillFar: Color(red: 0.095, green: 0.19, blue: 0.15),
                hillMid: Color(red: 0.115, green: 0.235, blue: 0.16),
                hillNear: Color(red: 0.10, green: 0.20, blue: 0.13),
                treeFar: Color(red: 0.08, green: 0.17, blue: 0.13),
                treeNear: Color(red: 0.11, green: 0.24, blue: 0.15),
                light: Color(red: 0.93, green: 0.97 - 0.05 * t, blue: 0.62 - 0.12 * t)
            )
        }
        return GardenLook(
            skyTop: Color(red: 0.74, green: 0.88, blue: 0.84),
            skyMid: Color(red: 0.86, green: 0.94, blue: 0.84),
            skyGlow: Color(red: 0.98, green: 0.96 - 0.04 * t, blue: 0.78 - 0.1 * t),
            hillFar: Color(red: 0.62, green: 0.80, blue: 0.64),
            hillMid: Color(red: 0.50, green: 0.72, blue: 0.50),
            hillNear: Color(red: 0.42, green: 0.64, blue: 0.42),
            treeFar: Color(red: 0.46, green: 0.68, blue: 0.52),
            treeNear: Color(red: 0.32, green: 0.54, blue: 0.36),
            light: Color(red: 1, green: 0.96, blue: 0.72)
        )
    }
}

/// A tiny deterministic generator, so scenery is the same on every launch and every redraw.
struct GardenRandom {
    private var state: UInt64
    init(seed: UInt64) {
        state = seed &* 0x9E3779B97F4A7C15 | 1
    }

    mutating func next() -> Double {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return Double(state % 100_000) / 100_000
    }
}

// MARK: - Static layer

struct GardenBackdrop: View, Equatable {
    var step: Int
    var horizon: CGFloat
    var isDark: Bool

    static func quantise(_ mood: Double) -> Int {
        Int((min(max(mood, 0), 1) * 4).rounded())
    }

    var body: some View {
        Canvas(rendersAsynchronously: false) { context, size in
            let look = GardenLook.make(isDark: isDark, step: step)
            let h = size.height * horizon

            // Sky, with a soft glow low behind the hills.
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(
                Gradient(colors: [look.skyTop, look.skyMid]),
                startPoint: .zero, endPoint: CGPoint(x: 0, y: h)
            ))
            let glowCentre = CGPoint(x: size.width * 0.72, y: h * 0.78)
            context.fill(
                Path(ellipseIn: CGRect(
                    x: glowCentre.x - size.width * 0.7,
                    y: glowCentre.y - h * 0.8,
                    width: size.width * 1.4,
                    height: h * 1.6
                )),
                with: .radialGradient(
                    Gradient(colors: [look.skyGlow.opacity(isDark ? 0.55 : 0.8), look.skyGlow.opacity(0)]),
                    center: glowCentre, startRadius: 0, endRadius: size.width * 0.7
                )
            )
            // A soft moon or sun, quiet rather than a feature.
            let sun = CGRect(x: size.width * 0.74, y: h * 0.52, width: 34, height: 34)
            context.fill(Path(ellipseIn: sun.insetBy(dx: -18, dy: -18)), with: .color(look.light.opacity(isDark ? 0.10 : 0.25)))
            context.fill(Path(ellipseIn: sun), with: .color(look.light.opacity(isDark ? 0.75 : 0.9)))

            // Hills, far to near, each a smooth ridge.
            func ridge(base: CGFloat, amplitude: CGFloat, phase: Double, wavelength: Double, colour: Color) {
                var path = Path()
                path.move(to: CGPoint(x: 0, y: size.height))
                var x: CGFloat = 0
                while x <= size.width + 4 {
                    let a = sin(Double(x) / wavelength + phase) * 0.6 + sin(Double(x) / (wavelength * 0.43) + phase * 1.7) * 0.4
                    path.addLine(to: CGPoint(x: x, y: base - amplitude * CGFloat(a)))
                    x += 4
                }
                path.addLine(to: CGPoint(x: size.width, y: size.height))
                path.closeSubpath()
                context.fill(path, with: .color(colour))
            }
            ridge(base: h - 26, amplitude: 22, phase: 0.6, wavelength: 90, colour: look.hillFar)
            drawTrees(context, size: size, y: h - 22, count: 11, scale: 0.7, colour: look.treeFar, seed: 11)
            ridge(base: h - 4, amplitude: 16, phase: 2.1, wavelength: 70, colour: look.hillMid)
            drawTrees(context, size: size, y: h - 2, count: 7, scale: 1.0, colour: look.treeNear, seed: 29)
            ridge(base: h + 14, amplitude: 9, phase: 4.0, wavelength: 55, colour: look.hillNear)

            // The meadow carries on all the way down, so the lower half of the screen is still the garden:
            // a darkening ground with grass, flowers and stones scattered through it, quieter further down
            // so the words over it stay easy to read.
            let groundBottom = isDark ? Color(red: 0.055, green: 0.1, blue: 0.07) : Color(red: 0.86, green: 0.92, blue: 0.82)
            context.fill(
                Path(CGRect(x: 0, y: h + 10, width: size.width, height: size.height - h - 10)),
                with: .linearGradient(
                    Gradient(colors: [look.hillNear, groundBottom]),
                    startPoint: CGPoint(x: 0, y: h + 10), endPoint: CGPoint(x: 0, y: size.height)
                )
            )
            drawFlowersAndMushrooms(context, size: size, y: h + 20, isDark: isDark)
            drawMeadow(context, size: size, from: h + 70, isDark: isDark)
        }
    }

    private func drawTrees(_ context: GraphicsContext, size: CGSize, y: CGFloat, count: Int, scale: CGFloat, colour: Color, seed: UInt64) {
        var random = GardenRandom(seed: seed)
        for i in 0 ..< count {
            let x = (CGFloat(i) + CGFloat(random.next()) * 0.8) / CGFloat(count) * size.width
            let height = (26 + CGFloat(random.next()) * 22) * scale
            let width = height * 0.62
            // Trunk, then a rounded crown of three overlapping blobs.
            context.fill(Path(CGRect(x: x - 1.5, y: y - height * 0.3, width: 3, height: height * 0.35)), with: .color(colour.opacity(0.9)))
            for (dx, dy, r) in [(-0.22, 0.55, 0.34), (0.22, 0.6, 0.32), (0.0, 0.85, 0.40)] as [(CGFloat, CGFloat, CGFloat)] {
                let crown = CGRect(
                    x: x + dx * width - r * width / 2 * 1.6,
                    y: y - dy * height - r * height / 2,
                    width: r * width * 1.6,
                    height: r * height
                )
                context.fill(Path(ellipseIn: crown), with: .color(colour))
            }
        }
    }

    /// Grass tufts, small flowers and pebbles through the lower meadow, fading toward the bottom.
    private func drawMeadow(_ context: GraphicsContext, size: CGSize, from top: CGFloat, isDark: Bool) {
        var random = GardenRandom(seed: 131)
        let grass = isDark ? Color(red: 0.14, green: 0.3, blue: 0.18) : Color(red: 0.4, green: 0.62, blue: 0.4)
        let petals: [Color] = [
            Color(red: 0.96, green: 0.84, blue: 0.5),
            Color(red: 0.92, green: 0.62, blue: 0.72),
            Color(red: 0.86, green: 0.9, blue: 1)
        ]
        let depth = max(1, size.height - top)
        for i in 0 ..< 46 {
            let x = CGFloat(random.next()) * size.width
            let along = CGFloat(random.next())
            let y = top + along * depth
            // Fainter the further down: the bottom is where the words and buttons sit.
            let fade = Double(1 - along) * (isDark ? 0.55 : 0.7) + 0.08
            let scale = 0.8 + 0.6 * CGFloat(random.next())
            switch i % 6 {
            case 0:
                context.fill(
                    Path(ellipseIn: CGRect(x: x - 3 * scale, y: y - 1.5 * scale, width: 6 * scale, height: 3.4 * scale)),
                    with: .color(Color(white: isDark ? 0.35 : 0.7).opacity(fade))
                )
            case 1:
                context.fill(
                    Path(ellipseIn: CGRect(x: x - 2.6, y: y - 2.6, width: 5.2, height: 5.2)),
                    with: .color(petals[i % 3].opacity(fade))
                )
            default:
                for blade in -1 ... 1 {
                    var p = Path()
                    p.move(to: CGPoint(x: x + CGFloat(blade) * 2.5, y: y))
                    p.addQuadCurve(
                        to: CGPoint(x: x + CGFloat(blade) * 5 * scale, y: y - 9 * scale),
                        control: CGPoint(x: x + CGFloat(blade) * 1.5, y: y - 5 * scale)
                    )
                    context.stroke(p, with: .color(grass.opacity(fade)), style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
                }
            }
        }
    }

    private func drawFlowersAndMushrooms(_ context: GraphicsContext, size: CGSize, y: CGFloat, isDark: Bool) {
        var random = GardenRandom(seed: 77)
        let petals: [Color] = isDark
            ? [Color(red: 0.96, green: 0.84, blue: 0.5), Color(red: 0.92, green: 0.62, blue: 0.7), Color(red: 0.86, green: 0.9, blue: 1)]
            : [Color(red: 0.98, green: 0.7, blue: 0.4), Color(red: 0.95, green: 0.5, blue: 0.62), Color(red: 0.7, green: 0.78, blue: 0.98)]
        for i in 0 ..< 14 {
            let x = CGFloat(random.next()) * size.width
            let yy = y + CGFloat(random.next()) * 12
            let isMushroom = i % 5 == 0
            if isMushroom {
                context.fill(Path(CGRect(x: x - 1.5, y: yy, width: 3, height: 6)), with: .color(Color(red: 0.93, green: 0.9, blue: 0.82)))
                context.fill(
                    Path(ellipseIn: CGRect(x: x - 6, y: yy - 4, width: 12, height: 8)),
                    with: .color(Color(red: 0.8, green: 0.36, blue: 0.3))
                )
                context.fill(Path(ellipseIn: CGRect(x: x - 2, y: yy - 2.5, width: 2.4, height: 2.4)), with: .color(.white.opacity(0.85)))
            } else {
                context.fill(Path(CGRect(x: x - 0.5, y: yy, width: 1, height: 7)), with: .color(Color(red: 0.2, green: 0.45, blue: 0.25)))
                let petal = petals[i % petals.count]
                context.fill(Path(ellipseIn: CGRect(x: x - 3.5, y: yy - 3.5, width: 7, height: 7)), with: .color(petal))
                context.fill(
                    Path(ellipseIn: CGRect(x: x - 1.2, y: yy - 1.2, width: 2.4, height: 2.4)),
                    with: .color(Color(red: 0.98, green: 0.86, blue: 0.4))
                )
            }
        }
    }
}

// MARK: - Ambient layer

struct GardenAmbient: View {
    var isDark: Bool
    var horizon: CGFloat
    var isPaused: Bool

    private static let fireflyCount = 12
    private static let cloudCount = 3
    private static let leafCount = 4
    private static let bladeCount = 26

    var body: some View {
        // 15 updates a second is plenty for slow ambient drift and keeps the plant and Milo, which
        // animate on their own, from competing with it.
        TimelineView(.animation(minimumInterval: 1.0 / 15.0, paused: isPaused)) { context in
            Canvas { gc, size in
                draw(gc, size: size, time: isPaused ? 0 : context.date.timeIntervalSinceReferenceDate)
            }
        }
    }

    private func draw(_ gc: GraphicsContext, size: CGSize, time t: Double) {
        let h = size.height * horizon

        // Clouds: broad, faint, very slow.
        var cloudRandom = GardenRandom(seed: 5)
        for i in 0 ..< Self.cloudCount {
            let speed = 3.0 + Double(i)
            let span = Double(size.width) + 220
            let x = (cloudRandom.next() * span + t * speed).truncatingRemainder(dividingBy: span) - 110
            let y = h * (0.30 + 0.18 * cloudRandom.next())
            let w = 90 + 50 * cloudRandom.next()
            let tint = isDark ? Color(red: 0.6, green: 0.75, blue: 0.65).opacity(0.10) : Color.white.opacity(0.65)
            for (dx, dy, r) in [(0.0, 0.0, 1.0), (0.3, -0.12, 0.7), (-0.3, -0.06, 0.6)] {
                gc.fill(
                    Path(ellipseIn: CGRect(x: x + dx * w - r * w / 2, y: y + dy * w * 0.4, width: r * w, height: r * w * 0.38)),
                    with: .color(tint)
                )
            }
        }

        // Fireflies: a few warm points that wander and pulse.
        var flyRandom = GardenRandom(seed: 41)
        let glow = isDark ? Color(red: 0.93, green: 0.97, blue: 0.6) : Color(red: 1, green: 0.85, blue: 0.4)
        for _ in 0 ..< Self.fireflyCount {
            let bx = flyRandom.next() * Double(size.width)
            let by = h * 0.45 + (size.height - h * 0.45) * flyRandom.next()
            let ph = flyRandom.next() * 6.28
            let x = bx + sin(t * 0.35 + ph) * 18
            let y = by + cos(t * 0.27 + ph * 1.3) * 12
            let pulse = 0.35 + 0.65 * max(0, sin(t * 0.9 + ph))
            gc.fill(Path(ellipseIn: CGRect(x: x - 6, y: y - 6, width: 12, height: 12)), with: .color(glow.opacity(0.10 * pulse)))
            gc.fill(
                Path(ellipseIn: CGRect(x: x - 1.6, y: y - 1.6, width: 3.2, height: 3.2)),
                with: .color(glow.opacity(0.35 + 0.6 * pulse))
            )
        }

        // Leaves: a few, falling slowly and turning.
        var leafRandom = GardenRandom(seed: 63)
        for _ in 0 ..< Self.leafCount {
            let period = 16 + 8 * leafRandom.next()
            let offset = leafRandom.next() * period
            let phase = ((t + offset).truncatingRemainder(dividingBy: period)) / period
            let x = leafRandom.next() * Double(size.width) + sin(phase * 9) * 24
            let y = -10 + phase * (Double(size.height) * horizon + 20)
            var leaf = gc
            leaf.translateBy(x: x, y: y)
            leaf.rotate(by: .radians(sin(phase * 7) * 0.9 + phase * 2))
            let shape = Path(ellipseIn: CGRect(x: -5, y: -2.4, width: 10, height: 4.8))
            leaf.fill(shape, with: .color(Color(red: 0.55, green: 0.78, blue: 0.4).opacity(isDark ? 0.55 : 0.8)))
        }

        // Foreground grass at the very bottom edge, swaying with the wind.
        var grassRandom = GardenRandom(seed: 91)
        let ground = size.height * horizon + 30
        let blade = isDark ? Color(red: 0.12, green: 0.27, blue: 0.16) : Color(red: 0.30, green: 0.52, blue: 0.30)
        for i in 0 ..< Self.bladeCount {
            let x = (Double(i) + grassRandom.next()) / Double(Self.bladeCount) * Double(size.width)
            let height = 14 + 16 * grassRandom.next()
            let sway = sin(t * 0.8 + x * 0.02) * 4
            var p = Path()
            p.move(to: CGPoint(x: x - 2, y: ground))
            p.addQuadCurve(to: CGPoint(x: x + sway, y: ground - height), control: CGPoint(x: x + sway * 0.3, y: ground - height * 0.5))
            p.addQuadCurve(to: CGPoint(x: x + 2, y: ground), control: CGPoint(x: x + sway * 0.3 + 2, y: ground - height * 0.5))
            gc.fill(p, with: .color(blade))
        }
    }
}

private extension CGFloat {
    func rounded(toPlaces places: Int) -> CGFloat {
        let factor = CGFloat(pow(10.0, Double(places)))
        return (self * factor).rounded() / factor
    }
}
