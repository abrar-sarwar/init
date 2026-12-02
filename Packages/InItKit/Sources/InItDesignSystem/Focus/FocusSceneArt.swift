import SwiftUI

/// One Milo drawn in a focus scene.
public struct FocusSceneMilo: Identifiable, Sendable {
    public let id: String
    public let name: String
    public let style: MiloStyle
    public let state: MiloAnimationState
    public let isViewer: Bool

    public init(id: String, name: String, style: MiloStyle, state: MiloAnimationState, isViewer: Bool = false) {
        self.id = id
        self.name = name
        self.style = style
        self.state = state
        self.isViewer = isViewer
    }
}

/// The colours of the focus scenes. Flat blocks only. Each environment mixes between a day and a night value as the
/// session goes on, so the picture changes slowly and never needs a gradient.
public enum FocusPalette {
    static func mix(_ a: UInt32, _ b: UInt32, _ t: Double) -> Color {
        let x = ColorValue(hex: a), y = ColorValue(hex: b)
        let t = min(max(t, 0), 1)
        return Color(
            .sRGB,
            red: x.red + (y.red - x.red) * t,
            green: x.green + (y.green - x.green) * t,
            blue: x.blue + (y.blue - x.blue) * t
        )
    }

    static func color(_ hex: UInt32) -> Color {
        ColorValue(hex: hex).color
    }

    static func wall(_ env: FocusEnvironmentLook, dusk: Double) -> Color {
        switch env {
        case .cozy: mix(0xF2E7CF, 0xB7A98C, dusk)
        case .cafe: mix(0xEFE6D2, 0xC8B796, dusk)
        case .rain: mix(0xC9D3CC, 0x8E9C98, dusk)
        case .garden: mix(0xDDEBC9, 0xDDEBC9, 0)
        case .night: mix(0xE6D2B4, 0x2B3447, dusk)
        case .minimal: color(0xF4F1E6)
        }
    }

    static func sky(_ env: FocusEnvironmentLook, dusk: Double) -> Color {
        switch env {
        case .night: dusk < 0.5 ? mix(0xF0A868, 0x7B6FA8, dusk * 2) : mix(0x7B6FA8, 0x151B33, (dusk - 0.5) * 2)
        case .rain: mix(0xAEBBC2, 0x6F7C86, dusk)
        case .garden: color(0xBFE3F0)
        default: mix(0xBFE0EC, 0xF1B27D, dusk)
        }
    }
}

/// A plain-data copy of `FocusEnvironment`'s look, so this module needs nothing from the domain layer.
public enum FocusEnvironmentLook: String, Sendable {
    case cozy
    case cafe
    case rain
    case garden
    case night
    case minimal
}

/// A focus environment with Milo (or several Milos) in it. Drawn in code; the sky, plant and rain follow `dusk` and
/// `growth`. Motion is limited to rain, steam and slow clouds, and stops entirely under Reduce Motion.
public struct FocusSceneView: View {
    private let look: FocusEnvironmentLook
    private let dusk: Double
    private let growth: Double
    private let isBreak: Bool
    private let milos: [FocusSceneMilo]
    private let overflow: Int
    @Environment(\.reducedMotionEnabled) private var reduceMotion
    @Environment(\.colors) private var colors
    @State private var drift = false

    public init(look: FocusEnvironmentLook, dusk: Double, growth: Double, isBreak: Bool, milos: [FocusSceneMilo], overflow: Int = 0) {
        self.look = look
        self.dusk = dusk
        self.growth = growth
        self.isBreak = isBreak
        self.milos = milos
        self.overflow = overflow
    }

    public var body: some View {
        GeometryReader { proxy in
            let w = proxy.size.width, h = proxy.size.height
            ZStack {
                FocusPalette.wall(look, dusk: dusk)
                if look != .minimal {
                    backdrop(w: w, h: h)
                    furniture(w: w, h: h)
                }
                miloRow(w: w, h: h)
                if overflow > 0 {
                    Text("+\(overflow)")
                        .font(.system(size: max(12, w * 0.04), weight: .heavy, design: .rounded))
                        .foregroundStyle(colors.textOnSelected)
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(colors.selected, in: Capsule())
                        .position(x: w * 0.9, y: h * 0.12)
                        .accessibilityLabel("\(overflow) more")
                }
            }
            .frame(width: w, height: h)
            .clipped()
        }
        .onAppear {
            if !reduceMotion {
                drift = true
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spokenDescription)
    }

    private var spokenDescription: String {
        let names = milos.map(\.name).joined(separator: ", ")
        let place: String = switch look {
        case .cozy: "a cozy study room"
        case .cafe: "a matcha café"
        case .rain: "a window with rain"
        case .garden: "a quiet garden"
        case .night: "a study room at \(dusk > 0.6 ? "night" : "dusk")"
        case .minimal: "a plain space"
        }
        return milos.isEmpty ? "Focus scene: \(place)." : "\(names) in \(place)."
    }

    // MARK: Backdrop

    @ViewBuilder private func backdrop(w: CGFloat, h: CGFloat) -> some View {
        switch look {
        case .garden:
            ZStack {
                FocusPalette.sky(look, dusk: dusk)
                hill(color: 0xA9D18E, w: w, h: h, y: 0.62, scale: 1.2, offset: -0.2)
                hill(color: 0x8CC07A, w: w, h: h, y: 0.72, scale: 1.4, offset: 0.25)
                vine(w: w, h: h)
                cloud(w: w, h: h, y: 0.14, size: 0.22, from: 0.1, to: 0.3)
            }
        case .rain:
            window(w: w, h: h, glass: FocusPalette.sky(look, dusk: dusk))
            rain(w: w, h: h)
        case .night:
            window(w: w, h: h, glass: FocusPalette.sky(look, dusk: dusk))
            if dusk > 0.55 {
                stars(w: w, h: h)
            }
            if dusk > 0.45 {
                moon(w: w, h: h)
            }
        case .cozy:
            window(w: w, h: h, glass: FocusPalette.sky(look, dusk: dusk), small: true)
        case .cafe:
            ZStack {
                Rectangle().fill(FocusPalette.color(0xD9C7A3)).frame(height: h * 0.42).position(x: w / 2, y: h * 0.21)
                Circle().fill(FocusPalette.color(0xA7D65F)).frame(width: w * 0.12).position(x: w * 0.2, y: h * 0.16)
                Circle().fill(FocusPalette.color(0x3F7D52)).frame(width: w * 0.08).position(x: w * 0.3, y: h * 0.12)
                RoundedRectangle(cornerRadius: 6).fill(FocusPalette.color(0x3E5B49)).frame(width: w * 0.3, height: h * 0.16).position(
                    x: w * 0.7,
                    y: h * 0.2
                )
                ForEach(0 ..< 3, id: \.self) { i in
                    Capsule().fill(FocusPalette.color(0xF1E9D0)).frame(width: w * 0.2, height: 3).position(
                        x: w * 0.7,
                        y: h * (0.16 + CGFloat(i) * 0.04)
                    )
                }
            }
        case .minimal:
            EmptyView()
        }
    }

    private func window(w: CGFloat, h: CGFloat, glass: Color, small: Bool = false) -> some View {
        let width = w * (small ? 0.34 : 0.62), height = h * (small ? 0.3 : 0.5)
        return ZStack {
            RoundedRectangle(cornerRadius: 10).fill(FocusPalette.color(0x8A6F4D)).frame(width: width + 14, height: height + 14)
            Rectangle().fill(glass).frame(width: width, height: height)
            Rectangle().fill(FocusPalette.color(0x8A6F4D)).frame(width: 5, height: height)
            Rectangle().fill(FocusPalette.color(0x8A6F4D)).frame(width: width, height: 5)
        }
        .position(x: small ? w * 0.25 : w / 2, y: h * (small ? 0.25 : 0.3))
    }

    private func hill(color: UInt32, w: CGFloat, h: CGFloat, y: CGFloat, scale: CGFloat, offset: CGFloat) -> some View {
        Ellipse().fill(FocusPalette.color(color)).frame(width: w * scale, height: h * 0.5)
            .position(x: w * (0.5 + offset), y: h * (y + 0.2))
    }

    private func cloud(w: CGFloat, h: CGFloat, y: CGFloat, size: CGFloat, from: CGFloat, to: CGFloat) -> some View {
        HStack(spacing: -w * size * 0.2) {
            Circle().frame(width: w * size * 0.6)
            Circle().frame(width: w * size * 0.8)
            Circle().frame(width: w * size * 0.55)
        }
        .foregroundStyle(.white.opacity(0.9))
        .position(x: w * (drift ? to : from), y: h * y)
        .animation(reduceMotion ? nil : .easeInOut(duration: 40).repeatForever(autoreverses: true), value: drift)
    }

    private func rain(w: CGFloat, h: CGFloat) -> some View {
        let drops = 14
        return ZStack {
            cloud(w: w, h: h, y: 0.12, size: 0.3, from: 0.3, to: 0.6)
            ForEach(0 ..< drops, id: \.self) { i in
                let x = w * (0.22 + 0.56 * CGFloat((i * 37) % 100) / 100)
                Capsule().fill(.white.opacity(0.55)).frame(width: 2, height: h * 0.05)
                    .position(x: x, y: h * (drift ? 0.52 : 0.1) + CGFloat((i * 53) % 40))
                    .animation(
                        reduceMotion ? nil : .linear(duration: 1.1 + Double(i % 4) * 0.2).repeatForever(autoreverses: false)
                            .delay(Double(i) * 0.07),
                        value: drift
                    )
            }
        }
        .frame(width: w, height: h)
        .mask(Rectangle().frame(width: w * 0.62, height: h * 0.5).position(x: w / 2, y: h * 0.3))
        .allowsHitTesting(false)
    }

    private func stars(w: CGFloat, h: CGFloat) -> some View {
        ZStack {
            ForEach(0 ..< 9, id: \.self) { i in
                Circle().fill(.white.opacity(0.85)).frame(width: i % 3 == 0 ? 4 : 2.5)
                    .position(x: w * (0.26 + 0.48 * CGFloat((i * 29) % 100) / 100), y: h * (0.12 + 0.28 * CGFloat((i * 47) % 100) / 100))
            }
        }
    }

    private func moon(w: CGFloat, h: CGFloat) -> some View {
        Circle().fill(FocusPalette.color(0xF6EFC8)).frame(width: w * 0.08).position(x: w * 0.64, y: h * 0.2)
    }

    private func vine(w: CGFloat, h: CGFloat) -> some View {
        let leaves = Int(2 + growth * 7)
        return ZStack {
            Capsule().fill(FocusPalette.color(0x3F7D52)).frame(width: 5, height: h * 0.5 * CGFloat(0.3 + growth * 0.7))
                .position(x: w * 0.12, y: h * (0.78 - 0.25 * CGFloat(0.3 + growth * 0.7)))
            ForEach(0 ..< leaves, id: \.self) { i in
                Ellipse().fill(FocusPalette.color(i.isMultiple(of: 2) ? 0x5FA85A : 0x7DBF6B)).frame(width: 18, height: 10)
                    .rotationEffect(.degrees(i.isMultiple(of: 2) ? -30 : 30))
                    .position(x: w * (i.isMultiple(of: 2) ? 0.1 : 0.14), y: h * (0.75 - CGFloat(i) * 0.05))
            }
        }
    }

    // MARK: Furniture

    @ViewBuilder private func furniture(w: CGFloat, h: CGFloat) -> some View {
        let floorColor = look == .garden ? FocusPalette.color(0x7DBF6B) : FocusPalette.mix(0xC9A97A, 0x6F5B42, look == .night ? dusk : 0)
        Rectangle().fill(floorColor).frame(height: h * 0.28).position(x: w / 2, y: h * 0.86)
        if look != .garden {
            // The desk, in front of the Milos.
            RoundedRectangle(cornerRadius: 8).fill(FocusPalette.color(0x9C7B52)).frame(width: w * 0.78, height: h * 0.07).position(
                x: w / 2,
                y: h * 0.74
            )
            Rectangle().fill(FocusPalette.color(0x7E6342)).frame(width: w * 0.74, height: h * 0.1).position(x: w / 2, y: h * 0.8)
        } else {
            Ellipse().fill(FocusPalette.color(0xE9DFC4)).frame(width: w * 0.5, height: h * 0.05).position(x: w / 2, y: h * 0.77)
        }
        props(w: w, h: h)
    }

    @ViewBuilder private func props(w: CGFloat, h: CGFloat) -> some View {
        switch look {
        case .cozy, .night:
            lamp(w: w, h: h)
            plant(w: w, h: h, x: 0.86)
            Rectangle().fill(FocusPalette.color(0xC96F4A)).frame(width: w * 0.1, height: h * 0.03).position(x: w * 0.3, y: h * 0.715)
            Rectangle().fill(FocusPalette.color(0x3F7D52)).frame(width: w * 0.08, height: h * 0.025).position(x: w * 0.3, y: h * 0.685)
        case .cafe:
            cup(w: w, h: h)
            plant(w: w, h: h, x: 0.14)
        case .rain:
            cup(w: w, h: h)
        case .garden:
            ForEach(0 ..< 5, id: \.self) { i in
                Circle().fill(FocusPalette.color([0xF28B82, 0xFBD46D, 0xF8F2D8, 0xC7A6E8, 0xF28B82][i])).frame(width: 9)
                    .position(x: w * (0.15 + CGFloat(i) * 0.17), y: h * (0.9 + CGFloat(i % 2) * 0.03))
            }
        case .minimal:
            EmptyView()
        }
    }

    private func lamp(w: CGFloat, h: CGFloat) -> some View {
        ZStack {
            Rectangle().fill(FocusPalette.color(0x5A4A38)).frame(width: 4, height: h * 0.1).position(x: w * 0.14, y: h * 0.67)
            Capsule().fill(FocusPalette.color(0xF4C95D)).frame(width: w * 0.1, height: h * 0.04).position(x: w * 0.14, y: h * 0.61)
            if dusk > 0.3 || look == .night {
                Ellipse().fill(FocusPalette.color(0xF4C95D).opacity(0.22)).frame(width: w * 0.3, height: h * 0.2).position(
                    x: w * 0.16,
                    y: h * 0.7
                )
            }
        }
    }

    private func plant(w: CGFloat, h: CGFloat, x: CGFloat) -> some View {
        let grown = isBreak ? 1 : growth
        let leafCount = Int(2 + grown * 5)
        return ZStack {
            Capsule().fill(FocusPalette.color(0x3F7D52)).frame(width: 4, height: h * 0.14 * CGFloat(0.4 + grown * 0.6))
                .position(x: w * x, y: h * (0.69 - 0.07 * CGFloat(0.4 + grown * 0.6)))
            ForEach(0 ..< leafCount, id: \.self) { i in
                Ellipse().fill(FocusPalette.color(i.isMultiple(of: 2) ? 0x5FA85A : 0x7DBF6B)).frame(width: 20, height: 11)
                    .rotationEffect(.degrees(i.isMultiple(of: 2) ? -35 : 35))
                    .position(x: w * x + (i.isMultiple(of: 2) ? -9 : 9), y: h * (0.66 - CGFloat(i) * 0.022))
            }
            RoundedRectangle(cornerRadius: 4).fill(FocusPalette.color(0xC96F4A)).frame(width: w * 0.08, height: h * 0.05).position(
                x: w * x,
                y: h * 0.7
            )
        }
    }

    private func cup(w: CGFloat, h: CGFloat) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 5).fill(FocusPalette.color(0xF5F0DF)).frame(width: w * 0.075, height: h * 0.05).position(
                x: w * 0.82,
                y: h * 0.7
            )
            Rectangle().fill(FocusPalette.color(0x9BCB5B)).frame(width: w * 0.06, height: 3).position(x: w * 0.82, y: h * 0.683)
            ForEach(0 ..< 2, id: \.self) { i in
                Capsule().fill(.white.opacity(0.6)).frame(width: 3, height: h * 0.04)
                    .position(x: w * (0.805 + CGFloat(i) * 0.03), y: h * (drift ? 0.6 : 0.64))
                    .animation(
                        reduceMotion ? nil : .easeInOut(duration: 2.2).repeatForever(autoreverses: true).delay(Double(i) * 0.5),
                        value: drift
                    )
            }
        }
    }

    // MARK: Milos

    private func positions(count: Int, w: CGFloat, h: CGFloat) -> [(CGPoint, CGFloat)] {
        let base = min(w, h) * 0.34
        switch count {
        case 0: return []
        case 1: return [(CGPoint(x: w * 0.5, y: h * 0.58), base * 1.15)]
        case 2: return [(CGPoint(x: w * 0.34, y: h * 0.6), min(base, w * 0.3)), (CGPoint(x: w * 0.66, y: h * 0.6), min(base, w * 0.3))]
        case 3: return [
                (CGPoint(x: w * 0.25, y: h * 0.6), min(base * 0.85, w * 0.24)),
                (CGPoint(x: w * 0.5, y: h * 0.55), min(base * 0.85, w * 0.24)),
                (CGPoint(x: w * 0.75, y: h * 0.6), min(base * 0.85, w * 0.24))
            ]
        case 4: return (0 ..< 4).map { (
                CGPoint(x: w * (0.18 + 0.213 * CGFloat($0)), y: h * ($0.isMultiple(of: 2) ? 0.6 : 0.55)),
                base * 0.72
            ) }
        default:
            // Two staggered rows: the front row sits low, the back row stands between its Milos and a little higher.
            let front = (count + 1) / 2, back = count - front
            let frontX: [CGFloat] = front == 3 ? [0.2, 0.5, 0.8] : (front == 2 ? [0.33, 0.67] : [0.5])
            let backX: [CGFloat] = back == 3 ? [0.1, 0.5, 0.9] : (back == 2 ? [0.35, 0.65] : [0.5])
            let size = base * 0.56
            return backX.prefix(back).map { (CGPoint(x: w * $0, y: h * 0.4), size) } + frontX.prefix(front).map { (
                CGPoint(x: w * $0, y: h * 0.62),
                size
            ) }
        }
    }

    private func miloRow(w: CGFloat, h: CGFloat) -> some View {
        let spots = positions(count: milos.count, w: w, h: h)
        return ZStack {
            ForEach(Array(zip(milos, spots)), id: \.0.id) { milo, spot in
                MiloAvatarView(
                    state: milo.state,
                    size: spot.1,
                    style: milo.style,
                    animated: false,
                    seed: milo.id.hashValue,
                    grounded: false,
                    seated: true
                )
                .position(spot.0)
                .transition(.scale(scale: 0.2).combined(with: .opacity))
                .accessibilityHidden(true)
            }
        }
        // Someone arriving or leaving pops in or out; with Reduce Motion they just appear.
        .animation(reduceMotion ? nil : .spring(duration: 0.55, bounce: 0.3), value: milos.map(\.id))
    }
}
