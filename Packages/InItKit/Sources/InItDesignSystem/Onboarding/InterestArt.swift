import SwiftUI

/// The illustrated icon for each thing people want to grow.
///
/// One system across the set, designed for the dark Matcha background (and fine on light):
/// soft rounded silhouettes, a light-to-deep gradient on every form for gentle depth, edges drawn as
/// a darker tone of the form itself (never a black outline), a warm palette of coral, amber, cream,
/// mint, lavender and sky, and a soft shadow underneath. Each reacts its own way when picked
/// (`phase` runs 0 → 1 over the reaction): a dumbbell tilts, books fan open, notes float up, steam
/// rises. Under Reduce Motion the caller leaves `phase` at 0.
///
/// Keys are the interest's raw name (`GoalCategory.rawValue`), so the design system needs nothing from
/// the domain module. Interests no longer offered in onboarding keep their earlier drawings.
public struct InterestArt: View {
    public let key: String
    public let phase: Double
    public let size: CGFloat

    public init(_ key: String, phase: Double = 0, size: CGFloat = 64) {
        self.key = key
        self.phase = phase
        self.size = size
    }

    /// Every key with its own drawing, in the order the interest screen shows them.
    public static let keys = LegacyInterestArt.keys

    /// The keys drawn in the current system.
    public static let currentKeys: Set<String> = [
        "fitness", "reading", "education", "music", "creative", "hobby", "personalProjects", "sports",
        "wellness", "sleep", "relationships", "habitReduction",
    ]

    public var body: some View {
        if Self.currentKeys.contains(key) {
            ZStack {
                // A soft shadow so each icon sits on something.
                Ellipse().fill(Color.black.opacity(0.22)).frame(width: 40, height: 7).blur(radius: 2.5).offset(y: 27)
                drawing
            }
            .frame(width: 64, height: 64)
            .scaleEffect(size / 64)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
        } else {
            LegacyInterestArt(key, phase: phase, size: size)
        }
    }

    private var bump: CGFloat {
        CGFloat(sin(min(1, max(0, phase)) * .pi))
    }

    @ViewBuilder private var drawing: some View {
        switch key {
        case "fitness": IconFitness(bump: bump)
        case "reading": IconReading(bump: bump)
        case "education": IconStudying(bump: bump)
        case "music": IconMusic(bump: bump)
        case "creative": IconCreative(bump: bump)
        case "hobby": IconCooking(bump: bump)
        case "personalProjects": IconIdea(bump: bump)
        case "sports": IconSports(bump: bump)
        case "wellness": IconWellness(bump: bump)
        case "sleep": IconSleep(bump: bump)
        case "relationships": IconRelationships(bump: bump)
        default: IconHabits(bump: bump)
        }
    }
}

// MARK: - Shared system

/// A form's three tones: lit, body and shade.
private struct Tone {
    let light: Color, base: Color, deep: Color

    init(_ light: UInt32, _ base: UInt32, _ deep: UInt32) {
        self.light = ColorValue(hex: light).color
        self.base = ColorValue(hex: base).color
        self.deep = ColorValue(hex: deep).color
    }

    static let coral = Tone(0xFF9A82, 0xF2735B, 0xC8503F)
    static let amber = Tone(0xFFD58A, 0xF4B24E, 0xCC8A2B)
    static let cream = Tone(0xFFF6E2, 0xF3E3BF, 0xCDB98E)
    static let mint = Tone(0xA9E9C8, 0x6FCFA0, 0x3F9F74)
    static let leaf = Tone(0xB7E58A, 0x86CC5E, 0x5A9B3C)
    static let lavender = Tone(0xD2C6FA, 0xA996EE, 0x7C69C4)
    static let sky = Tone(0xA9D8FA, 0x74B8EE, 0x4C8DC4)
    static let wood = Tone(0xE6B982, 0xC98F58, 0x9A6639)
    static let terracotta = Tone(0xE79A74, 0xCB7650, 0x9D5334)
    static let steel = Tone(0xE5ECEF, 0xB9C6CC, 0x8797A0)
    static let orange = Tone(0xFFB070, 0xF4863A, 0xC25F1C)
    static let blossom = Tone(0xFFCFE0, 0xF59BBE, 0xC8628F)
}

private extension Shape {
    /// A soft, lit form: gradient from the lit corner to the shade, a hairline edge in the form's own
    /// deep tone, and a small highlight along the top.
    func soft(_ tone: Tone) -> some View {
        fill(LinearGradient(colors: [tone.light, tone.base, tone.deep], startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay(stroke(tone.deep.opacity(0.55), lineWidth: 0.9))
    }
}

private func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
    CGPoint(x: x, y: y)
}

private struct Stroke: Shape {
    var points: [CGPoint]
    var curved = false
    func path(in _: CGRect) -> Path {
        var path = Path()
        guard let first = points.first else { return path }
        path.move(to: first)
        if curved, points.count == 3 {
            path.addQuadCurve(to: points[2], control: points[1])
        } else {
            points.dropFirst().forEach { path.addLine(to: $0) }
        }
        return path
    }
}

/// A full circle with a smaller, offset circle taken out of it.
private struct Crescent: Shape {
    func path(in rect: CGRect) -> Path {
        let d = rect.width
        let moon = Path(ellipseIn: CGRect(x: 0, y: 0, width: d, height: d))
        let bite = Path(ellipseIn: CGRect(x: d * 0.32, y: -d * 0.08, width: d * 0.8, height: d * 0.8))
        return moon.subtracting(bite)
    }
}

private struct Star: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let c = CGPoint(x: rect.midX, y: rect.midY), r = rect.width / 2
        for i in 0 ..< 8 {
            let a = Double(i) * .pi / 4
            let rr = i.isMultiple(of: 2) ? r : r * 0.28
            let q = CGPoint(x: c.x + CGFloat(sin(a)) * rr, y: c.y - CGFloat(cos(a)) * rr)
            i == 0 ? p.move(to: q) : p.addLine(to: q)
        }
        p.closeSubpath()
        return p
    }
}

// MARK: - The set

private struct IconFitness: View {
    let bump: CGFloat
    var body: some View {
        ZStack {
            Capsule().soft(.steel).frame(width: 40, height: 6)
            ForEach([-1.0, 1.0], id: \.self) { side in
                RoundedRectangle(cornerRadius: 4).soft(.coral).frame(width: 10, height: 30).offset(x: side * 14)
                RoundedRectangle(cornerRadius: 3).soft(.coral).frame(width: 7, height: 21).offset(x: side * 22)
            }
            Capsule().fill(Color.white.opacity(0.35)).frame(width: 2, height: 16).offset(x: -17, y: -3)
        }
        .rotationEffect(.degrees(-16 + 24 * bump))
        .offset(y: 2 - 6 * bump)
    }
}

private struct IconReading: View {
    let bump: CGFloat
    var body: some View {
        ZStack {
            // The lower book, with its pages showing on the open side.
            RoundedRectangle(cornerRadius: 4).soft(.mint).frame(width: 46, height: 14).offset(y: 14)
            RoundedRectangle(cornerRadius: 2).fill(Tone.cream.base).frame(width: 40, height: 7).offset(x: 3, y: 14)
            // The upper book, fanning open a little.
            RoundedRectangle(cornerRadius: 4).soft(.amber).frame(width: 42, height: 14).offset(x: -1, y: 0)
                .rotationEffect(.degrees(-6 - 8 * bump))
                .offset(y: -1 - 3 * bump)
            RoundedRectangle(cornerRadius: 2).fill(Tone.cream.base).frame(width: 36, height: 7).offset(x: 3, y: -1)
                .rotationEffect(.degrees(-6 - 8 * bump)).offset(y: -1 - 3 * bump)
            // A ribbon bookmark hanging from the top book.
            Path { p in
                p.move(to: pt(14, 0))
                p.addLine(to: pt(14, 14))
                p.addLine(to: pt(10.5, 11))
                p.addLine(to: pt(7, 14))
                p.addLine(to: pt(7, 0))
                p.closeSubpath()
            }
            .fill(Tone.coral.base).frame(width: 20, height: 16).offset(x: 6, y: -1)
        }
        .offset(y: -3)
    }
}

private struct IconStudying: View {
    let bump: CGFloat
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6).soft(.lavender).frame(width: 36, height: 44).offset(x: -3, y: 2)
            RoundedRectangle(cornerRadius: 3).fill(Tone.cream.light).frame(width: 25, height: 36).offset(x: 2, y: 2)
            ForEach(0 ..< 4, id: \.self) { row in
                Capsule().fill(Tone.lavender.deep.opacity(0.35)).frame(width: 16, height: 2).offset(x: 3, y: CGFloat(row) * 7 - 8)
            }
            ForEach(0 ..< 4, id: \.self) { row in
                Circle().fill(Tone.lavender.deep).frame(width: 3.2, height: 3.2).offset(x: -18, y: CGFloat(row) * 9 - 11)
            }
            // The pencil, writing.
            ZStack {
                RoundedRectangle(cornerRadius: 2).soft(.amber).frame(width: 7, height: 26)
                Path { p in p.move(to: pt(0, 0))
                    p.addLine(to: pt(7, 0))
                    p.addLine(to: pt(3.5, 7))
                    p.closeSubpath()
                }
                .fill(Tone.wood.base).frame(width: 7, height: 7).offset(y: 16)
                RoundedRectangle(cornerRadius: 2).soft(.coral).frame(width: 7, height: 5).offset(y: -15)
            }
            .rotationEffect(.degrees(38 - 10 * bump)).offset(x: 17, y: 8 - 2 * bump)
            Star().fill(Tone.cream.light).frame(width: 11 + 4 * bump, height: 11 + 4 * bump).offset(x: 17, y: -19 - 2 * bump)
        }
    }
}

private struct IconMusic: View {
    let bump: CGFloat
    var body: some View {
        ZStack {
            Circle().trim(from: 0.5, to: 1).stroke(Tone.coral.base, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                .frame(width: 34, height: 34).offset(y: 2)
            ForEach([-1.0, 1.0], id: \.self) { side in
                RoundedRectangle(cornerRadius: 6).soft(.lavender).frame(width: 12, height: 20).offset(x: side * 17, y: 8)
                RoundedRectangle(cornerRadius: 3).fill(Color.white.opacity(0.3)).frame(width: 3, height: 10).offset(x: side * 17 - 2, y: 6)
            }
            Group {
                Circle().soft(.amber).frame(width: 7, height: 7).offset(x: -21, y: -14)
                Capsule().fill(Tone.amber.deep).frame(width: 1.8, height: 11).offset(x: -18, y: -19)
            }
            .offset(y: -8 * bump)
            Group {
                Circle().soft(.cream).frame(width: 6, height: 6).offset(x: 20, y: -18)
                Capsule().fill(Tone.cream.deep).frame(width: 1.6, height: 9).offset(x: 22.5, y: -22)
            }
            .offset(y: -6 * bump)
        }
        .offset(y: 3)
    }
}

/// A paint tray with wells of colour and a brush resting across it, its tip loaded with paint.
private struct IconCreative: View {
    let bump: CGFloat
    var body: some View {
        ZStack {
            // The tray, seen from slightly above.
            RoundedRectangle(cornerRadius: 7).soft(.cream).frame(width: 48, height: 26).offset(y: 10)
            HStack(spacing: 3) {
                ForEach(Array([Tone.coral, Tone.amber, Tone.mint, Tone.sky].enumerated()), id: \.offset) { _, tone in
                    RoundedRectangle(cornerRadius: 3.5)
                        .fill(LinearGradient(colors: [tone.light, tone.base], startPoint: .top, endPoint: .bottom))
                        .overlay(RoundedRectangle(cornerRadius: 3.5).stroke(tone.deep.opacity(0.5), lineWidth: 0.8))
                        .frame(width: 9, height: 14)
                }
            }
            .offset(y: 10)
            // The brush, lifting out of the coral well as it is picked.
            ZStack {
                RoundedRectangle(cornerRadius: 2.5).soft(.wood).frame(width: 6, height: 30)
                Capsule().soft(.steel).frame(width: 7, height: 7).offset(y: 17)
                Capsule().soft(.coral).frame(width: 8, height: 11).offset(y: 24)
            }
            .rotationEffect(.degrees(-38 + 8 * bump))
            .offset(x: 8, y: -14 - 4 * bump)
        }
    }
}

private struct IconCooking: View {
    let bump: CGFloat
    var body: some View {
        ZStack {
            // Steam, curling up and fading.
            ForEach(0 ..< 3, id: \.self) { i in
                Stroke(points: [pt(0, 12), pt(4, 6), pt(0, 0)], curved: true)
                    .stroke(Color.white.opacity(0.55), style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
                    .frame(width: 8, height: 14)
                    .offset(x: CGFloat(i - 1) * 11, y: -20 - 6 * bump * CGFloat(1 + i % 2))
                    .opacity(0.5 + 0.5 * Double(bump))
            }
            ForEach([-1.0, 1.0], id: \.self) { side in
                Capsule().soft(.terracotta).frame(width: 9, height: 5).offset(x: side * 25, y: 3)
            }
            RoundedRectangle(cornerRadius: 9).soft(.terracotta).frame(width: 40, height: 28).offset(y: 5)
            Capsule().fill(Color.white.opacity(0.25)).frame(width: 3, height: 14).offset(x: -13, y: 5)
            Capsule().soft(.cream).frame(width: 42, height: 8).offset(y: -9 - 2 * bump)
            Circle().soft(.amber).frame(width: 6, height: 6).offset(y: -15 - 2 * bump)
        }
        .offset(y: 4)
    }
}

/// A little rocket lifting off: a side project getting off the ground.
private struct IconIdea: View {
    let bump: CGFloat
    var body: some View {
        ZStack {
            // The flame, flaring as it lifts.
            Ellipse().fill(LinearGradient(colors: [Tone.amber.light, Tone.coral.base.opacity(0)], startPoint: .top, endPoint: .bottom))
                .frame(width: 11, height: 16 + 8 * bump).offset(y: 22 + 4 * bump)
            // Fins.
            ForEach([-1.0, 1.0], id: \.self) { side in
                RoundedRectangle(cornerRadius: 3).soft(.coral).frame(width: 9, height: 14)
                    .rotationEffect(.degrees(side * 22)).offset(x: side * 11, y: 12)
            }
            // The body and its nose.
            Capsule().soft(.cream).frame(width: 20, height: 40).offset(y: -2)
            Ellipse().soft(.coral).frame(width: 20, height: 16).offset(y: -16).mask(Capsule().frame(width: 20, height: 40).offset(y: -2))
            // The window.
            Circle().soft(.sky).frame(width: 10, height: 10).offset(y: -1)
            Circle().fill(.white.opacity(0.5)).frame(width: 3, height: 3).offset(x: -2, y: -3)
            Star().fill(Tone.cream.light).frame(width: 7, height: 7).offset(x: 19, y: -18)
            Star().fill(Tone.cream.light.opacity(0.8)).frame(width: 5, height: 5).offset(x: -19, y: -8)
        }
        .offset(y: -6 * bump)
        .rotationEffect(.degrees(8))
    }
}

private struct IconSports: View {
    let bump: CGFloat
    private struct Seams: Shape {
        func path(in rect: CGRect) -> Path {
            var p = Path()
            let r = rect.width / 2, c = CGPoint(x: rect.midX, y: rect.midY)
            p.move(to: CGPoint(x: c.x, y: rect.minY))
            p.addLine(to: CGPoint(x: c.x, y: rect.maxY))
            p.move(to: CGPoint(x: rect.minX, y: c.y))
            p.addLine(to: CGPoint(x: rect.maxX, y: c.y))
            // Each side seam is part of a circle centred outside the ball, meeting its edge near the
            // top and bottom and bowing in toward the middle.
            let radius = r * 1.167, angle = 46.7
            p.move(to: CGPoint(x: c.x - r * 1.3 + radius * cos(-angle * .pi / 180), y: c.y + radius * sin(-angle * .pi / 180)))
            p.addArc(
                center: CGPoint(x: c.x - r * 1.3, y: c.y),
                radius: radius,
                startAngle: .degrees(-angle),
                endAngle: .degrees(angle),
                clockwise: false
            )
            p.move(to: CGPoint(
                x: c.x + r * 1.3 + radius * cos((180 + angle) * .pi / 180),
                y: c.y + radius * sin((180 + angle) * .pi / 180)
            ))
            p.addArc(
                center: CGPoint(x: c.x + r * 1.3, y: c.y),
                radius: radius,
                startAngle: .degrees(180 + angle),
                endAngle: .degrees(180 - angle),
                clockwise: true
            )
            return p
        }
    }

    var body: some View {
        ZStack {
            Circle().soft(.orange).frame(width: 42, height: 42)
            Seams().stroke(Color(red: 0.36, green: 0.18, blue: 0.08).opacity(0.85), style: StrokeStyle(lineWidth: 1.7, lineCap: .round))
                .frame(width: 42, height: 42)
                .clipShape(Circle())
            Capsule().fill(Color.white.opacity(0.3)).frame(width: 4, height: 11).rotationEffect(.degrees(35)).offset(x: -11, y: -11)
        }
        .rotationEffect(.degrees(-14 + 50 * bump))
        .offset(y: -9 * bump * (1 - bump))
    }
}

private struct IconWellness: View {
    let bump: CGFloat
    private struct Petal: Shape {
        func path(in rect: CGRect) -> Path {
            var p = Path()
            p.move(to: CGPoint(x: rect.midX, y: rect.maxY))
            p.addCurve(
                to: CGPoint(x: rect.midX, y: rect.minY),
                control1: CGPoint(x: rect.minX - rect.width * 0.2, y: rect.height * 0.7),
                control2: CGPoint(x: rect.minX + rect.width * 0.1, y: rect.height * 0.15)
            )
            p.addCurve(
                to: CGPoint(x: rect.midX, y: rect.maxY),
                control1: CGPoint(x: rect.maxX - rect.width * 0.1, y: rect.height * 0.15),
                control2: CGPoint(x: rect.maxX + rect.width * 0.2, y: rect.height * 0.7)
            )
            return p
        }
    }

    var body: some View {
        ZStack {
            // Still water, rippling a little when picked.
            Ellipse().stroke(Tone.sky.light.opacity(0.7), lineWidth: 1.6).frame(width: 46 + 6 * bump, height: 12 + 2 * bump).offset(y: 18)
            Ellipse().fill(Tone.sky.base.opacity(0.35)).frame(width: 40, height: 9).offset(y: 18)
            // The petals, back to front.
            ForEach([-62.0, 62.0], id: \.self) { angle in
                Petal().soft(.blossom).frame(width: 15, height: 26).rotationEffect(
                    .degrees(angle + (angle < 0 ? -6 : 6) * bump),
                    anchor: .bottom
                ).offset(y: -2)
            }
            ForEach([-32.0, 32.0], id: \.self) { angle in
                Petal().soft(.blossom).frame(width: 16, height: 30).rotationEffect(
                    .degrees(angle + (angle < 0 ? -5 : 5) * bump),
                    anchor: .bottom
                ).offset(y: -3)
            }
            Petal().soft(.blossom).frame(width: 17, height: 32).offset(y: -4 - 2 * bump)
            Circle().soft(.amber).frame(width: 6, height: 6).offset(y: 9)
        }
        .offset(y: 2)
    }
}

private struct IconSleep: View {
    let bump: CGFloat
    var body: some View {
        ZStack {
            Crescent().soft(.amber).frame(width: 34, height: 34).offset(x: -6, y: -12 - 2 * bump)
            // The cloud it rests on.
            Group {
                Capsule().soft(.cream).frame(width: 42, height: 14).offset(y: 14)
                Circle().soft(.cream).frame(width: 18, height: 18).offset(x: -8, y: 8)
                Circle().soft(.cream).frame(width: 14, height: 14).offset(x: 7, y: 9)
            }
            Star().fill(Tone.cream.light).frame(width: 7, height: 7).offset(x: 17, y: -20 - 3 * bump)
            Star().fill(Tone.cream.light.opacity(0.8)).frame(width: 5, height: 5).offset(x: 22, y: -8)
        }
    }
}

private struct IconRelationships: View {
    let bump: CGFloat
    private struct Heart: Shape {
        func path(in rect: CGRect) -> Path {
            var p = Path()
            let w = rect.width, h = rect.height
            p.move(to: CGPoint(x: w / 2, y: h))
            p.addCurve(to: CGPoint(x: 0, y: h * 0.32), control1: CGPoint(x: w * 0.1, y: h * 0.8), control2: CGPoint(x: 0, y: h * 0.55))
            p.addArc(
                center: CGPoint(x: w * 0.25, y: h * 0.28),
                radius: w * 0.25,
                startAngle: .degrees(180),
                endAngle: .degrees(0),
                clockwise: false
            )
            p.addArc(
                center: CGPoint(x: w * 0.75, y: h * 0.28),
                radius: w * 0.25,
                startAngle: .degrees(180),
                endAngle: .degrees(0),
                clockwise: false
            )
            p.addCurve(to: CGPoint(x: w / 2, y: h), control1: CGPoint(x: w, y: h * 0.55), control2: CGPoint(x: w * 0.9, y: h * 0.8))
            return p
        }
    }

    var body: some View {
        ZStack {
            Heart().soft(.lavender).frame(width: 28, height: 26).rotationEffect(.degrees(14 + 8 * bump)).offset(x: 9, y: 2)
            Heart().soft(.coral).frame(width: 32, height: 30).rotationEffect(.degrees(-12 - 8 * bump)).offset(x: -8, y: -2)
            Capsule().fill(Color.white.opacity(0.4)).frame(width: 3, height: 9).rotationEffect(.degrees(35)).offset(x: -15, y: -11)
        }
        .scaleEffect(1 + 0.07 * bump)
    }
}

private struct IconHabits: View {
    let bump: CGFloat
    var body: some View {
        ZStack {
            ForEach([-1.0, 1.0], id: \.self) { dy in
                Capsule().soft(.wood).frame(width: 36, height: 6).offset(y: dy * 21)
            }
            // The glass, with sand that has run down.
            Path { p in
                p.move(to: pt(0, 0))
                p.addLine(to: pt(28, 0))
                p.addLine(to: pt(17, 18))
                p.addLine(to: pt(28, 36))
                p.addLine(to: pt(0, 36))
                p.addLine(to: pt(11, 18))
                p.closeSubpath()
            }
            .fill(Color.white.opacity(0.14)).frame(width: 28, height: 36)
            Path { p in p.move(to: pt(4, 36))
                p.addLine(to: pt(24, 36))
                p.addLine(to: pt(14, 26))
                p.closeSubpath()
            }
            .soft(.amber).frame(width: 28, height: 36)
            Path { p in p.move(to: pt(6, 2))
                p.addLine(to: pt(22, 2))
                p.addLine(to: pt(14, 14))
                p.closeSubpath()
            }
            .fill(Tone.amber.base.opacity(0.9 - 0.4 * bump)).frame(width: 28, height: 36)
            Capsule().fill(Tone.amber.light).frame(width: 1.6, height: 12).offset(y: 3)
        }
        .rotationEffect(.degrees(180 * bump))
    }
}
