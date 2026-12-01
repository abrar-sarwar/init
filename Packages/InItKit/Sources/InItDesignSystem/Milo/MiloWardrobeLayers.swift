import SwiftUI

// Everything Milo can wear, drawn in units of Milo's size `s` around the centre of the body.
// The pea spans x ±0.5, y −0.46…+0.46; eyes sit at x ±0.15, y −0.07 and the mouth at y +0.11.
// Colours are literal here on purpose: these are illustration inks, not theme roles.

extension View {
    func miloAt(_ x: CGFloat, _ y: CGFloat, _ s: CGFloat) -> some View {
        offset(x: x * s, y: y * s)
    }
}

private func ink(_ hex: UInt32, _ opacity: Double = 1) -> Color {
    ColorValue(hex: hex, opacity: opacity).color
}

/// A closed polygon given in size units relative to the centre of whatever frame it is placed in.
struct MiloPoly: Shape {
    let points: [(CGFloat, CGFloat)]
    let s: CGFloat

    init(_ points: [(CGFloat, CGFloat)], s: CGFloat) {
        self.points = points
        self.s = s
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let mapped = points.map { CGPoint(x: rect.midX + $0.0 * s, y: rect.midY + $0.1 * s) }
        guard let first = mapped.first else { return path }
        path.move(to: first)
        mapped.dropFirst().forEach { path.addLine(to: $0) }
        path.closeSubpath()
        return path
    }
}

/// A quadratic curve path in the same coordinate space: start, then (control, end) pairs.
struct MiloCurve: Shape {
    let start: (CGFloat, CGFloat)
    let segments: [(control: (CGFloat, CGFloat), end: (CGFloat, CGFloat))]
    let s: CGFloat
    var closed = false

    func path(in rect: CGRect) -> Path {
        func point(_ p: (CGFloat, CGFloat)) -> CGPoint {
            CGPoint(x: rect.midX + p.0 * s, y: rect.midY + p.1 * s)
        }
        var path = Path()
        path.move(to: point(start))
        for segment in segments {
            path.addQuadCurve(to: point(segment.end), control: point(segment.control))
        }
        if closed {
            path.closeSubpath()
        }
        return path
    }
}

/// White pieces need an edge to read against cream backgrounds.
private struct PaperPiece<S: InsettableShape>: View {
    let shape: S
    let s: CGFloat
    var body: some View {
        shape.fill(ink(0xF8F6F0)).overlay(shape.strokeBorder(ink(0xD5CFC1), lineWidth: max(0.5, s * 0.012)))
    }
}

struct MiloWardrobeLayer: View {
    enum Layer { case back, garment, front }

    let layer: Layer
    let style: MiloStyle
    let s: CGFloat
    /// A Milo seated in a pod has its feet tucked out of sight.
    var hidesShoes = false

    private var line: Color {
        ink(0x1F2A22)
    }

    var body: some View {
        ZStack {
            switch layer {
            case .back: back
            case .garment: garment
            case .front: front
            }
        }
        .frame(width: s * 1.15, height: s * 1.15)
    }

    // MARK: Behind the body

    @ViewBuilder private var back: some View {
        if style.outfit == .programmer {
            RoundedRectangle(cornerRadius: s * 0.46, style: .continuous).fill(ink(0x33404F))
                .frame(width: s * 1.1, height: s)
                .miloAt(0, -0.03, s)
                .mask(Rectangle().frame(width: s * 1.3, height: s * 0.6).miloAt(0, -0.3, s))
        }
        if style.accessory == .balloon {
            MiloCurve(start: (0.5, 0.08), segments: [((0.7, -0.1), (0.66, -0.42))], s: s)
                .stroke(line.opacity(0.6), lineWidth: max(0.5, s * 0.012))
            Ellipse().fill(ink(0xE2706B)).frame(width: s * 0.28, height: s * 0.34)
                .overlay(alignment: .topLeading) {
                    Ellipse().fill(Color.white.opacity(0.45)).frame(width: s * 0.07, height: s * 0.1).offset(x: s * 0.06, y: s * 0.06)
                }
                .miloAt(0.67, -0.58, s)
        }
    }

    // MARK: On the body (masked to its outline)

    private func strip(_ color: Color) -> some View {
        Rectangle().fill(color).frame(width: s * 1.1, height: s * 0.22).miloAt(0, 0.38, s)
    }

    private func dome(_ color: Color) -> some View {
        Rectangle().fill(color).frame(width: s * 1.1, height: s * 0.22).miloAt(0, -0.38, s)
    }

    @ViewBuilder private var garment: some View {
        switch style.outfit {
        case .classic, .scholar, .cozy, .musician, .photographer, .artist, .linguist:
            EmptyView()
        case .runner:
            // A singlet with a race bib, and a sun visor's band across the forehead.
            strip(ink(0x4A7BD0))
            PaperPiece(shape: RoundedRectangle(cornerRadius: s * 0.02), s: s).frame(width: s * 0.24, height: s * 0.13).miloAt(0, 0.37, s)
            Capsule().fill(line).frame(width: s * 0.1, height: s * 0.02).miloAt(0, 0.35, s)
            Capsule().fill(line).frame(width: s * 0.14, height: s * 0.02).miloAt(0, 0.39, s)
            Capsule().fill(ink(0xF2C14E)).frame(width: s * 1.1, height: s * 0.08).miloAt(0, -0.28, s)
        case .bookworm:
            // A cardigan over a pale shirt.
            strip(ink(0x8A5A3C))
            MiloPoly([(-0.1, 0.27), (0.1, 0.27), (0, 0.4)], s: s).fill(ink(0xF8F6F0))
            Circle().fill(ink(0x5C3D22)).frame(width: s * 0.03).miloAt(0, 0.44, s)
        case .founder:
            // A blazer, an open collar and a tie.
            strip(ink(0x2F3B52))
            MiloPoly([(-0.11, 0.27), (0.11, 0.27), (0, 0.42)], s: s).fill(ink(0xF8F6F0))
            MiloPoly([(-0.035, 0.28), (0.035, 0.28), (0.025, 0.33), (0.05, 0.44), (0, 0.49), (-0.05, 0.44), (-0.025, 0.33)], s: s)
                .fill(ink(0xC9544F))
        case .gym:
            strip(ink(0xE2706B))
            Rectangle().fill(Color.white.opacity(0.9)).frame(width: s * 1.1, height: s * 0.03).miloAt(0, 0.34, s)
            Capsule().fill(ink(0xE2706B)).frame(width: s * 1.1, height: s * 0.09).miloAt(0, -0.27, s)
            Capsule().fill(Color.white.opacity(0.9)).frame(width: s * 1.1, height: s * 0.02).miloAt(0, -0.27, s)
        case .programmer:
            strip(ink(0x3D4A5C))
            Capsule().fill(Color.white.opacity(0.85)).frame(width: s * 0.02, height: s * 0.09).miloAt(-0.07, 0.32, s)
            Capsule().fill(Color.white.opacity(0.85)).frame(width: s * 0.02, height: s * 0.09).miloAt(0.07, 0.32, s)
            Image(systemName: "chevron.left.forwardslash.chevron.right").font(.system(size: s * 0.09, weight: .heavy))
                .foregroundStyle(ink(0x9CC49A)).miloAt(0, 0.4, s)
        case .sleepy:
            strip(ink(0x8FA8D8))
            ForEach(-4 ..< 5, id: \.self) { index in
                Rectangle().fill(Color.white.opacity(0.55)).frame(width: s * 0.035, height: s * 0.22)
                    .miloAt(CGFloat(index) * 0.12, 0.38, s)
            }
        case .explorer:
            strip(ink(0x7C9B62))
            RoundedRectangle(cornerRadius: s * 0.02).fill(ink(0x5F7B49)).frame(width: s * 0.16, height: s * 0.09).miloAt(-0.2, 0.38, s)
            RoundedRectangle(cornerRadius: s * 0.02).fill(ink(0x5F7B49)).frame(width: s * 0.16, height: s * 0.09).miloAt(0.2, 0.38, s)
            MiloPoly([(-0.09, 0.27), (0.09, 0.27), (0, 0.37)], s: s).fill(ink(0xD9805A))
        case .chef:
            strip(ink(0xF8F6F0))
            Circle().fill(ink(0xB9B3A5)).frame(width: s * 0.035).miloAt(0, 0.33, s)
            Circle().fill(ink(0xB9B3A5)).frame(width: s * 0.035).miloAt(0, 0.41, s)
            MiloPoly([(-0.1, 0.27), (0.1, 0.27), (0, 0.33)], s: s).fill(ink(0xC9544F))
        case .gamer:
            strip(ink(0x2B2D42))
            Rectangle().fill(ink(0x8CE99A)).frame(width: s * 1.1, height: s * 0.025).miloAt(0, 0.285, s)
            Image(systemName: "gamecontroller.fill").font(.system(size: s * 0.11)).foregroundStyle(ink(0x8CE99A)).miloAt(0, 0.39, s)
        case .cowboy:
            MiloPoly([(-0.34, 0.27), (0.34, 0.27), (0, 0.47)], s: s).fill(ink(0xC9544F))
            Circle().fill(Color.white.opacity(0.8)).frame(width: s * 0.03).miloAt(-0.1, 0.31, s)
            Circle().fill(Color.white.opacity(0.8)).frame(width: s * 0.03).miloAt(0.1, 0.31, s)
            Circle().fill(Color.white.opacity(0.8)).frame(width: s * 0.03).miloAt(0, 0.38, s)
        case .winter:
            dome(ink(0xC9544F))
        case .astronaut:
            strip(ink(0xF2F2F2))
            RoundedRectangle(cornerRadius: s * 0.02).fill(ink(0xC9CED6)).frame(width: s * 0.22, height: s * 0.1).miloAt(0, 0.38, s)
            Circle().fill(ink(0xE2706B)).frame(width: s * 0.04).miloAt(-0.05, 0.38, s)
            Circle().fill(ink(0x5B8DB8)).frame(width: s * 0.04).miloAt(0.05, 0.38, s)
        }
        switch style.hat {
        case .beanie: dome(ink(0x4FA3A0))
        case .cap: dome(ink(0x4A7BD0))
        case .frostcap: dome(ink(0xBFE0F2))
        default: EmptyView()
        }
    }

    // MARK: In front of the body

    @ViewBuilder private var front: some View {
        face
        neck
        outfitHeadwear
        hat
        headAccessory
        handheld
        if !hidesShoes {
            shoes
        }
    }

    @ViewBuilder private var face: some View {
        if style.outfit == .scholar || style.outfit == .bookworm || style.accessory == .glasses {
            // Lenses are centred on the eyes (x ±0.15, y −0.07), joined by a short bridge.
            Circle().strokeBorder(line, lineWidth: s * 0.022).frame(width: s * 0.22).miloAt(-0.15, -0.07, s)
            Circle().strokeBorder(line, lineWidth: s * 0.022).frame(width: s * 0.22).miloAt(0.15, -0.07, s)
            Capsule().fill(line).frame(width: s * 0.1, height: s * 0.022).miloAt(0, -0.085, s)
        }
        if style.accessory == .sunglasses {
            RoundedRectangle(cornerRadius: s * 0.05).fill(line).frame(width: s * 0.23, height: s * 0.15).miloAt(-0.15, -0.065, s)
            RoundedRectangle(cornerRadius: s * 0.05).fill(line).frame(width: s * 0.23, height: s * 0.15).miloAt(0.15, -0.065, s)
            Rectangle().fill(line).frame(width: s * 0.1, height: s * 0.025).miloAt(0, -0.1, s)
            Capsule().fill(Color.white.opacity(0.5)).frame(width: s * 0.06, height: s * 0.018).rotationEffect(.degrees(-30))
                .miloAt(-0.19, -0.09, s)
        }
    }

    private func scarf(_ main: UInt32, _ tail: UInt32) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: s * 0.04).fill(ink(tail)).frame(width: s * 0.14, height: s * 0.24).miloAt(0.2, 0.42, s)
            Capsule().fill(ink(main)).frame(width: s * 0.8, height: s * 0.13).miloAt(0, 0.33, s)
        }
    }

    /// Over-ear headphones drawn as a band and two cups so they frame the face instead of covering it.
    private func headset(_ band: Color, _ cup: Color) -> some View {
        ZStack {
            MiloCurve(start: (-0.5, -0.08), segments: [((-0.53, -0.57), (0, -0.56)), ((0.53, -0.57), (0.5, -0.08))], s: s)
                .stroke(band, style: StrokeStyle(lineWidth: max(1, s * 0.05), lineCap: .round))
            RoundedRectangle(cornerRadius: s * 0.05).fill(cup).frame(width: s * 0.13, height: s * 0.26).miloAt(-0.52, -0.04, s)
            RoundedRectangle(cornerRadius: s * 0.05).fill(cup).frame(width: s * 0.13, height: s * 0.26).miloAt(0.52, -0.04, s)
        }
    }

    @ViewBuilder private var neck: some View {
        if style.outfit == .cozy || style.accessory == .scarf {
            scarf(0xD9805A, 0xC56B46)
        }
        if style.outfit == .winter {
            scarf(0x5B8DB8, 0x4A769C)
        }
        if style.outfit == .linguist {
            scarf(0x4F9D69, 0x3F7E54)
        }
        if style.outfit == .photographer {
            // A camera on a strap, resting on the chest.
            MiloCurve(start: (-0.3, 0.12), segments: [((-0.2, 0.3), (-0.1, 0.33))], s: s)
                .stroke(line.opacity(0.75), style: StrokeStyle(lineWidth: max(0.5, s * 0.025), lineCap: .round))
            MiloCurve(start: (0.3, 0.12), segments: [((0.2, 0.3), (0.1, 0.33))], s: s)
                .stroke(line.opacity(0.75), style: StrokeStyle(lineWidth: max(0.5, s * 0.025), lineCap: .round))
            RoundedRectangle(cornerRadius: s * 0.025).fill(ink(0x2B2D35)).frame(width: s * 0.1, height: s * 0.05).miloAt(-0.06, 0.25, s)
            RoundedRectangle(cornerRadius: s * 0.035).fill(ink(0x3A3F58)).frame(width: s * 0.3, height: s * 0.19).miloAt(0, 0.35, s)
            Circle().fill(ink(0xC9CED6)).frame(width: s * 0.13).miloAt(0, 0.355, s)
            Circle().fill(ink(0x2B2D35)).frame(width: s * 0.08).miloAt(0, 0.355, s)
            Circle().fill(Color.white.opacity(0.55)).frame(width: s * 0.025).miloAt(-0.015, 0.34, s)
            Circle().fill(ink(0xE2706B)).frame(width: s * 0.03).miloAt(0.11, 0.29, s)
        }
        if style.accessory == .bow {
            MiloPoly([(-0.13, 0.29), (0, 0.345), (0.13, 0.29), (0.13, 0.43), (0, 0.375), (-0.13, 0.43)], s: s).fill(ink(0xD06A8E))
            Circle().fill(ink(0xB3507A)).frame(width: s * 0.06).miloAt(0, 0.36, s)
        }
        if style.accessory == .ember {
            // A small flame on a gold pin, at the collar.
            Circle().fill(ink(0xE5B65A)).frame(width: s * 0.1).miloAt(0.2, 0.36, s)
            Image(systemName: "flame.fill").font(.system(size: s * 0.15)).foregroundStyle(ink(0xE2803B)).miloAt(0.2, 0.33, s)
        }
        if style.accessory == .podpin {
            // A tiny pea pod: a green case with three peas inside.
            Capsule().fill(ink(0x4F9D69)).frame(width: s * 0.26, height: s * 0.1).rotationEffect(.degrees(-18)).miloAt(0.18, 0.35, s)
            ForEach([-1.0, 0.0, 1.0], id: \.self) { step in
                Circle().fill(ink(0xA9D56B)).frame(width: s * 0.055)
                    .offset(x: CGFloat(step) * s * 0.07 + s * 0.18, y: s * 0.35 - CGFloat(step) * s * 0.022)
            }
        }
        if style.accessory == .charm {
            // A heart on a thin cord.
            MiloCurve(start: (-0.2, 0.2), segments: [((0, 0.46), (0.2, 0.2))], s: s)
                .stroke(line.opacity(0.7), style: StrokeStyle(lineWidth: max(0.5, s * 0.02), lineCap: .round))
            Image(systemName: "heart.fill").font(.system(size: s * 0.13)).foregroundStyle(ink(0xD06A8E)).miloAt(0, 0.4, s)
        }
        if style.accessory == .lei {
            // A drooping garland of little flowers.
            let petals: [UInt32] = [0xF0A9C0, 0xF7C4A5, 0xE5B65A, 0xF8F6F0]
            ForEach(0 ..< 7, id: \.self) { index in
                let x = -0.3 + CGFloat(index) * 0.1
                Circle().fill(ink(petals[index % petals.count])).frame(width: s * 0.1)
                    .overlay(Circle().fill(ink(0xE5B65A)).frame(width: s * 0.035))
                    .miloAt(x, 0.27 + 0.1 * (1 - (x / 0.32) * (x / 0.32)), s)
            }
        }
        if style.accessory == .medal {
            MiloPoly([(-0.1, 0.25), (-0.03, 0.25), (0, 0.33), (0.03, 0.25), (0.1, 0.25), (0, 0.42)], s: s).fill(ink(0x5B8DB8))
            Circle().fill(ink(0xE5B65A)).frame(width: s * 0.14).miloAt(0, 0.41, s)
            Image(systemName: "star.fill").font(.system(size: s * 0.07)).foregroundStyle(Color.white).miloAt(0, 0.41, s)
        }
    }

    @ViewBuilder private var outfitHeadwear: some View {
        switch style.outfit {
        case .classic, .gym, .programmer, .cozy, .bookworm, .photographer, .linguist, .founder:
            EmptyView()
        case .runner:
            // The visor's peak, out past the forehead band.
            Ellipse().fill(ink(0xDDA63A)).frame(width: s * 0.5, height: s * 0.11).miloAt(0.3, -0.25, s)
        case .artist:
            // A beret, worn at a tilt.
            Capsule().fill(ink(0x8E3B38)).frame(width: s * 0.035, height: s * 0.08).miloAt(-0.02, -0.6, s)
            Ellipse().fill(ink(0xC9544F)).frame(width: s * 0.7, height: s * 0.25).rotationEffect(.degrees(-10)).miloAt(-0.07, -0.47, s)
        case .scholar:
            RoundedRectangle(cornerRadius: s * 0.03).fill(ink(0x2A3442)).frame(width: s * 0.42, height: s * 0.13).miloAt(0, -0.45, s)
            MiloPoly([(-0.44, -0.53), (0, -0.64), (0.44, -0.53), (0, -0.42)], s: s).fill(ink(0x364356))
            MiloCurve(start: (0, -0.53), segments: [((0.3, -0.52), (0.31, -0.36))], s: s)
                .stroke(ink(0xE5B65A), lineWidth: max(0.5, s * 0.02))
            Capsule().fill(ink(0xE5B65A)).frame(width: s * 0.045, height: s * 0.09).miloAt(0.31, -0.33, s)
        case .sleepy:
            MiloCurve(
                start: (-0.38, -0.33),
                segments: [((-0.34, -0.68), (0.18, -0.66)), ((0.6, -0.62), (0.58, -0.24)), ((0.44, -0.46), (0.38, -0.33))],
                s: s,
                closed: true
            )
            .fill(ink(0x6F8FCB))
            PaperPiece(shape: Capsule(), s: s).frame(width: s * 0.82, height: s * 0.1).miloAt(0, -0.33, s)
            PaperPiece(shape: Circle(), s: s).frame(width: s * 0.14).miloAt(0.58, -0.2, s)
        case .explorer:
            RoundedRectangle(cornerRadius: s * 0.12).fill(ink(0xA5825C)).frame(width: s * 0.5, height: s * 0.24).miloAt(0, -0.5, s)
            Rectangle().fill(ink(0x6E5338)).frame(width: s * 0.5, height: s * 0.04).miloAt(0, -0.44, s)
            Ellipse().fill(ink(0x8A6B4A)).frame(width: s * 0.95, height: s * 0.16).miloAt(0, -0.4, s)
        case .chef:
            PaperPiece(shape: Circle(), s: s).frame(width: s * 0.28).miloAt(-0.17, -0.66, s)
            PaperPiece(shape: Circle(), s: s).frame(width: s * 0.28).miloAt(0.17, -0.66, s)
            PaperPiece(shape: Circle(), s: s).frame(width: s * 0.3).miloAt(0, -0.72, s)
            PaperPiece(shape: RoundedRectangle(cornerRadius: s * 0.03), s: s).frame(width: s * 0.48, height: s * 0.2).miloAt(0, -0.5, s)
        case .gamer:
            headset(ink(0x7B5BD6), ink(0x5E43B8))
            MiloCurve(start: (-0.52, 0.06), segments: [((-0.5, 0.24), (-0.2, 0.22))], s: s)
                .stroke(ink(0x4A3A8C), style: StrokeStyle(lineWidth: max(0.5, s * 0.025), lineCap: .round))
            Circle().fill(ink(0x4A3A8C)).frame(width: s * 0.06).miloAt(-0.18, 0.22, s)
        case .cowboy:
            RoundedRectangle(cornerRadius: s * 0.13).fill(ink(0xA97B4B)).frame(width: s * 0.52, height: s * 0.32).miloAt(0, -0.55, s)
            Ellipse().fill(ink(0x8C6238)).frame(width: s * 0.24, height: s * 0.06).miloAt(0, -0.69, s)
            Rectangle().fill(ink(0x5C3D22)).frame(width: s * 0.52, height: s * 0.05).miloAt(0, -0.45, s)
            MiloCurve(
                start: (-0.66, -0.46),
                segments: [((0, -0.3), (0.66, -0.46)), ((0, -0.46), (-0.66, -0.46))],
                s: s,
                closed: true
            )
            .fill(ink(0x9A6B3F))
        case .winter:
            Capsule().fill(ink(0xE8A39F)).frame(width: s * 0.84, height: s * 0.1).miloAt(0, -0.27, s)
            PaperPiece(shape: Circle(), s: s).frame(width: s * 0.17).miloAt(0, -0.5, s)
        case .astronaut:
            RoundedRectangle(cornerRadius: s * 0.5, style: .continuous).fill(Color.white.opacity(0.14))
                .overlay(RoundedRectangle(cornerRadius: s * 0.5, style: .continuous).strokeBorder(ink(0xF2F2F2), lineWidth: s * 0.06))
                .overlay(RoundedRectangle(cornerRadius: s * 0.5, style: .continuous)
                    .strokeBorder(ink(0xB9C0CA), lineWidth: max(0.5, s * 0.012)))
                .frame(width: s * 1.16, height: s * 0.86)
                .miloAt(0, -0.14, s)
            Capsule().fill(ink(0xB9C0CA)).frame(width: s * 0.022, height: s * 0.14).miloAt(0.36, -0.62, s)
            Circle().fill(ink(0xE2706B)).frame(width: s * 0.07).miloAt(0.36, -0.7, s)
        case .musician:
            Capsule().fill(ink(0x3A3F58)).frame(width: s * 0.035, height: s * 0.08).miloAt(-0.04, -0.6, s)
            Ellipse().fill(ink(0x3A3F58)).frame(width: s * 0.68, height: s * 0.24).rotationEffect(.degrees(-8)).miloAt(-0.06, -0.47, s)
        }
    }

    @ViewBuilder private var hat: some View {
        switch style.hat {
        case .none:
            EmptyView()
        case .beanie:
            Capsule().fill(ink(0x8CCBC8)).frame(width: s * 0.84, height: s * 0.1).miloAt(0, -0.27, s)
            PaperPiece(shape: Circle(), s: s).frame(width: s * 0.17).miloAt(0, -0.5, s)
        case .cap:
            Ellipse().fill(ink(0x3560A8)).frame(width: s * 0.5, height: s * 0.12).miloAt(0.3, -0.27, s)
            Circle().fill(ink(0x3560A8)).frame(width: s * 0.06).miloAt(0, -0.46, s)
        case .flower:
            let xs: [CGFloat] = [-0.3, -0.15, 0, 0.15, 0.3]
            let ys: [CGFloat] = [-0.38, -0.43, -0.45, -0.43, -0.38]
            let petals: [UInt32] = [0xF0A9C0, 0xF8F6F0, 0xF7C4A5, 0xF8F6F0, 0xF0A9C0]
            ForEach(0 ..< 5, id: \.self) { index in
                Circle().fill(ink(petals[index])).frame(width: s * 0.13)
                    .overlay(Circle().fill(ink(0xE5B65A)).frame(width: s * 0.05))
                    .miloAt(xs[index], ys[index], s)
            }
        case .tophat:
            RoundedRectangle(cornerRadius: s * 0.03).fill(ink(0x2B2D35)).frame(width: s * 0.4, height: s * 0.32).miloAt(0, -0.62, s)
            Rectangle().fill(ink(0xC9544F)).frame(width: s * 0.4, height: s * 0.05).miloAt(0, -0.5, s)
            Capsule().fill(ink(0x2B2D35)).frame(width: s * 0.62, height: s * 0.07).miloAt(0, -0.46, s)
        case .party:
            ZStack {
                MiloPoly([(-0.15, -0.42), (0.15, -0.42), (0, -0.8)], s: s).fill(ink(0xF0A9C0))
                MiloPoly([(-0.1, -0.55), (0.1, -0.55), (0.075, -0.61), (-0.075, -0.61)], s: s).fill(ink(0x9A84D6))
                Circle().fill(ink(0xE5B65A)).frame(width: s * 0.1).miloAt(0, -0.8, s)
            }
            .frame(width: s * 1.15, height: s * 1.15)
            .rotationEffect(.degrees(10))
        case .laurel:
            // Two sprays of gold leaves following the curve of the head.
            ForEach([-1.0, 1.0], id: \.self) { side in
                ForEach(0 ..< 5, id: \.self) { step in
                    let x = 0.08 + CGFloat(step) * 0.09
                    let y = -0.46 * (1 - (x / 0.5) * (x / 0.5)).squareRoot() + 0.01
                    Ellipse().fill(ink(step.isMultiple(of: 2) ? 0xE5B65A : 0xD2A23F)).frame(width: s * 0.13, height: s * 0.06)
                        .rotationEffect(.degrees(side * (18 + Double(step) * 14)))
                        .miloAt(CGFloat(side) * x, y, s)
                }
            }
        case .canopy:
            Circle().fill(ink(0x4F9D69)).frame(width: s * 0.3).miloAt(0, -0.58, s)
            Circle().fill(ink(0x6FB879)).frame(width: s * 0.24).miloAt(-0.2, -0.5, s)
            Circle().fill(ink(0x6FB879)).frame(width: s * 0.24).miloAt(0.2, -0.5, s)
            Circle().fill(ink(0x8AD08A, 0.7)).frame(width: s * 0.09).miloAt(-0.04, -0.62, s)
            Circle().fill(ink(0xE2706B)).frame(width: s * 0.045).miloAt(0.12, -0.56, s)
            Circle().fill(ink(0xE2706B)).frame(width: s * 0.045).miloAt(-0.24, -0.46, s)
        case .gradcap:
            RoundedRectangle(cornerRadius: s * 0.03).fill(ink(0x3A3F58)).frame(width: s * 0.3, height: s * 0.1).miloAt(0, -0.46, s)
            MiloPoly([(-0.34, -0.54), (0, -0.64), (0.34, -0.54), (0, -0.44)], s: s).fill(ink(0x2B2D35))
            MiloCurve(start: (0, -0.54), segments: [((0.2, -0.54), (0.3, -0.5))], s: s)
                .stroke(ink(0xE5B65A), style: StrokeStyle(lineWidth: max(0.5, s * 0.015), lineCap: .round))
            Capsule().fill(ink(0xE5B65A)).frame(width: s * 0.03, height: s * 0.12).miloAt(0.3, -0.44, s)
        case .frostcap:
            Capsule().fill(ink(0xBFE0F2)).frame(width: s * 0.84, height: s * 0.1).miloAt(0, -0.27, s)
            Image(systemName: "snowflake").font(.system(size: s * 0.2, weight: .semibold)).foregroundStyle(ink(0x7DB4D8))
                .miloAt(0, -0.5, s)
        case .tulip:
            Capsule().fill(ink(0x4F9D69)).frame(width: s * 0.03, height: s * 0.2).miloAt(0, -0.55, s)
            Ellipse().fill(ink(0x6FB879)).frame(width: s * 0.12, height: s * 0.05).rotationEffect(.degrees(-30)).miloAt(-0.07, -0.54, s)
            Ellipse().fill(ink(0x6FB879)).frame(width: s * 0.12, height: s * 0.05).rotationEffect(.degrees(30)).miloAt(0.07, -0.54, s)
            Ellipse().fill(ink(0xE2706B)).frame(width: s * 0.15, height: s * 0.19).miloAt(0, -0.7, s)
            MiloPoly([(-0.075, -0.74), (-0.04, -0.82), (0, -0.75), (0.04, -0.82), (0.075, -0.74)], s: s).fill(ink(0xE2706B))
        case .acorn:
            Ellipse().fill(ink(0x8A5A3C)).frame(width: s * 0.5, height: s * 0.22).miloAt(0, -0.4, s)
            ForEach(0 ..< 4, id: \.self) { index in
                Capsule().fill(ink(0x5C3D22, 0.6)).frame(width: s * 0.015, height: s * 0.14)
                    .rotationEffect(.degrees(Double(index - 2) * 18 + 9)).miloAt(CGFloat(index - 2) * 0.1 + 0.05, -0.4, s)
            }
            Capsule().fill(ink(0x5C3D22)).frame(width: s * 0.035, height: s * 0.09).miloAt(0, -0.52, s)
        case .crown:
            MiloPoly([(-0.24, -0.42), (-0.24, -0.62), (-0.12, -0.52), (0, -0.66), (0.12, -0.52), (0.24, -0.62), (0.24, -0.42)], s: s)
                .fill(ink(0xE5B65A))
            Circle().fill(ink(0xC9544F)).frame(width: s * 0.045).miloAt(-0.13, -0.46, s)
            Circle().fill(ink(0x5B8DB8)).frame(width: s * 0.045).miloAt(0, -0.46, s)
            Circle().fill(ink(0xC9544F)).frame(width: s * 0.045).miloAt(0.13, -0.46, s)
        }
    }

    @ViewBuilder private var headAccessory: some View {
        switch style.accessory {
        case .leaf:
            Image(systemName: "leaf.fill").font(.system(size: s * 0.22)).foregroundStyle(ink(0x4F9D69))
                .rotationEffect(.degrees(-30)).miloAt(0, -0.52, s)
        case .headphones:
            headset(line, line)
        case .sweatband:
            Capsule().fill(ink(0xE2706B)).frame(width: s * 0.86, height: s * 0.1).miloAt(0, -0.27, s)
            Capsule().fill(Color.white.opacity(0.85)).frame(width: s * 0.86, height: s * 0.016).miloAt(0, -0.295, s)
            Capsule().fill(Color.white.opacity(0.85)).frame(width: s * 0.86, height: s * 0.016).miloAt(0, -0.245, s)
        case .star:
            Image(systemName: "star.fill").font(.system(size: s * 0.2)).foregroundStyle(ink(0xE5B65A)).miloAt(0.4, -0.38, s)
        default:
            EmptyView()
        }
    }

    @ViewBuilder private var handheld: some View {
        if style.outfit == .bookworm {
            // An open book held at the side.
            ZStack {
                RoundedRectangle(cornerRadius: s * 0.02).fill(ink(0x4F9D69)).frame(width: s * 0.36, height: s * 0.24)
                PaperPiece(shape: RoundedRectangle(cornerRadius: s * 0.015), s: s).frame(width: s * 0.15, height: s * 0.2)
                    .offset(x: -s * 0.08)
                PaperPiece(shape: RoundedRectangle(cornerRadius: s * 0.015), s: s).frame(width: s * 0.15, height: s * 0.2)
                    .offset(x: s * 0.08)
                ForEach([-1.0, 1.0], id: \.self) { side in
                    ForEach(0 ..< 3, id: \.self) { row in
                        Capsule().fill(ink(0xB9B3A5)).frame(width: s * 0.09, height: s * 0.012)
                            .offset(x: CGFloat(side) * s * 0.08, y: (CGFloat(row) - 1) * s * 0.05)
                    }
                }
            }
            .frame(width: s * 0.4, height: s * 0.3)
            .rotationEffect(.degrees(-8))
            .miloAt(0.4, 0.27, s)
        }
        if style.outfit == .artist {
            // A palette with three colours and a thumb hole.
            ZStack {
                Ellipse().fill(ink(0xC98A4B)).frame(width: s * 0.36, height: s * 0.27)
                Circle().fill(ink(0xF8F6F0)).frame(width: s * 0.06).offset(x: s * 0.09, y: s * 0.05)
                Circle().fill(ink(0xE2706B)).frame(width: s * 0.07).offset(x: -s * 0.09, y: -s * 0.04)
                Circle().fill(ink(0x5B8DB8)).frame(width: s * 0.07).offset(x: 0, y: -s * 0.07)
                Circle().fill(ink(0xE5B65A)).frame(width: s * 0.07).offset(x: s * 0.09, y: -s * 0.03)
                Circle().fill(ink(0x4F9D69)).frame(width: s * 0.06).offset(x: -s * 0.06, y: s * 0.06)
            }
            .frame(width: s * 0.4, height: s * 0.3)
            .rotationEffect(.degrees(-14))
            .miloAt(0.42, 0.24, s)
        }
        if style.outfit == .linguist {
            // Two little speech bubbles: a conversation under way.
            Image(systemName: "bubble.left.fill").font(.system(size: s * 0.2)).foregroundStyle(ink(0x5B8DB8)).miloAt(0.58, -0.46, s)
            Image(systemName: "character.bubble.fill").font(.system(size: s * 0.24)).foregroundStyle(ink(0xE5B65A)).miloAt(-0.6, -0.34, s)
        }
        if style.outfit == .founder {
            // An idea.
            Image(systemName: "lightbulb.fill").font(.system(size: s * 0.22)).foregroundStyle(ink(0xE5B65A)).miloAt(0.52, -0.5, s)
        }
        if style.outfit == .musician {
            ZStack {
                Capsule().fill(ink(0x6E4A2A)).frame(width: s * 0.05, height: s * 0.3).miloAt(0, -0.2, s)
                RoundedRectangle(cornerRadius: s * 0.015).fill(ink(0x6E4A2A)).frame(width: s * 0.09, height: s * 0.07).miloAt(0, -0.36, s)
                Circle().fill(ink(0xC98A4B)).frame(width: s * 0.17).miloAt(0, -0.04, s)
                Circle().fill(ink(0xC98A4B)).frame(width: s * 0.24).miloAt(0, 0.08, s)
                Circle().fill(ink(0x6E4A2A)).frame(width: s * 0.07).miloAt(0, 0.05, s)
            }
            .frame(width: s * 0.3, height: s * 0.8)
            .rotationEffect(.degrees(28))
            .miloAt(0.36, 0.2, s)
            Image(systemName: "music.note").font(.system(size: s * 0.18, weight: .bold)).foregroundStyle(line.opacity(0.7))
                .miloAt(-0.6, -0.3, s)
        }
    }

    private var shoes: some View {
        ForEach([-1.0, 1.0], id: \.self) { side in
            let x = CGFloat(side) * 0.19
            switch style.shoes {
            case .none:
                EmptyView()
            case .sneakers:
                PaperPiece(shape: RoundedRectangle(cornerRadius: s * 0.05), s: s).frame(width: s * 0.25, height: s * 0.11).miloAt(x, 0.5, s)
                Capsule().fill(ink(0xE2706B)).frame(width: s * 0.12, height: s * 0.025).miloAt(x, 0.5, s)
            case .boots:
                RoundedRectangle(cornerRadius: s * 0.04).fill(ink(0x8A5A3C)).frame(width: s * 0.23, height: s * 0.16).miloAt(x, 0.475, s)
                Capsule().fill(ink(0x5C3D22)).frame(width: s * 0.26, height: s * 0.035).miloAt(x, 0.55, s)
            case .slippers:
                Ellipse().fill(ink(0xF0A9C0)).frame(width: s * 0.27, height: s * 0.12).miloAt(x, 0.5, s)
                PaperPiece(shape: Circle(), s: s).frame(width: s * 0.07).miloAt(x, 0.47, s)
            case .hikers:
                RoundedRectangle(cornerRadius: s * 0.04).fill(ink(0x6B7B4A)).frame(width: s * 0.23, height: s * 0.17).miloAt(x, 0.47, s)
                Capsule().fill(ink(0x3C3A33)).frame(width: s * 0.26, height: s * 0.04).miloAt(x, 0.555, s)
                Capsule().fill(ink(0xF8F6F0)).frame(width: s * 0.09, height: s * 0.015).miloAt(x, 0.44, s)
                Capsule().fill(ink(0xF8F6F0)).frame(width: s * 0.09, height: s * 0.015).miloAt(x, 0.48, s)
            case .trailblazers:
                RoundedRectangle(cornerRadius: s * 0.05).fill(ink(0xE2803B)).frame(width: s * 0.25, height: s * 0.11).miloAt(x, 0.5, s)
                Capsule().fill(Color.white).frame(width: s * 0.15, height: s * 0.025).miloAt(x, 0.5, s)
                Capsule().fill(ink(0xF2C14E)).frame(width: s * 0.09, height: s * 0.02).miloAt(x - 0.03, 0.47, s)
            case .rainboots:
                RoundedRectangle(cornerRadius: s * 0.04).fill(ink(0xE5B65A)).frame(width: s * 0.23, height: s * 0.17).miloAt(x, 0.47, s)
                Rectangle().fill(ink(0xC99A3C)).frame(width: s * 0.23, height: s * 0.03).miloAt(x, 0.4, s)
            }
        }
    }
}

// MARK: - Backdrop

struct MiloBackdropView: View {
    let backdrop: MiloStyle.Backdrop
    let s: CGFloat

    var body: some View {
        if backdrop != .none {
            ZStack { scene }
                .frame(width: s * 1.5, height: s * 1.5)
                .clipShape(Circle())
        }
    }

    @ViewBuilder private var scene: some View {
        switch backdrop {
        case .none:
            EmptyView()
        case .meadow:
            LinearGradient(colors: [ink(0xBFE3F2), ink(0xE9F5E1)], startPoint: .top, endPoint: .bottom)
            Circle().fill(ink(0xF6E3A1)).frame(width: s * 0.22).miloAt(-0.42, -0.42, s)
            Ellipse().fill(ink(0xB5D6A8)).frame(width: s * 1.6, height: s * 0.8).miloAt(0.5, 0.68, s)
            Ellipse().fill(ink(0x9CC49A)).frame(width: s * 1.9, height: s * 0.8).miloAt(-0.2, 0.74, s)
        case .sunset:
            LinearGradient(colors: [ink(0x9A84D6), ink(0xF0A9C0), ink(0xF7C4A5)], startPoint: .top, endPoint: .bottom)
            Circle().fill(ink(0xF6E3A1, 0.9)).frame(width: s * 0.6).miloAt(0, 0.3, s)
            Ellipse().fill(ink(0x6B4E8E)).frame(width: s * 2, height: s * 0.7).miloAt(0, 0.82, s)
        case .bubbles:
            ink(0xE6DDF7)
            let spots: [(CGFloat, CGFloat, CGFloat)] = [
                (-0.5, -0.4, 0.3), (0.48, -0.5, 0.2), (0.56, 0.3, 0.34), (-0.52, 0.42, 0.22), (0, -0.62, 0.14), (-0.2, 0.6, 0.16),
            ]
            ForEach(0 ..< spots.count, id: \.self) { index in
                Circle().fill(Color.white.opacity(0.55)).frame(width: s * spots[index].2).miloAt(spots[index].0, spots[index].1, s)
            }
        case .desk:
            ink(0xF3E6CF)
            Rectangle().fill(ink(0xD9C3A0)).frame(width: s * 1.5, height: s * 0.4).miloAt(0, 0.6, s)
            RoundedRectangle(cornerRadius: s * 0.03).fill(ink(0xBFE3F2)).frame(width: s * 0.36, height: s * 0.36).miloAt(-0.44, -0.36, s)
            Rectangle().fill(Color.white).frame(width: s * 0.36, height: s * 0.02).miloAt(-0.44, -0.36, s)
            Rectangle().fill(Color.white).frame(width: s * 0.02, height: s * 0.36).miloAt(-0.44, -0.36, s)
            Rectangle().fill(ink(0xB08B5E)).frame(width: s * 0.44, height: s * 0.03).miloAt(0.46, -0.28, s)
            Rectangle().fill(ink(0xC9544F)).frame(width: s * 0.06, height: s * 0.18).miloAt(0.34, -0.385, s)
            Rectangle().fill(ink(0x5B8DB8)).frame(width: s * 0.06, height: s * 0.15).miloAt(0.41, -0.37, s)
            Rectangle().fill(ink(0x6FA06E)).frame(width: s * 0.06, height: s * 0.2).miloAt(0.48, -0.395, s)
        case .night:
            LinearGradient(colors: [ink(0x1B2340), ink(0x3A3F6B)], startPoint: .top, endPoint: .bottom)
            let stars: [(CGFloat, CGFloat)] = [(-0.5, -0.45), (-0.2, -0.62), (0.1, -0.5), (-0.6, 0), (0.6, 0.05), (0.5, 0.45), (-0.45, 0.5)]
            ForEach(0 ..< stars.count, id: \.self) { index in
                Circle().fill(Color.white.opacity(0.9)).frame(width: s * (index.isMultiple(of: 2) ? 0.03 : 0.045))
                    .miloAt(stars[index].0, stars[index].1, s)
            }
            Circle().fill(ink(0xF6E3A1)).frame(width: s * 0.22).miloAt(0.44, -0.44, s)
        case .summit:
            LinearGradient(colors: [ink(0xBFE3F2), ink(0xEAF6FF)], startPoint: .top, endPoint: .bottom)
            MiloPoly([(-0.8, 0.8), (-0.15, -0.3), (0.1, 0.1), (0.35, -0.15), (0.85, 0.8)], s: s).fill(ink(0x8FA3B8))
            MiloPoly([(-0.15, -0.3), (-0.27, -0.12), (-0.16, -0.17), (-0.06, -0.1)], s: s).fill(Color.white)
            MiloPoly([(0.35, -0.15), (0.27, -0.02), (0.35, -0.06), (0.43, 0)], s: s).fill(Color.white)
            Ellipse().fill(ink(0x9CC49A)).frame(width: s * 1.9, height: s * 0.7).miloAt(0, 0.8, s)
        case .firstlight:
            LinearGradient(colors: [ink(0xBFA9E8), ink(0xF7C4A5), ink(0xF6E3A1)], startPoint: .top, endPoint: .bottom)
            ZStack {
                ForEach(0 ..< 7, id: \.self) { index in
                    Rectangle().fill(Color.white.opacity(0.22)).frame(width: s * 0.07, height: s * 1.2).offset(y: -s * 0.6)
                        .rotationEffect(.degrees(Double(index - 3) * 22))
                }
            }
            .miloAt(0, 0.4, s)
            Circle().fill(ink(0xFFF1B8)).frame(width: s * 0.5).miloAt(0, 0.4, s)
            Ellipse().fill(ink(0x9CC49A)).frame(width: s * 1.9, height: s * 0.6).miloAt(0, 0.86, s)
        case .garden:
            LinearGradient(colors: [ink(0xCDEAF5), ink(0xEAF5E1)], startPoint: .top, endPoint: .bottom)
            Ellipse().fill(ink(0x9CC49A)).frame(width: s * 1.9, height: s * 0.75).miloAt(0, 0.78, s)
            let spots: [(CGFloat, CGFloat, UInt32)] = [
                (-0.52, 0.46, 0xF0A9C0), (-0.3, 0.56, 0xF6E3A1), (0.3, 0.54, 0xE2706B), (0.52, 0.42, 0xC7B7E9),
                (-0.64, 0.22, 0xE2706B), (0.64, 0.2, 0xF0A9C0),
            ]
            ForEach(0 ..< spots.count, id: \.self) { index in
                Capsule().fill(ink(0x4F9D69)).frame(width: s * 0.025, height: s * 0.2).miloAt(spots[index].0, spots[index].1 + 0.1, s)
                Circle().fill(ink(spots[index].2)).frame(width: s * 0.12)
                    .overlay(Circle().fill(ink(0xE5B65A)).frame(width: s * 0.04))
                    .miloAt(spots[index].0, spots[index].1, s)
            }
        case .stage:
            ink(0x1E1B2E)
            MiloPoly([(-0.12, -0.8), (0.12, -0.8), (0.66, 0.8), (-0.66, 0.8)], s: s).fill(Color.white.opacity(0.16))
            Ellipse().fill(Color.white.opacity(0.14)).frame(width: s * 1.2, height: s * 0.3).miloAt(0, 0.6, s)
        }
    }
}

// MARK: - Seasonal decoration

struct MiloDecorationView: View {
    let decoration: MiloStyle.Decoration
    let s: CGFloat
    let drifting: Bool

    private static let spots: [(CGFloat, CGFloat)] = [
        (-0.66, -0.46), (0.68, -0.4), (-0.72, 0.1), (0.72, 0.16), (-0.44, -0.7), (0.4, -0.72), (-0.6, 0.52), (0.62, 0.54),
    ]

    var body: some View {
        if decoration != .none {
            ZStack {
                ForEach(0 ..< Self.spots.count, id: \.self) { index in
                    MiloDecorationPiece(decoration: decoration, index: index, s: s)
                        .rotationEffect(.degrees(Double(index) * 47))
                        .miloAt(
                            Self.spots[index].0,
                            Self.spots[index].1 + (drifting ? 0.03 : -0.03) * (index.isMultiple(of: 2) ? 1 : -1),
                            s
                        )
                }
            }
            .allowsHitTesting(false)
        }
    }
}

/// One piece of a seasonal decoration (a petal, a leaf, a snowflake). Shared by Milo's own
/// decorations and by a circle's pod.
struct MiloDecorationPiece: View {
    let decoration: MiloStyle.Decoration
    let index: Int
    let s: CGFloat

    var body: some View {
        let size = s * (index.isMultiple(of: 3) ? 0.15 : 0.11)
        switch decoration {
        case .none:
            EmptyView()
        case .confetti:
            let colors: [UInt32] = [0xEF8975, 0xEED575, 0xA7D4E9, 0xC7B7E9, 0x70B65B]
            RoundedRectangle(cornerRadius: s * 0.01).fill(ink(colors[index % colors.count])).frame(width: size * 0.7, height: size * 0.32)
        case .hearts:
            Image(systemName: "heart.fill").font(.system(size: size)).foregroundStyle(ink(index.isMultiple(of: 2) ? 0xF0A9C0 : 0xD06A8E))
        case .blossoms:
            // Five round petals around a butter centre.
            ZStack {
                ForEach(0 ..< 5, id: \.self) { petal in
                    Circle().fill(ink(index.isMultiple(of: 2) ? 0xF0A9C0 : 0xF7C9D8))
                        .frame(width: size * 0.5)
                        .offset(y: -size * 0.3)
                        .rotationEffect(.degrees(Double(petal) * 72))
                }
                Circle().fill(ink(0xEED575)).frame(width: size * 0.32)
            }
        case .sunshine:
            if index.isMultiple(of: 3) {
                Image(systemName: "sun.max.fill").font(.system(size: size)).foregroundStyle(ink(0xE2B93B))
            } else {
                TwinkleShape().fill(ink(0xEED575)).frame(width: size, height: size)
            }
        case .leaves:
            let colors: [UInt32] = [0xD9805A, 0xC56B46, 0xE2B93B]
            LeafShape().fill(ink(colors[index % colors.count])).frame(width: size, height: size * 0.8)
        case .snow:
            Image(systemName: "snowflake").font(.system(size: size, weight: .semibold)).foregroundStyle(ink(0x9CC7E8))
        case .fireflies:
            ZStack {
                Circle().fill(ink(0xF6E3A1, 0.3)).frame(width: size * 1.7)
                Circle().fill(ink(0xF6E3A1)).frame(width: size * 0.5)
            }
        case .lanterns:
            ZStack {
                RoundedRectangle(cornerRadius: size * 0.22).fill(ink(0xE98A4B)).frame(width: size * 0.6, height: size * 0.75)
                Capsule().fill(ink(0x6E4A2A)).frame(width: size * 0.4, height: size * 0.09).offset(y: -size * 0.4)
                Capsule().fill(ink(0x6E4A2A)).frame(width: size * 0.4, height: size * 0.09).offset(y: size * 0.4)
                Circle().fill(ink(0xFFE9A8)).frame(width: size * 0.3)
            }
        }
    }
}

/// A seasonal decoration scattered above a circle's pod.
struct PodDecorationView: View {
    let decoration: MiloStyle.Decoration
    let layout: PodLayout

    /// Positions across the pod's width (0…1) and how far above the tips, in pea sizes.
    private static let spots: [(CGFloat, CGFloat)] = [
        (0.04, 0.5), (0.2, 0.92), (0.36, 1.08), (0.52, 1.14), (0.68, 1.04), (0.84, 0.88), (0.97, 0.46),
    ]

    var body: some View {
        if decoration != .none {
            ZStack(alignment: .topLeading) {
                ForEach(0 ..< Self.spots.count, id: \.self) { index in
                    MiloDecorationPiece(decoration: decoration, index: index, s: layout.peaSize * 1.2)
                        .rotationEffect(.degrees(Double(index) * 53))
                        .position(
                            x: layout.size.width * Self.spots[index].0,
                            y: layout.tipY - layout.peaSize * Self.spots[index].1 * 0.72
                        )
                }
            }
            .frame(width: layout.size.width, height: layout.size.height)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}
