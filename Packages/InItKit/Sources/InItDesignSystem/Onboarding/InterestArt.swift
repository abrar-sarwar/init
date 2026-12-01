import SwiftUI

/// Hand-built illustrations for the things people want to grow, one per interest.
///
/// One style across the set: a 64 × 64 drawing, a deep green-brown outline (never black), flat
/// fills from `GardenPalette` and paper tones, no gradients. Each reacts in its own way when it is
/// picked (`phase` runs 0 → 1 over the reaction): a dumbbell tilts, a book opens, a note floats up.
/// Under Reduce Motion the caller simply leaves `phase` at 0.
///
/// Keys are the interest's raw name (`GoalCategory.rawValue`), so the design system needs nothing
/// from the domain module. An unknown key draws a seedling.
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
    public static let keys = [
        "fitness", "reading", "education", "programming", "music", "creative", "hobby", "personalProjects", "career",
        "finance", "sports", "technology", "wellness", "sleep", "relationships", "habitReduction", "recovery",
    ]

    public var body: some View {
        ZStack {
            drawing
        }
        .frame(width: 64, height: 64)
        .scaleEffect(size / 64)
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    /// 0 → 1 → 0 over the reaction.
    private var bump: CGFloat {
        CGFloat(sin(min(1, max(0, phase)) * .pi))
    }

    @ViewBuilder private var drawing: some View {
        switch key {
        case "fitness": ArtFitness(bump: bump)
        case "reading": ArtReading(bump: bump)
        case "education": ArtEducation(bump: bump)
        case "programming": ArtProgramming(bump: bump)
        case "music": ArtMusic(bump: bump)
        case "creative": ArtCreative(bump: bump)
        case "hobby": ArtCooking(bump: bump)
        case "personalProjects": ArtIdea(bump: bump)
        case "career": ArtCareer(bump: bump)
        case "finance": ArtSavings(bump: bump)
        case "sports": ArtSports(bump: bump)
        case "technology": ArtTechnology(bump: bump)
        case "wellness": ArtWellness(bump: bump)
        case "sleep": ArtSleep(bump: bump)
        case "relationships": ArtRelationships(bump: bump)
        case "habitReduction": ArtHourglass(bump: bump)
        case "recovery": ArtSunrise(bump: bump)
        default: ArtSeedling(bump: bump)
        }
    }
}

// MARK: - Shared pieces

private enum Art {
    static let ink = GardenPalette.ink.color
    static let paper = GardenPalette.paper.color
    static let paperShade = GardenPalette.paperShade.color
    static let line: CGFloat = 2.2
    static func accent(_ accent: GardenPalette.Accent) -> Color {
        accent.color.color
    }

    static let green = GardenPalette.leaves[0].color
    static let greenDeep = GardenPalette.leaves[1].color
    static let wood = ColorValue(hex: 0xC9955E).color
}

private extension Shape {
    /// A flat fill with the set's outline.
    func inked(_ fill: Color, line: CGFloat = Art.line) -> some View {
        self.fill(fill).overlay(stroke(Art.ink, style: StrokeStyle(lineWidth: line, lineCap: .round, lineJoin: .round)))
    }

    func outline(_ line: CGFloat = Art.line, color: Color = Art.ink) -> some View {
        stroke(color, style: StrokeStyle(lineWidth: line, lineCap: .round, lineJoin: .round))
    }
}

private struct Line: Shape {
    var points: [CGPoint]
    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard let first = points.first else { return path }
        path.move(to: first)
        points.dropFirst().forEach { path.addLine(to: $0) }
        return path
    }
}

private struct Curve: Shape {
    var from: CGPoint
    var control: CGPoint
    var to: CGPoint
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: from)
        path.addQuadCurve(to: to, control: control)
        return path
    }
}

private func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
    CGPoint(x: x, y: y)
}

// MARK: - The set

/// A dumbbell with a sweatband looped over it. Tilts like it's being lifted.
private struct ArtFitness: View {
    let bump: CGFloat
    var body: some View {
        ZStack {
            Capsule().inked(Art.paperShade).frame(width: 38, height: 6)
            ForEach([-1.0, 1.0], id: \.self) { side in
                RoundedRectangle(cornerRadius: 3).inked(Art.accent(.tomato)).frame(width: 9, height: 26).offset(x: side * 15)
                RoundedRectangle(cornerRadius: 2).inked(Art.accent(.tomato)).frame(width: 6, height: 18).offset(x: side * 22)
            }
            // The sweatband, round the bar.
            Capsule().inked(Art.accent(.sky)).frame(width: 8, height: 13).offset(x: 1)
            Line(points: [at(29, 28), at(33, 36)]).outline(1.2, color: Art.paper).frame(width: 64, height: 64)
        }
        .rotationEffect(.degrees(-14 + 22 * bump))
        .offset(y: 6 - 6 * bump)
    }
}

/// An open book with a ribbon bookmark. The pages open wider when picked.
private struct ArtReading: View {
    let bump: CGFloat
    var body: some View {
        ZStack {
            ForEach([-1.0, 1.0], id: \.self) { side in
                ZStack {
                    RoundedRectangle(cornerRadius: 3).inked(Art.paper).frame(width: 24, height: 32)
                    ForEach(0 ..< 4, id: \.self) { row in
                        Capsule().fill(Art.ink.opacity(0.3)).frame(width: 14, height: 1.6).offset(y: CGFloat(row) * 5 - 7)
                    }
                }
                .rotation3DEffect(
                    .degrees(side * (28 - 26 * Double(bump))),
                    axis: (x: 0, y: 1, z: 0),
                    anchor: side < 0 ? .trailing : .leading
                )
                .offset(x: side * 12)
            }
            Line(points: [at(32, 18), at(32, 48)]).outline().frame(width: 64, height: 64)
            // The bookmark ribbon hanging out of the bottom.
            Line(points: [at(38, 46), at(38, 56), at(41, 53), at(44, 56), at(44, 46)])
                .inked(Art.accent(.tomato), line: 1.6).frame(width: 64, height: 64)
        }
    }
}

/// Two stacked notebooks and a pencil that writes a little line when picked.
private struct ArtEducation: View {
    let bump: CGFloat
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 3).inked(Art.accent(.sky)).frame(width: 40, height: 10).offset(x: -2, y: 14)
            RoundedRectangle(cornerRadius: 3).inked(Art.accent(.mustard)).frame(width: 36, height: 10).offset(x: 1, y: 4)
                .rotationEffect(.degrees(-4))
            Rectangle().fill(Art.paper).frame(width: 30, height: 2.5).offset(x: 3, y: 14)
            Curve(from: at(14, 22), control: at(22, 18 - 4 * bump), to: at(30 + 8 * bump, 22)).outline(1.6).frame(width: 64, height: 64)
            // The pencil.
            ZStack {
                Capsule().inked(Art.accent(.mustard)).frame(width: 32, height: 7)
                Rectangle().fill(Art.accent(.tomato)).frame(width: 5, height: 5.5).offset(x: -13)
                Line(points: [at(48, 28.5), at(54, 32), at(48, 35.5)]).inked(Art.paper, line: 1.6).frame(width: 64, height: 64)
            }
            .rotationEffect(.degrees(-30 - 10 * bump))
            .offset(x: 6 + 4 * bump, y: -12)
        }
    }
}

/// A small terminal window. A prompt and cursor light up when picked.
private struct ArtProgramming: View {
    let bump: CGFloat
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 5).inked(Art.ink.opacity(0.92)).frame(width: 46, height: 36)
            Rectangle().fill(Art.paperShade).frame(width: 44, height: 7).offset(y: -14.5)
            HStack(spacing: 2.5) {
                ForEach([GardenPalette.Accent.tomato, .mustard, .sage], id: \.self) { Circle().fill(Art.accent($0)).frame(width: 3.2) }
            }
            .offset(x: -14, y: -14.5)
            Line(points: [at(22, 30), at(27, 34), at(22, 38)]).outline(2, color: Art.accent(.sage)).frame(width: 64, height: 64)
            Capsule().fill(Art.paper.opacity(0.85)).frame(width: 10 + 8 * bump, height: 2.2).offset(x: -1 + 4 * bump, y: 2)
            RoundedRectangle(cornerRadius: 1).fill(Art.accent(.mustard).opacity(0.4 + 0.6 * bump)).frame(width: 5, height: 8).offset(
                x: 9 + 8 * bump,
                y: 2
            )
        }
    }
}

/// Headphones; a note rises out of them when picked.
private struct ArtMusic: View {
    let bump: CGFloat
    var body: some View {
        ZStack {
            Curve(from: at(16, 36), control: at(32, -2), to: at(48, 36)).outline(4, color: Art.ink).frame(width: 64, height: 64)
            Curve(from: at(16, 36), control: at(32, -2), to: at(48, 36)).outline(1.6, color: Art.accent(.plum)).frame(width: 64, height: 64)
            ForEach([-1.0, 1.0], id: \.self) { side in
                RoundedRectangle(cornerRadius: 5).inked(Art.accent(.plum)).frame(width: 12, height: 18).offset(x: side * 16, y: 9)
                RoundedRectangle(cornerRadius: 2).fill(Art.paper.opacity(0.6)).frame(width: 3, height: 9).offset(
                    x: side * 16 - side * 2,
                    y: 9
                )
            }
            ZStack {
                Line(points: [at(36, 14), at(36, 2), at(42, 4)]).outline(2).frame(width: 64, height: 64)
                Ellipse().inked(Art.accent(.mustard), line: 1.6).frame(width: 7, height: 5.5).offset(x: 1.5, y: -18)
            }
            .offset(x: 2 * bump, y: -8 * bump)
            .opacity(bump)
        }
    }
}

/// A sketchbook and a paintbrush that leaves a stroke when picked.
private struct ArtCreative: View {
    let bump: CGFloat
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 3).inked(Art.paper).frame(width: 38, height: 30).rotationEffect(.degrees(-6)).offset(x: -4, y: 6)
            ForEach(0 ..< 6, id: \.self) { ring in
                Circle().outline(1.4).frame(width: 3).offset(x: -21 + CGFloat(ring) * 5.5, y: -9).rotationEffect(.degrees(-6))
            }
            Curve(from: at(18, 42), control: at(26, 30 - 6 * bump), to: at(34 + 6 * bump, 38))
                .outline(4.5, color: Art.accent(.tomato)).frame(width: 64, height: 64)
            ZStack {
                Capsule().inked(Art.wood).frame(width: 6, height: 26)
                Rectangle().fill(Art.paperShade).overlay(Rectangle().outline(1.6)).frame(width: 6, height: 5).offset(y: 12)
                Ellipse().inked(Art.accent(.tomato), line: 1.6).frame(width: 7, height: 9).offset(y: 18)
            }
            .rotationEffect(.degrees(35 - 14 * bump), anchor: .bottom)
            .offset(x: 16 + 3 * bump, y: -10)
        }
    }
}

/// A cooking pot with a wooden spoon; steam rises when picked.
private struct ArtCooking: View {
    let bump: CGFloat
    var body: some View {
        ZStack {
            Capsule().inked(Art.wood).frame(width: 5, height: 30).rotationEffect(.degrees(24)).offset(x: 8, y: -8)
            Ellipse().inked(Art.wood).frame(width: 9, height: 7).rotationEffect(.degrees(24)).offset(x: 14, y: -21)
            RoundedRectangle(cornerRadius: 6).inked(Art.accent(.terracotta)).frame(width: 40, height: 24).offset(y: 12)
            Capsule().inked(Art.accent(.terracotta)).frame(width: 46, height: 6).offset(y: 1)
            ForEach([-1.0, 1.0], id: \.self) { side in
                Capsule().inked(Art.ink).frame(width: 8, height: 4).offset(x: side * 25, y: 6)
            }
            ForEach(0 ..< 3, id: \.self) { index in
                Curve(from: at(22 + CGFloat(index) * 9, 18), control: at(18 + CGFloat(index) * 9, 12), to: at(23 + CGFloat(index) * 9, 6))
                    .outline(1.6, color: Art.ink.opacity(0.45))
                    .frame(width: 64, height: 64)
                    .offset(y: -6 * bump)
                    .opacity(0.2 + 0.8 * bump)
            }
        }
    }
}

/// A notebook with a lightbulb idea emerging from it; the bulb glows when picked.
private struct ArtIdea: View {
    let bump: CGFloat
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 3).inked(Art.accent(.sage)).frame(width: 36, height: 26).offset(y: 16)
            Rectangle().fill(Art.paper).frame(width: 28, height: 2.4).offset(y: 12)
            Rectangle().fill(Art.paper).frame(width: 20, height: 2.4).offset(x: -4, y: 18)
            Circle().fill(Art.accent(.mustard).opacity(0.25 * bump)).frame(width: 38).offset(y: -12)
            Circle().inked(Art.accent(.mustard).opacity(0.55 + 0.45 * bump)).frame(width: 20).offset(y: -12)
            RoundedRectangle(cornerRadius: 2).inked(Art.paperShade, line: 1.8).frame(width: 9, height: 6).offset(y: 0.5)
            ForEach([-50.0, 0, 50], id: \.self) { angle in
                Capsule().fill(Art.ink).frame(width: 2, height: 5)
                    .offset(y: -26 - 3 * bump).rotationEffect(.degrees(angle), anchor: .center).offset(y: -12)
                    .opacity(bump)
            }
        }
        .offset(y: -2)
    }
}

/// A briefcase and a small notebook propped against it.
private struct ArtCareer: View {
    let bump: CGFloat
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 4).outline(2.4).frame(width: 14, height: 10).offset(y: -12 - 2 * bump)
            RoundedRectangle(cornerRadius: 5).inked(Art.accent(.terracotta)).frame(width: 40, height: 28).offset(y: 3)
            Rectangle().fill(Art.ink.opacity(0.5)).frame(width: 40, height: 1.8).offset(y: -1)
            RoundedRectangle(cornerRadius: 1.5).inked(Art.accent(.mustard), line: 1.6).frame(width: 6, height: 6).offset(y: -1)
            RoundedRectangle(cornerRadius: 2).inked(Art.paper).frame(width: 16, height: 20).rotationEffect(.degrees(12)).offset(
                x: 20,
                y: 12
            )
            ForEach(0 ..< 3, id: \.self) { row in
                Capsule().fill(Art.ink.opacity(0.3)).frame(width: 9, height: 1.5).rotationEffect(.degrees(12)).offset(
                    x: 20,
                    y: 7 + CGFloat(row) * 4.5
                )
            }
        }
        .rotationEffect(.degrees(-4 * bump))
    }
}

/// A jar of coins; a coin drops in when picked.
private struct ArtSavings: View {
    let bump: CGFloat
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8).inked(Art.paper.opacity(0.7)).frame(width: 34, height: 36).offset(y: 8)
            ForEach(Array([(-7.0, 18.0), (6.0, 18.0), (0.0, 12.0), (-9.0, 9.0), (8.0, 10.0)].enumerated()), id: \.offset) { _, coin in
                Ellipse().inked(Art.accent(.mustard), line: 1.6).frame(width: 11, height: 7).offset(x: coin.0, y: coin.1)
            }
            RoundedRectangle(cornerRadius: 2).inked(Art.wood).frame(width: 26, height: 6).offset(y: -12)
            Circle().inked(Art.accent(.mustard), line: 1.6).frame(width: 10).offset(x: 2, y: -26 + 16 * bump).opacity(1 - 0.3 * bump)
        }
    }
}

/// A ball with seams that bounces when picked.
private struct ArtSports: View {
    let bump: CGFloat
    var body: some View {
        ZStack {
            Ellipse().fill(Art.ink.opacity(0.12)).frame(width: 30 - 8 * bump, height: 5).offset(y: 26)
            ZStack {
                Circle().inked(Art.accent(.terracotta)).frame(width: 36)
                Curve(from: at(14, 24), control: at(32, 34), to: at(50, 24)).outline(1.6).frame(width: 64, height: 64)
                Curve(from: at(14, 40), control: at(32, 30), to: at(50, 40)).outline(1.6).frame(width: 64, height: 64)
                Line(points: [at(32, 14), at(32, 50)]).outline(1.6).frame(width: 64, height: 64)
            }
            .offset(y: 2 - 12 * bump)
            .rotationEffect(.degrees(30 * bump))
        }
    }
}

/// A small phone with a spark on its screen.
private struct ArtTechnology: View {
    let bump: CGFloat
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6).inked(Art.accent(.sky)).frame(width: 28, height: 44)
            RoundedRectangle(cornerRadius: 3).fill(Art.paper.opacity(0.4 + 0.6 * bump)).frame(width: 20, height: 30).offset(y: -1)
            Capsule().fill(Art.ink).frame(width: 8, height: 2).offset(y: 18)
            TwinkleShape().fill(Art.accent(.mustard)).frame(width: 10 + 6 * bump, height: 10 + 6 * bump).offset(x: 1, y: -2)
        }
        .rotationEffect(.degrees(-8 + 8 * bump))
    }
}

/// A small plant in a pot, for quiet time; its leaves lift when picked.
private struct ArtWellness: View {
    let bump: CGFloat
    var body: some View {
        ZStack {
            Line(points: [at(32, 46), at(32, 24)]).outline(2, color: GardenPalette.stem.color).frame(width: 64, height: 64)
            ForEach([-1.0, 1.0], id: \.self) { side in
                LeafShape().inked(Art.green, line: 1.6).frame(width: 16, height: 9)
                    .scaleEffect(x: side)
                    .rotationEffect(.degrees(side * (-20 - 15 * Double(bump))), anchor: side < 0 ? .trailing : .leading)
                    .offset(x: side * 8, y: -6)
            }
            LeafShape().inked(Art.greenDeep, line: 1.6).frame(width: 14, height: 8).rotationEffect(.degrees(-70)).offset(
                x: 2,
                y: -16 - 2 * bump
            )
            Path { path in
                path.move(to: at(20, 44))
                path.addLine(to: at(44, 44))
                path.addLine(to: at(40, 58))
                path.addLine(to: at(24, 58))
                path.closeSubpath()
            }
            .inked(Art.accent(.terracotta)).frame(width: 64, height: 64)
        }
    }
}

/// A crescent moon resting on a pillow; it rocks when picked.
private struct ArtSleep: View {
    let bump: CGFloat
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10).inked(Art.paper).frame(width: 46, height: 20).offset(y: 16)
            Curve(from: at(14, 46), control: at(32, 40), to: at(50, 46)).outline(1.4, color: Art.ink.opacity(0.4)).frame(
                width: 64,
                height: 64
            )
            CrescentShape().inked(Art.accent(.mustard)).frame(width: 30, height: 30)
                .rotationEffect(.degrees(-20 + 18 * bump))
                .offset(x: -2, y: -8)
            ForEach(0 ..< 2, id: \.self) { star in
                TwinkleShape().fill(Art.accent(.plum)).frame(width: 7, height: 7)
                    .offset(x: CGFloat(star) * 10 + 14, y: CGFloat(star) * -8 - 14)
                    .opacity(0.4 + 0.6 * bump)
            }
        }
    }
}

private struct CrescentShape: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + w * 0.62, y: rect.minY))
        path.addArc(
            center: CGPoint(x: rect.midX, y: rect.midY),
            radius: w / 2,
            startAngle: .degrees(-76),
            endAngle: .degrees(76),
            clockwise: true
        )
        path.addCurve(
            to: CGPoint(x: rect.minX + w * 0.62, y: rect.minY),
            control1: CGPoint(x: rect.minX + w * 0.2, y: rect.minY + h * 0.75),
            control2: CGPoint(x: rect.minX + w * 0.2, y: rect.minY + h * 0.25)
        )
        path.closeSubpath()
        return path
    }
}

/// Two mugs; they meet in a little clink when picked.
private struct ArtRelationships: View {
    let bump: CGFloat
    var body: some View {
        ZStack {
            ForEach([-1.0, 1.0], id: \.self) { side in
                ZStack {
                    RoundedRectangle(cornerRadius: 4).inked(side < 0 ? Art.accent(.sky) : Art.accent(.tomato)).frame(width: 18, height: 22)
                    Circle().trim(from: 0.25, to: 0.75).outline(2.2).frame(width: 10).offset(x: -12)
                        .rotationEffect(.degrees(side > 0 ? 180 : 0))
                    Capsule().fill(Art.paper.opacity(0.8)).frame(width: 12, height: 2.5).offset(y: -7)
                }
                .rotationEffect(.degrees(side * (10 - 18 * Double(bump))), anchor: .bottom)
                .offset(x: side * (13 - 4 * bump), y: 8)
            }
            Curve(from: at(26, 20), control: at(24, 14), to: at(28, 10)).outline(1.4, color: Art.ink.opacity(0.4)).frame(
                width: 64,
                height: 64
            )
            Curve(from: at(38, 20), control: at(36, 14), to: at(40, 10)).outline(1.4, color: Art.ink.opacity(0.4)).frame(
                width: 64,
                height: 64
            )
        }
    }
}

/// An hourglass: changing habits takes the time it takes. It turns when picked.
private struct ArtHourglass: View {
    let bump: CGFloat
    var body: some View {
        ZStack {
            Path { path in
                path.move(to: at(22, 14))
                path.addLine(to: at(42, 14))
                path.addQuadCurve(to: at(32, 32), control: at(42, 26))
                path.addQuadCurve(to: at(42, 50), control: at(42, 38))
                path.addLine(to: at(22, 50))
                path.addQuadCurve(to: at(32, 32), control: at(22, 38))
                path.addQuadCurve(to: at(22, 14), control: at(22, 26))
            }
            .inked(Art.paper.opacity(0.85)).frame(width: 64, height: 64)
            Path { path in
                path.move(to: at(25, 48))
                path.addLine(to: at(39, 48))
                path.addQuadCurve(to: at(32, 40), control: at(36, 41))
                path.closeSubpath()
            }
            .fill(Art.accent(.mustard)).frame(width: 64, height: 64)
            ForEach([11.0, 53.0], id: \.self) { y in
                Capsule().inked(Art.wood).frame(width: 30, height: 5).offset(y: y - 32)
            }
        }
        .rotationEffect(.degrees(180 * Double(bump)))
    }
}

/// The sun coming up over a hill; it rises when picked.
private struct ArtSunrise: View {
    let bump: CGFloat
    var body: some View {
        ZStack {
            Circle().inked(Art.accent(.mustard)).frame(width: 22).offset(x: 6, y: 4 - 8 * bump)
            ForEach(0 ..< 5, id: \.self) { ray in
                Capsule().fill(Art.accent(.mustard)).frame(width: 2.4, height: 6)
                    .offset(y: -18).rotationEffect(.degrees(-60 + Double(ray) * 30)).offset(x: 6, y: 4 - 8 * bump)
                    .opacity(0.5 + 0.5 * bump)
            }
            Path { path in
                path.move(to: at(6, 50))
                path.addQuadCurve(to: at(58, 50), control: at(28, 28))
                path.addLine(to: at(58, 54))
                path.addLine(to: at(6, 54))
                path.closeSubpath()
            }
            .inked(Art.green).frame(width: 64, height: 64)
        }
        .clipShape(Rectangle().offset(y: -6))
    }
}

/// The fallback: a seedling.
private struct ArtSeedling: View {
    let bump: CGFloat
    var body: some View {
        ZStack {
            Line(points: [at(32, 50), at(32, 30)]).outline(2, color: GardenPalette.stem.color).frame(width: 64, height: 64)
            LeafShape().inked(Art.green, line: 1.6).frame(width: 16, height: 9).offset(x: 8, y: -6 - 2 * bump)
            Ellipse().inked(GardenPalette.soil.color).frame(width: 34, height: 9).offset(y: 20)
        }
    }
}
