import SwiftUI

/// Original vector artwork for circle pictures. Every emblem is a flat, filled glyph drawn on a
/// 1×1 grid with rounded joins, so the set reads as one family at any size. No gradients, no
/// emoji, no bitmap assets. Ids match `InItCore.CircleEmblemCatalog`.
public enum CircleArt {
    /// Default pea-pod palette. Flat forest green and pea green; dark mode swaps to lighter greens
    /// on a deep ground so the pod keeps its contrast.
    public struct PodPalette: Sendable {
        public let ground: Color
        public let pod: Color
        public let inner: Color
        public let pea: Color

        public static func resolve(dark: Bool) -> PodPalette {
            dark
                ? PodPalette(
                    ground: ColorValue(hex: 0x15251C).color,
                    pod: ColorValue(hex: 0x4E9A5E).color,
                    inner: ColorValue(hex: 0x2A5A3A).color,
                    pea: ColorValue(hex: 0xB9E27E).color
                )
                : PodPalette(
                    ground: ColorValue(hex: 0xE3F1D6).color,
                    pod: ColorValue(hex: 0x1F4D36).color,
                    inner: ColorValue(hex: 0x3F7D52).color,
                    pea: ColorValue(hex: 0xA7D65F).color
                )
        }
    }

    // MARK: Geometry helpers (unit space)

    private static func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        CGPoint(x: x, y: y)
    }

    /// A pointed leaf between two points. `bulge` is the half-width at the middle.
    static func lens(from a: CGPoint, to b: CGPoint, bulge: CGFloat) -> Path {
        let dx = b.x - a.x, dy = b.y - a.y
        let length = max((dx * dx + dy * dy).squareRoot(), 0.0001)
        let nx = -dy / length, ny = dx / length
        let k = bulge * 1.34
        var path = Path()
        path.move(to: a)
        path.addCurve(
            to: b,
            control1: pt(a.x + dx * 0.25 + nx * k, a.y + dy * 0.25 + ny * k),
            control2: pt(a.x + dx * 0.75 + nx * k, a.y + dy * 0.75 + ny * k)
        )
        path.addCurve(
            to: a,
            control1: pt(a.x + dx * 0.75 - nx * k, a.y + dy * 0.75 - ny * k),
            control2: pt(a.x + dx * 0.25 - nx * k, a.y + dy * 0.25 - ny * k)
        )
        path.closeSubpath()
        return path
    }

    private static func polygon(_ points: [CGPoint]) -> Path {
        var path = Path()
        path.addLines(points)
        path.closeSubpath()
        return path
    }

    private static func rrect(_ x0: CGFloat, _ y0: CGFloat, _ x1: CGFloat, _ y1: CGFloat, _ r: CGFloat) -> Path {
        Path(roundedRect: CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0), cornerRadius: r, style: .continuous)
    }

    private static func circle(_ cx: CGFloat, _ cy: CGFloat, _ r: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2))
    }

    private static func line(_ points: [CGPoint]) -> Path {
        var path = Path()
        path.addLines(points)
        return path
    }

    private static func star() -> Path {
        var points: [CGPoint] = []
        for i in 0 ..< 10 {
            let radius: CGFloat = i.isMultiple(of: 2) ? 0.34 : 0.15
            let angle = -CGFloat.pi / 2 + CGFloat(i) * .pi / 5
            points.append(pt(0.5 + cos(angle) * radius, 0.54 + sin(angle) * radius))
        }
        return polygon(points)
    }

    // MARK: Pod

    /// The pod lies at a slight angle so it reads as a pod, not a lens.
    private static let podTilt = Angle.degrees(-32)

    private static func podTransform(in size: CGSize) -> (Path) -> Path {
        let t = CGAffineTransform(translationX: size.width / 2, y: size.height / 2)
            .rotated(by: CGFloat(podTilt.radians))
            .translatedBy(x: -size.width / 2, y: -size.height / 2)
        return { $0.applying(t) }
    }

    private static let podOuter = lens(from: pt(0.1, 0.5), to: pt(0.9, 0.5), bulge: 0.215)
    private static let podInner = lens(from: pt(0.17, 0.5), to: pt(0.83, 0.5), bulge: 0.165)
    private static let podStem = line([pt(0.12, 0.47), pt(0.05, 0.4)])

    private static func drawPod(
        in context: inout GraphicsContext,
        size: CGSize,
        pod: Color,
        inner: Color,
        pea: Color,
        peaOverInner: Bool = true
    ) {
        let place = podTransform(in: size)
        func scaled(_ path: Path) -> Path {
            place(path.applying(CGAffineTransform(scaleX: size.width, y: size.height)))
        }
        context.fill(scaled(podOuter), with: .color(pod))
        context.stroke(scaled(podStem), with: .color(pod), style: StrokeStyle(lineWidth: size.width * 0.055, lineCap: .round))
        context.fill(scaled(podInner), with: .color(inner))
        for x in [0.32, 0.5, 0.68] {
            context.fill(scaled(circle(CGFloat(x), 0.5, 0.093)), with: .color(pea))
        }
    }

    /// The InIt pea pod: three peas in one pod.
    public static func drawDefaultPod(in context: inout GraphicsContext, size: CGSize, palette: PodPalette) {
        context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(palette.ground))
        var inset = context
        inset.translateBy(x: size.width * 0.06, y: size.height * 0.06)
        drawPod(
            in: &inset,
            size: CGSize(width: size.width * 0.88, height: size.height * 0.88),
            pod: palette.pod,
            inner: palette.inner,
            pea: palette.pea
        )
    }

    // MARK: Emblems

    private enum Piece {
        case fill(Path)
        case cut(Path)
        case stroke(Path, width: CGFloat)
        case cutStroke(Path, width: CGFloat)
    }

    private static func pieces(for id: String) -> [Piece] {
        switch id {
        case "sprout":
            return [
                .stroke(line([pt(0.5, 0.82), pt(0.5, 0.46)]), width: 0.07),
                .fill(lens(from: pt(0.5, 0.58), to: pt(0.2, 0.34), bulge: 0.12)),
                .fill(lens(from: pt(0.5, 0.5), to: pt(0.8, 0.2), bulge: 0.14)),
            ]
        case "leaf":
            return [
                .fill(lens(from: pt(0.22, 0.78), to: pt(0.78, 0.22), bulge: 0.22)),
                .cutStroke(line([pt(0.3, 0.7), pt(0.62, 0.38)]), width: 0.04),
            ]
        case "mountain":
            return [
                .fill(polygon([pt(0.1, 0.78), pt(0.4, 0.26), pt(0.7, 0.78)])),
                .fill(polygon([pt(0.5, 0.78), pt(0.68, 0.5), pt(0.9, 0.78)])),
                .cut(polygon([pt(0.4, 0.26), pt(0.33, 0.39), pt(0.4, 0.36), pt(0.46, 0.4), pt(0.47, 0.37)])),
            ]
        case "book":
            return [
                .fill(rrect(0.12, 0.3, 0.47, 0.74, 0.04)),
                .fill(rrect(0.53, 0.3, 0.88, 0.74, 0.04)),
                .cutStroke(line([pt(0.19, 0.42), pt(0.4, 0.42)]), width: 0.035),
                .cutStroke(line([pt(0.19, 0.53), pt(0.4, 0.53)]), width: 0.035),
                .cutStroke(line([pt(0.6, 0.42), pt(0.81, 0.42)]), width: 0.035),
                .cutStroke(line([pt(0.6, 0.53), pt(0.81, 0.53)]), width: 0.035),
            ]
        case "dumbbell":
            return [
                .stroke(line([pt(0.28, 0.5), pt(0.72, 0.5)]), width: 0.07),
                .fill(rrect(0.2, 0.3, 0.32, 0.7, 0.05)),
                .fill(rrect(0.68, 0.3, 0.8, 0.7, 0.05)),
                .fill(rrect(0.1, 0.38, 0.19, 0.62, 0.04)),
                .fill(rrect(0.81, 0.38, 0.9, 0.62, 0.04)),
            ]
        case "bolt":
            return [
                .fill(polygon([pt(0.58, 0.1), pt(0.28, 0.54), pt(0.47, 0.54), pt(0.4, 0.9), pt(0.72, 0.43), pt(0.52, 0.43)])),
                .stroke(
                    polygon([pt(0.58, 0.1), pt(0.28, 0.54), pt(0.47, 0.54), pt(0.4, 0.9), pt(0.72, 0.43), pt(0.52, 0.43)]),
                    width: 0.03
                ),
            ]
        case "star":
            return [.fill(star()), .stroke(star(), width: 0.04)]
        case "headphones":
            var band = Path()
            band.addArc(center: pt(0.5, 0.54), radius: 0.3, startAngle: .degrees(180), endAngle: .degrees(360), clockwise: false)
            return [
                .stroke(band, width: 0.07),
                .fill(rrect(0.16, 0.5, 0.33, 0.78, 0.07)),
                .fill(rrect(0.67, 0.5, 0.84, 0.78, 0.07)),
            ]
        case "camera":
            return [
                .fill(rrect(0.36, 0.22, 0.64, 0.4, 0.05)),
                .fill(rrect(0.12, 0.3, 0.88, 0.76, 0.09)),
                .cut(circle(0.5, 0.53, 0.17)),
                .fill(circle(0.5, 0.53, 0.09)),
            ]
        case "controller":
            return [
                .fill(rrect(0.1, 0.32, 0.9, 0.68, 0.17)),
                .fill(rrect(0.16, 0.52, 0.36, 0.78, 0.09)),
                .fill(rrect(0.64, 0.52, 0.84, 0.78, 0.09)),
                .cutStroke(line([pt(0.3, 0.44), pt(0.3, 0.6)]), width: 0.045),
                .cutStroke(line([pt(0.22, 0.52), pt(0.38, 0.52)]), width: 0.045),
                .cut(circle(0.67, 0.47, 0.04)),
                .cut(circle(0.76, 0.55, 0.04)),
            ]
        case "code":
            return [
                .stroke(line([pt(0.34, 0.32), pt(0.15, 0.5), pt(0.34, 0.68)]), width: 0.07),
                .stroke(line([pt(0.66, 0.32), pt(0.85, 0.5), pt(0.66, 0.68)]), width: 0.07),
                .stroke(line([pt(0.57, 0.28), pt(0.43, 0.72)]), width: 0.06),
            ]
        default:
            return []
        }
    }

    public static func drawEmblem(
        id: String,
        in context: inout GraphicsContext,
        size: CGSize,
        foreground: Color,
        cutout: Color
    ) {
        if id == "pod" || pieces(for: id).isEmpty {
            drawPod(in: &context, size: size, pod: foreground, inner: cutout, pea: foreground)
            return
        }
        let scale = CGAffineTransform(scaleX: size.width, y: size.height)
        let stroke: (CGFloat) -> StrokeStyle = {
            StrokeStyle(lineWidth: $0 * size.width, lineCap: .round, lineJoin: .round)
        }
        for piece in pieces(for: id) {
            switch piece {
            case let .fill(path):
                context.fill(path.applying(scale), with: .color(foreground))
            case let .cut(path):
                context.fill(path.applying(scale), with: .color(cutout))
            case let .stroke(path, width):
                context.stroke(path.applying(scale), with: .color(foreground), style: stroke(width))
            case let .cutStroke(path, width):
                context.stroke(path.applying(scale), with: .color(cutout), style: stroke(width))
            }
        }
    }

    // MARK: Patterns

    public static func drawPattern(id: String?, in context: inout GraphicsContext, size: CGSize, color: Color) {
        let tint = color.opacity(0.16)
        let w = size.width, h = size.height
        switch id {
        case "dots":
            let step = w / 7
            for row in 0 ... 7 {
                for col in 0 ... 7 {
                    let x = CGFloat(col) * step + (row.isMultiple(of: 2) ? 0 : step / 2)
                    let y = CGFloat(row) * step
                    context.fill(
                        Path(ellipseIn: CGRect(x: x - w * 0.02, y: y - w * 0.02, width: w * 0.04, height: w * 0.04)),
                        with: .color(tint)
                    )
                }
            }
        case "rings":
            for i in 1 ... 4 {
                let r = w * 0.14 * CGFloat(i)
                context.stroke(
                    Path(ellipseIn: CGRect(x: w / 2 - r, y: h / 2 - r, width: r * 2, height: r * 2)),
                    with: .color(tint),
                    lineWidth: w * 0.035
                )
            }
        case "rays":
            for i in 0 ..< 12 {
                let a0 = Angle.degrees(Double(i) * 30).radians
                let a1 = Angle.degrees(Double(i) * 30 + 15).radians
                var wedge = Path()
                wedge.move(to: CGPoint(x: w / 2, y: h / 2))
                wedge.addLine(to: CGPoint(x: w / 2 + cos(a0) * w, y: h / 2 + sin(a0) * w))
                wedge.addLine(to: CGPoint(x: w / 2 + cos(a1) * w, y: h / 2 + sin(a1) * w))
                wedge.closeSubpath()
                context.fill(wedge, with: .color(tint))
            }
        case "waves":
            for i in 0 ..< 5 {
                var wave = Path()
                let y = h * (0.12 + CGFloat(i) * 0.2)
                wave.move(to: CGPoint(x: 0, y: y))
                var x: CGFloat = 0
                while x < w {
                    wave.addQuadCurve(
                        to: CGPoint(x: x + w / 4, y: y),
                        control: CGPoint(x: x + w / 8, y: y - h * 0.07 * (i.isMultiple(of: 2) ? 1 : -1))
                    )
                    x += w / 4
                }
                context.stroke(wave, with: .color(tint), lineWidth: w * 0.03)
            }
        default:
            break
        }
    }
}

// MARK: - Views

/// The default circle picture: three peas in a pod. Adapts to light and dark appearance.
public struct DefaultCircleArtView: View {
    @Environment(\.colorScheme) private var scheme

    public init() {}

    public var body: some View {
        let palette = CircleArt.PodPalette.resolve(dark: scheme == .dark)
        Canvas { context, size in
            CircleArt.drawDefaultPod(in: &context, size: size, palette: palette)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

/// A customised emblem on a coloured ground with an optional pattern.
public struct CircleEmblemArtView: View {
    private let emblemID: String
    private let background: Color
    private let foreground: Color
    private let patternID: String?

    public init(emblemID: String, background: Color, foreground: Color, patternID: String?) {
        self.emblemID = emblemID
        self.background = background
        self.foreground = foreground
        self.patternID = patternID
    }

    public var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(background))
            CircleArt.drawPattern(id: patternID, in: &context, size: size, color: foreground)
            var art = context
            art.translateBy(x: size.width * 0.1, y: size.height * 0.1)
            CircleArt.drawEmblem(
                id: emblemID,
                in: &art,
                size: CGSize(width: size.width * 0.8, height: size.height * 0.8),
                foreground: foreground,
                cutout: background
            )
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

/// Letters on a coloured ground with an optional pattern.
public struct CircleInitialsArtView: View {
    private let text: String
    private let background: Color
    private let foreground: Color
    private let patternID: String?

    public init(text: String, background: Color, foreground: Color, patternID: String?) {
        self.text = text
        self.background = background
        self.foreground = foreground
        self.patternID = patternID
    }

    public var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            ZStack {
                background
                Canvas { context, size in
                    CircleArt.drawPattern(id: patternID, in: &context, size: size, color: foreground)
                }
                Text(text)
                    .font(.system(size: side * (text.count > 2 ? 0.30 : 0.38), weight: .heavy, design: .rounded))
                    .foregroundStyle(foreground)
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}
