import SwiftUI

/// The app icon, drawn live: two friends on a dark green tile, their bodies one infinity loop, with
/// three little rays above them. Drawn as shapes, not a picture, so it can move.
///
/// Three stages, each 0 to 1, all animatable with ordinary `withAnimation`:
/// - `drawn`: the loop draws itself in and the heads and rays pop on.
/// - `merge`: the loop pulls in to its crossing and the two heads slide together into one lime circle.
/// - `release`: the tile fades away, the rays burst outward, and the joined head fades, leaving room
///   for whatever takes its place at `mergePoint` (in the welcome, Milo).
///
/// The colours are the icon's own and fixed, like any logo: they don't follow the theme.
public struct BrandMark: View {
    private let drawn: Double
    private let merge: Double
    private let release: Double
    private let showsTile: Bool

    /// Its size on the splash and at the start of the welcome, which pick up from each other.
    public static let introSide: CGFloat = 200

    /// Where the two heads meet, in the mark's unit square (0...1 on both axes).
    public static let mergePoint = UnitPoint(x: 0.545, y: 0.43)

    /// - Parameter showsTile: `false` draws the mark alone, straight on the page, with no rounded tile.
    public init(drawn: Double = 1, merge: Double = 0, release: Double = 0, showsTile: Bool = true) {
        self.drawn = drawn
        self.merge = merge
        self.release = release
        self.showsTile = showsTile
    }

    private static let tileTop = ColorValue(hex: 0x21402A).color
    private static let tileBottom = ColorValue(hex: 0x15301B).color
    private static let tileSwoosh = ColorValue(hex: 0x2A4D2E).color
    private static let cream = ColorValue(hex: 0xF7F1E4).color
    private static let lime = ColorValue(hex: 0xC6E25A).color

    public var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            ZStack {
                if showsTile {
                    tile(side)
                        .opacity(1 - release)
                        .scaleEffect(1 + 0.12 * release)
                }
                InfinityStroke()
                    .trim(from: 0.5 * merge, to: max(0.5 * merge, drawn - 0.5 * merge))
                    .stroke(
                        LinearGradient(
                            stops: [
                                .init(color: Self.cream, location: 0.38),
                                .init(color: Self.lime, location: 0.6)
                            ],
                            startPoint: .leading,
                            endPoint: .trailing
                        ),
                        style: StrokeStyle(lineWidth: side * 0.088, lineCap: .round, lineJoin: .round)
                    )
                    .opacity(1 - merge)
                rays(side)
                heads(side)
            }
            .frame(width: side, height: side)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityElement()
        .accessibilityLabel("InIt")
    }

    private func tile(_ side: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: side * 0.2237, style: .continuous)
        return shape
            .fill(LinearGradient(colors: [Self.tileTop, Self.tileBottom], startPoint: .top, endPoint: .bottom))
            .overlay {
                // The soft lighter hill along the bottom, as on the icon.
                Ellipse()
                    .fill(Self.tileSwoosh)
                    .frame(width: side * 1.3, height: side * 0.5)
                    .offset(x: side * 0.35, y: side * 0.56)
                    .clipShape(shape)
            }
            .shadow(color: .black.opacity(0.35), radius: side * 0.06, y: side * 0.03)
    }

    private func heads(_ side: CGFloat) -> some View {
        let meet = CGPoint(x: Self.mergePoint.x * side, y: Self.mergePoint.y * side)
        let pop = min(1, max(0, (drawn - 0.25) / 0.5))
        let cream = CGPoint(x: 0.33 * side, y: 0.41 * side)
        let lime = CGPoint(x: 0.76 * side, y: 0.37 * side)
        return ZStack {
            Circle()
                .fill(merge > 0.5 ? Self.lime : Self.cream)
                .frame(width: side * (0.186 + 0.06 * merge), height: side * (0.186 + 0.06 * merge))
                .position(mix(cream, meet, merge))
            Circle()
                .fill(Self.lime)
                .frame(width: side * (0.18 + 0.066 * merge), height: side * (0.18 + 0.066 * merge))
                .position(mix(lime, meet, merge))
        }
        .scaleEffect(pop)
        .opacity(1 - release)
    }

    private func rays(_ side: CGFloat) -> some View {
        let pop = min(1, max(0, (drawn - 0.55) / 0.45))
        let rays: [(x: CGFloat, y: CGFloat, angle: Double)] = [(0.445, 0.225, -42), (0.545, 0.175, -4), (0.655, 0.205, 36)]
        let meet = CGPoint(x: Self.mergePoint.x * side, y: Self.mergePoint.y * side)
        return ZStack {
            ForEach(rays.indices, id: \.self) { index in
                let ray = rays[index]
                let base = CGPoint(x: ray.x * side, y: ray.y * side)
                // On release each ray flies out along its own line away from the joined head.
                let out = CGPoint(x: base.x + (base.x - meet.x) * 1.6 * release, y: base.y + (base.y - meet.y) * 1.6 * release)
                Capsule()
                    .fill(Self.lime)
                    .frame(width: side * 0.046, height: side * 0.135)
                    .rotationEffect(.degrees(ray.angle))
                    .scaleEffect(pop)
                    .position(out)
            }
        }
        .opacity(1 - release)
    }

    private func mix(_ a: CGPoint, _ b: CGPoint, _ t: Double) -> CGPoint {
        CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
    }
}

/// The two bodies as one stroke: from the open end of the left (cream) loop, round it, through the
/// crossing, round the right (lime) loop, to its open end. Unit square, scaled to the frame.
struct InfinityStroke: Shape {
    func path(in rect: CGRect) -> Path {
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * rect.width, y: rect.minY + y * rect.height)
        }
        var path = Path()
        path.move(to: p(0.43, 0.66))
        path.addCurve(to: p(0.24, 0.585), control1: p(0.38, 0.61), control2: p(0.31, 0.585))
        path.addCurve(to: p(0.075, 0.72), control1: p(0.14, 0.585), control2: p(0.075, 0.645))
        path.addCurve(to: p(0.25, 0.85), control1: p(0.075, 0.8), control2: p(0.15, 0.85))
        path.addCurve(to: p(0.5, 0.72), control1: p(0.36, 0.85), control2: p(0.43, 0.785))
        path.addCurve(to: p(0.76, 0.55), control1: p(0.58, 0.64), control2: p(0.66, 0.55))
        path.addCurve(to: p(0.935, 0.7), control1: p(0.87, 0.55), control2: p(0.935, 0.615))
        path.addCurve(to: p(0.74, 0.85), control1: p(0.935, 0.79), control2: p(0.85, 0.85))
        path.addCurve(to: p(0.55, 0.77), control1: p(0.65, 0.85), control2: p(0.59, 0.805))
        return path
    }
}

#if os(iOS)
    #Preview("Brand mark") {
        VStack(spacing: 24) {
            BrandMark().frame(width: 220)
            HStack {
                BrandMark(merge: 0.5).frame(width: 110)
                BrandMark(merge: 1).frame(width: 110)
                BrandMark(merge: 1, release: 0.6).frame(width: 110)
            }
        }
        .padding()
    }
#endif
