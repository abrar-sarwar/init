import SwiftUI

/// ⚠️ PROVISIONAL MASCOT ⚠️
///
/// A shape-based Milo: rounded body, expressive eyes, small feet, simple face, and a wardrobe drawn
/// on top of the same silhouette. The final mascot (likely a Rive animation) replaces the drawing
/// in this file and `MiloWardrobeLayers.swift` without touching call sites: everything a renderer
/// needs is in `MiloStyle` (what Milo wears) and `MiloPose` (what Milo is doing).
public struct MiloAvatarView: View {
    private let state: MiloAnimationState
    private let size: CGFloat
    private let explicitStyle: MiloStyle?
    private let showsBackdrop: Bool
    private let animated: Bool
    @Environment(\.miloStyle) private var environmentStyle
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var breathing = false
    @State private var moving = false
    @State private var blink = false

    /// - Parameter style: `nil` wears the signed-in user's Milo from the environment.
    public init(expression: MiloExpression = .happy, size: CGFloat = 120, style: MiloStyle? = nil) {
        state = expression.animationState
        self.size = size
        explicitStyle = style
        showsBackdrop = false
        animated = true
    }

    /// - Parameter animated: pass `false` for grids of many small Milos (wardrobe tiles, lists).
    public init(
        state: MiloAnimationState,
        size: CGFloat = 120,
        style: MiloStyle? = nil,
        showsBackdrop: Bool = false,
        animated: Bool = true
    ) {
        self.state = state
        self.size = size
        explicitStyle = style
        self.showsBackdrop = showsBackdrop
        self.animated = animated
    }

    private var still: Bool {
        reduceMotion || !animated
    }

    private var style: MiloStyle {
        explicitStyle ?? environmentStyle
    }

    /// The user's resting face replaces neutral states only; a celebration is still a celebration.
    private var shownState: MiloAnimationState {
        (state.isNeutral ? style.resting : nil) ?? state
    }

    private var ink: Color {
        ColorValue(hex: 0x1F2A22).color
    }

    private struct LoopKey: Hashable {
        let state: MiloAnimationState
        let reduceMotion: Bool
    }

    public var body: some View {
        let style = style
        let pose = MiloPose(shownState)
        let side = size * (showsBackdrop && style.backdrop != .none ? 1.6 : 1.15)
        ZStack {
            if showsBackdrop {
                MiloBackdropView(backdrop: style.backdrop, s: size)
            }
            figure(style: style, pose: pose)
                .scaleEffect(breathing && !still ? 1.03 : 1)
                .rotationEffect(.degrees(pose.tilt + (still ? 0 : (moving ? pose.sway : -pose.sway))))
                .offset(y: moving && !still ? -pose.bounce * size : 0)
            MiloDecorationView(decoration: style.decoration, s: size, drifting: breathing && !still)
        }
        .frame(width: side, height: side)
        .task(id: LoopKey(state: shownState, reduceMotion: still)) {
            var frozen = Transaction()
            frozen.disablesAnimations = true
            withTransaction(frozen) {
                moving = false
                breathing = false
                blink = false
            }
            guard !still else { return }
            // Let the reset render so the new loop starts from rest with its own period.
            try? await Task.sleep(for: .milliseconds(40))
            // A cancelled task (state or Reduce Motion changed mid-wait) must not start anything.
            guard !Task.isCancelled else { return }
            withAnimation(Motion.loop(duration: pose.period > 1 ? pose.period : 2.4, reduceMotion: reduceMotion)) { breathing = true }
            if pose.isLively {
                withAnimation(Motion.loop(duration: pose.period, reduceMotion: reduceMotion)) { moving = true }
            }
            guard pose.blinks else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3.4))
                guard !Task.isCancelled else { return }
                withAnimation(.easeInOut(duration: 0.12)) { blink = true }
                try? await Task.sleep(for: .milliseconds(140))
                withAnimation(.easeInOut(duration: 0.12)) { blink = false }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Milo, your companion")
        .accessibilityValue(shownState.rawValue)
    }

    // MARK: Figure

    private func figure(style: MiloStyle, pose: MiloPose) -> some View {
        let s = size
        return ZStack {
            MiloWardrobeLayer(layer: .back, style: style, s: s)
            feet(style)
            arms(style, pose)
            RoundedRectangle(cornerRadius: s * 0.42, style: .continuous)
                .fill(LinearGradient(colors: [style.body.top.color, style.body.bottom.color], startPoint: .top, endPoint: .bottom))
                .frame(width: s, height: s * 0.92)
                .overlay(alignment: .top) {
                    Ellipse().fill(Color.white.opacity(0.28)).frame(width: s * 0.5, height: s * 0.16).offset(y: s * 0.07)
                }
            MiloWardrobeLayer(layer: .garment, style: style, s: s)
                .frame(width: s * 1.15, height: s * 1.15)
                .mask(RoundedRectangle(cornerRadius: s * 0.42, style: .continuous).frame(width: s, height: s * 0.92))
            HStack(spacing: s * 0.42) {
                Circle().fill(Color.pink.opacity(0.35)).frame(width: s * 0.14)
                Circle().fill(Color.pink.opacity(0.35)).frame(width: s * 0.14)
            }
            .offset(y: s * 0.12)
            HStack(spacing: s * 0.22) {
                eye(pose.eyes)
                eye(pose.eyes)
            }
            .frame(height: s * 0.14)
            .offset(y: -s * 0.06)
            brows(pose.brows)
            mouth(pose.mouth).offset(y: s * 0.16)
            MiloWardrobeLayer(layer: .front, style: style, s: s)
            effect(pose.effect)
        }
        .frame(width: s * 1.15, height: s * 1.15)
    }

    private func feet(_ style: MiloStyle) -> some View {
        HStack(spacing: size * 0.16) {
            ForEach(0 ..< 2, id: \.self) { _ in
                Ellipse().fill(style.body.bottom.color)
                    .overlay(Ellipse().fill(Color.black.opacity(0.14)))
                    .frame(width: size * 0.22, height: size * 0.13)
            }
        }
        .offset(y: size * 0.455)
    }

    @ViewBuilder
    private func arms(_ style: MiloStyle, _ pose: MiloPose) -> some View {
        switch pose.arms {
        case .hidden:
            EmptyView()
        case .bothUp:
            arm(style, side: 1, degrees: 38)
            arm(style, side: -1, degrees: 38)
        case .oneUp:
            arm(style, side: 1, degrees: 30)
        case .wave:
            arm(style, side: 1, degrees: still ? 45 : (moving ? 68 : 32))
        }
    }

    /// A small rounded arm anchored at the shoulder; mostly hidden behind the body.
    private func arm(_ style: MiloStyle, side: CGFloat, degrees: Double) -> some View {
        Capsule().fill(style.body.bottom.color)
            .frame(width: size * 0.15, height: size * 0.32)
            .rotationEffect(.degrees(degrees * side), anchor: .bottom)
            .offset(x: side * size * 0.46, y: size * (0.08 - 0.16))
    }

    // MARK: Face

    @ViewBuilder
    private func eye(_ eyes: MiloPose.Eyes) -> some View {
        let s = size
        switch eyes {
        case .line:
            Capsule().fill(ink).frame(width: s * 0.12, height: s * 0.03)
        case .closed:
            Capsule().fill(ink).frame(width: s * 0.11, height: s * 0.02)
        case .sparkle:
            Image(systemName: "sparkle").font(.system(size: s * 0.13, weight: .bold)).foregroundStyle(ink)
        case .arcs:
            Smile().stroke(ink, style: StrokeStyle(lineWidth: s * 0.03, lineCap: .round))
                .frame(width: s * 0.11, height: s * 0.04)
                .scaleEffect(y: -1)
        case .wide:
            ZStack {
                Circle().fill(ink).frame(width: s * 0.135, height: blink ? s * 0.015 : s * 0.135)
                if !blink {
                    Circle().fill(Color.white).frame(width: s * 0.045).offset(x: s * 0.022, y: -s * 0.025)
                    Circle().fill(Color.white).frame(width: s * 0.022).offset(x: -s * 0.025, y: s * 0.025)
                }
            }
        case .determined:
            ZStack {
                Circle().fill(ink).frame(width: s * 0.11, height: blink ? s * 0.015 : s * 0.11)
                if !blink {
                    Circle().fill(Color.white).frame(width: s * 0.03).offset(x: s * 0.018, y: s * 0.005)
                }
            }
            .mask(Rectangle().frame(width: s * 0.14, height: s * 0.11).offset(y: blink ? 0 : s * 0.035))
        case .open, .lookUp, .lookSide:
            ZStack {
                Circle().fill(ink).frame(width: s * 0.11, height: blink ? s * 0.015 : s * 0.11)
                if !blink {
                    Circle().fill(Color.white).frame(width: s * 0.035).offset(x: s * 0.018, y: -s * 0.02)
                }
            }
            .offset(
                x: eyes == .lookUp ? s * 0.015 : (eyes == .lookSide ? -s * 0.02 : 0),
                y: eyes == .lookUp ? -s * 0.015 : 0
            )
        }
    }

    @ViewBuilder
    private func brows(_ brows: MiloPose.Brows) -> some View {
        let s = size
        let brow = Capsule().fill(ink).frame(width: s * 0.1, height: s * 0.025)
        switch brows {
        case .none:
            EmptyView()
        case .raised:
            brow.offset(x: s * 0.165, y: -s * 0.19)
        case .worried:
            brow.rotationEffect(.degrees(-16)).offset(x: -s * 0.165, y: -s * 0.165)
            brow.rotationEffect(.degrees(16)).offset(x: s * 0.165, y: -s * 0.165)
        case .determined:
            brow.rotationEffect(.degrees(14)).offset(x: -s * 0.165, y: -s * 0.15)
            brow.rotationEffect(.degrees(-14)).offset(x: s * 0.165, y: -s * 0.15)
        }
    }

    @ViewBuilder
    private func mouth(_ mouth: MiloPose.Mouth) -> some View {
        let s = size
        switch mouth {
        case .smile:
            Smile().stroke(ink, style: StrokeStyle(lineWidth: s * 0.035, lineCap: .round)).frame(width: s * 0.2, height: s * 0.09)
        case .soft:
            Smile().stroke(ink, style: StrokeStyle(lineWidth: s * 0.035, lineCap: .round)).frame(width: s * 0.14, height: s * 0.06)
        case .openSmile:
            Smile().fill(ink).frame(width: s * 0.2, height: s * 0.11)
        case .flat:
            Capsule().fill(ink).frame(width: s * 0.1, height: s * 0.035)
        case .sideFlat:
            Capsule().fill(ink).frame(width: s * 0.1, height: s * 0.035).offset(x: s * 0.05)
        case .smallO:
            Circle().fill(ink).frame(width: s * 0.06)
        case .frown:
            Smile().stroke(ink, style: StrokeStyle(lineWidth: s * 0.035, lineCap: .round)).frame(width: s * 0.15, height: s * 0.06)
                .scaleEffect(y: -1)
                .offset(y: s * 0.03)
        }
    }

    @ViewBuilder
    private func effect(_ effect: MiloPose.Effect) -> some View {
        let s = size
        let gold = ColorValue(hex: 0xE5B65A).color
        switch effect {
        case .none:
            EmptyView()
        case .zzz:
            Image(systemName: "zzz").font(.system(size: s * 0.2, weight: .bold)).foregroundStyle(ink.opacity(0.5))
                .offset(x: s * 0.5, y: s * (breathing ? -0.56 : -0.5))
        case .question:
            Image(systemName: "questionmark").font(.system(size: s * 0.2, weight: .heavy)).foregroundStyle(ink.opacity(0.6))
                .offset(x: s * 0.52, y: -s * 0.52)
        case .dots:
            Image(systemName: "ellipsis").font(.system(size: s * 0.2, weight: .heavy)).foregroundStyle(ink.opacity(0.5))
                .offset(x: s * 0.5, y: -s * 0.54)
        case .sparkles:
            Group {
                Image(systemName: "sparkle").font(.system(size: s * 0.16, weight: .bold)).offset(x: -s * 0.66, y: -s * 0.36)
                Image(systemName: "sparkle").font(.system(size: s * 0.11, weight: .bold)).offset(x: s * 0.7, y: -s * 0.2)
                Image(systemName: "sparkle").font(.system(size: s * 0.13, weight: .bold)).offset(x: s * 0.56, y: -s * 0.6)
            }
            .foregroundStyle(gold)
            .scaleEffect(moving ? 1.12 : 0.9)
        }
    }
}

struct Smile: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY), control: CGPoint(x: rect.midX, y: rect.maxY * 2))
        return path
    }
}

#if os(iOS)
    #Preview("Milo looks") {
        ScrollView {
            VStack(spacing: Spacing.lg) {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4), spacing: Spacing.xl) {
                    ForEach(MiloAnimationState.allCases) { MiloAvatarView(state: $0, size: 56) }
                    ForEach(MiloStyle.Outfit.allCases) {
                        MiloAvatarView(size: 56, style: MiloStyle(colorID: "peach", outfitID: $0.rawValue))
                    }
                    ForEach(MiloStyle.Hat.allCases) { MiloAvatarView(size: 56, style: MiloStyle(colorID: "lilac", hatID: $0.rawValue)) }
                    ForEach(MiloStyle.Accessory.allCases) { MiloAvatarView(size: 56, style: MiloStyle(accessoryID: $0.rawValue)) }
                }
            }
            .padding()
        }
        .theme(.matcha)
    }
#endif
