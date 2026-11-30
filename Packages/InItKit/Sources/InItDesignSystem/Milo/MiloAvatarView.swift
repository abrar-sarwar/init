import SwiftUI

/// Mood vocabulary shared with any renderer. Mirrors `InItCore.MiloMood` by raw value so the
/// design system stays free of domain imports.
public enum MiloExpression: String, Sendable, CaseIterable {
    case happy
    case thinking
    case cheering
    case sleepy
}

/// Free looks for Milo. Ids are stored in the user's profile; unknown ids fall back to classic.
public struct MiloStyle: Sendable, Hashable {
    public struct BodyColor: Sendable, Hashable, Identifiable {
        public let id: String
        public let name: String
        public let top: ColorValue
        public let bottom: ColorValue
    }

    public enum Outfit: String, Sendable, CaseIterable, Identifiable {
        case classic
        case cozy
        case scholar
        case gym
        case explorer
        public var id: String {
            rawValue
        }

        public var name: String {
            rawValue.capitalized
        }
    }

    public enum Accessory: String, Sendable, CaseIterable, Identifiable {
        case none
        case bow
        case star
        case leaf
        case headphones
        public var id: String {
            rawValue
        }

        public var name: String {
            self == .none ? "None" : rawValue.capitalized
        }
    }

    public static let bodyColors: [BodyColor] = [
        BodyColor(id: "matcha", name: "Matcha", top: ColorValue(hex: 0xA9D1A6), bottom: ColorValue(hex: 0x6FA06E)),
        BodyColor(id: "peach", name: "Peach", top: ColorValue(hex: 0xF7C4A5), bottom: ColorValue(hex: 0xE2926E)),
        BodyColor(id: "lilac", name: "Lilac", top: ColorValue(hex: 0xCFC0F0), bottom: ColorValue(hex: 0x9A84D6)),
        BodyColor(id: "sky", name: "Sky", top: ColorValue(hex: 0xA9D8E6), bottom: ColorValue(hex: 0x5FA8BE)),
        BodyColor(id: "butter", name: "Butter", top: ColorValue(hex: 0xF6E3A1), bottom: ColorValue(hex: 0xE0BE55)),
        BodyColor(id: "berry", name: "Berry", top: ColorValue(hex: 0xF0A9C0), bottom: ColorValue(hex: 0xD06A8E)),
    ]

    public var body: BodyColor
    public var outfit: Outfit
    public var accessory: Accessory

    public init(colorID: String = "matcha", outfitID: String = "classic", accessoryID: String = "none") {
        body = Self.bodyColors.first { $0.id == colorID } ?? Self.bodyColors[0]
        outfit = Outfit(rawValue: outfitID) ?? .classic
        accessory = Accessory(rawValue: accessoryID) ?? .none
    }

    public static let classic = MiloStyle()
}

/// ⚠️ PROVISIONAL MASCOT ⚠️
///
/// A shape-based Milo: rounded body, expressive eyes, simple face, outfits and accessories.
/// The final mascot (likely a Rive animation) replaces the body of this view without touching
/// call sites. Keep the public API stable.
public struct MiloAvatarView: View {
    private let expression: MiloExpression
    private let size: CGFloat
    private let style: MiloStyle
    @Environment(\.colors) private var colors
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var breathing = false
    @State private var blink = false

    public init(expression: MiloExpression = .happy, size: CGFloat = 120, style: MiloStyle = .classic) {
        self.expression = expression
        self.size = size
        self.style = style
    }

    private var ink: Color {
        ColorValue(hex: 0x1F2A22).color
    }

    public var body: some View {
        ZStack {
            // Body
            RoundedRectangle(cornerRadius: size * 0.42, style: .continuous)
                .fill(LinearGradient(colors: [style.body.top.color, style.body.bottom.color], startPoint: .top, endPoint: .bottom))
                .frame(width: size, height: size * 0.92)
                .overlay(alignment: .top) {
                    // soft highlight
                    Ellipse().fill(Color.white.opacity(0.28)).frame(width: size * 0.5, height: size * 0.16).offset(y: size * 0.07)
                }
            outfit
            // Cheeks
            HStack(spacing: size * 0.42) {
                Circle().fill(Color.pink.opacity(0.35)).frame(width: size * 0.14)
                Circle().fill(Color.pink.opacity(0.35)).frame(width: size * 0.14)
            }
            .offset(y: size * 0.12)
            // Eyes
            HStack(spacing: size * 0.22) {
                eye
                eye
            }
            .offset(y: -size * 0.06)
            if style.outfit == .scholar {
                glasses
            }
            // Mouth
            mouth.offset(y: size * 0.16)
            accessory
        }
        .frame(width: size * 1.15, height: size * 1.15)
        .scaleEffect(breathing ? 1.03 : 1)
        .rotationEffect(.degrees(expression == .cheering && breathing ? 3 : 0))
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(Motion.gentleLoop(reduceMotion: reduceMotion)) { breathing = true }
        }
        .task(id: reduceMotion) {
            guard !reduceMotion else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3.4))
                withAnimation(.easeInOut(duration: 0.12)) { blink = true }
                try? await Task.sleep(for: .milliseconds(140))
                withAnimation(.easeInOut(duration: 0.12)) { blink = false }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Milo, your companion")
        .accessibilityValue(expression.rawValue)
    }

    @ViewBuilder private var eye: some View {
        switch expression {
        case .sleepy:
            Capsule().fill(ink).frame(width: size * 0.12, height: size * 0.03)
        case .cheering:
            Image(systemName: "sparkle").font(.system(size: size * 0.13, weight: .bold)).foregroundStyle(ink)
        case .happy, .thinking:
            ZStack {
                Circle().fill(ink).frame(width: size * 0.11, height: blink ? size * 0.015 : size * 0.11)
                if !blink {
                    Circle().fill(Color.white).frame(width: size * 0.035).offset(x: size * 0.018, y: -size * 0.02)
                }
            }
            .offset(x: expression == .thinking ? size * 0.015 : 0, y: expression == .thinking ? -size * 0.015 : 0)
        }
    }

    @ViewBuilder private var mouth: some View {
        switch expression {
        case .happy:
            Smile().stroke(ink, style: StrokeStyle(lineWidth: size * 0.035, lineCap: .round)).frame(width: size * 0.2, height: size * 0.09)
        case .cheering:
            Smile().fill(ink).frame(width: size * 0.2, height: size * 0.11)
        case .thinking:
            Capsule().fill(ink).frame(width: size * 0.1, height: size * 0.035).offset(x: size * 0.05)
        case .sleepy:
            Circle().fill(ink).frame(width: size * 0.06)
        }
    }

    private var glasses: some View {
        HStack(spacing: size * 0.04) {
            Circle().strokeBorder(ink, lineWidth: size * 0.022).frame(width: size * 0.2)
            Circle().strokeBorder(ink, lineWidth: size * 0.022).frame(width: size * 0.2)
        }
        .offset(y: -size * 0.06)
    }

    @ViewBuilder private var outfit: some View {
        switch style.outfit {
        case .classic, .scholar:
            EmptyView()
        case .cozy:
            // scarf
            Capsule().fill(ColorValue(hex: 0xD9805A).color).frame(width: size * 0.8, height: size * 0.13).offset(y: size * 0.33)
            RoundedRectangle(cornerRadius: size * 0.04).fill(ColorValue(hex: 0xC56B46).color).frame(width: size * 0.14, height: size * 0.24)
                .offset(
                    x: size * 0.2,
                    y: size * 0.42
                )
        case .gym:
            // headband
            Capsule().fill(ColorValue(hex: 0xE2706B).color).frame(width: size * 0.9, height: size * 0.09).offset(y: -size * 0.27)
        case .explorer:
            // hat
            Ellipse().fill(ColorValue(hex: 0x8A6B4A).color).frame(width: size * 0.95, height: size * 0.16).offset(y: -size * 0.4)
            RoundedRectangle(cornerRadius: size * 0.12).fill(ColorValue(hex: 0xA5825C).color).frame(width: size * 0.5, height: size * 0.24)
                .offset(y: -size * 0.5)
        }
    }

    @ViewBuilder private var accessory: some View {
        switch style.accessory {
        case .none: EmptyView()
        case .bow: Image(systemName: "bowtie.fill").font(.system(size: size * 0.2)).foregroundStyle(ColorValue(hex: 0xD06A8E).color)
            .offset(y: size * 0.36)
        case .star: Image(systemName: "star.fill").font(.system(size: size * 0.2)).foregroundStyle(ColorValue(hex: 0xE5B65A).color).offset(
                x: size * 0.4,
                y: -size * 0.38
            )
        case .leaf: Image(systemName: "leaf.fill").font(.system(size: size * 0.22)).foregroundStyle(ColorValue(hex: 0x4F9D69).color)
            .rotationEffect(.degrees(-30)).offset(y: -size * 0.52)
        case .headphones: Image(systemName: "headphones").font(.system(size: size * 0.62, weight: .semibold)).foregroundStyle(ink)
            .offset(y: -size * 0.2)
        }
    }
}

private struct Smile: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY), control: CGPoint(x: rect.midX, y: rect.maxY * 2))
        return path
    }
}

#if os(iOS)
    #Preview("Milo looks") {
        VStack(spacing: Spacing.lg) {
            HStack { ForEach(MiloExpression.allCases, id: \.self) { MiloAvatarView(expression: $0, size: 64) } }
            HStack {
                ForEach(MiloStyle.Outfit.allCases) { MiloAvatarView(size: 56, style: MiloStyle(colorID: "peach", outfitID: $0.rawValue)) }
            }
            HStack { ForEach(MiloStyle.Accessory.allCases) { MiloAvatarView(
                size: 56,
                style: MiloStyle(colorID: "lilac", accessoryID: $0.rawValue)
            ) } }
        }
        .padding()
        .theme(.matcha)
    }
#endif
