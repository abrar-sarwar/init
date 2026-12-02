import SwiftUI

/// The profile banners that exist, drawn in the pea-pod style from design tokens only. An id the design system does
/// not know has no style, and a banner view for it draws nothing (the caller keeps its plain banner).
public enum ProfileBannerStyle: String, CaseIterable, Sendable {
    case meadow
    case grove

    /// `profilebanner:meadow` or just `meadow`. `nil` for anything else.
    public init?(rewardID: String?) {
        guard let rewardID else { return nil }
        let prefix = "profilebanner:"
        if rewardID.hasPrefix(prefix) {
            self.init(rawValue: String(rewardID.dropFirst(prefix.count)))
        } else if rewardID.contains(":") {
            return nil
        } else {
            self.init(rawValue: rewardID)
        }
    }
}

/// A banner behind a profile header. It fills the width it is given at `aspectRatio` (width over height), clips its
/// own drawing, and can run up under the status bar. Static: nothing moves, so there is nothing to reduce.
public struct ProfileBannerView: View {
    private let style: ProfileBannerStyle?
    private let aspectRatio: CGFloat
    private let height: CGFloat?
    private let extendsIntoTopSafeArea: Bool

    /// - Parameter height: a fixed height (the profile header's); when `nil` the banner keeps `aspectRatio`.
    public init(rewardID: String?, aspectRatio: CGFloat = 2.4, height: CGFloat? = nil, extendsIntoTopSafeArea: Bool = false) {
        style = ProfileBannerStyle(rewardID: rewardID)
        self.aspectRatio = aspectRatio
        self.height = height
        self.extendsIntoTopSafeArea = extendsIntoTopSafeArea
    }

    public var body: some View {
        if let style {
            Group {
                if let height {
                    BannerArt(style: style).frame(height: height)
                } else {
                    BannerArt(style: style).aspectRatio(aspectRatio, contentMode: .fit)
                }
            }
                .frame(maxWidth: .infinity)
                .clipped()
                .ignoresSafeArea(edges: extendsIntoTopSafeArea ? .top : [])
                .accessibilityHidden(true)
        }
    }
}

private struct BannerArt: View {
    let style: ProfileBannerStyle
    @Environment(\.colors) private var colors

    var body: some View {
        GeometryReader { proxy in
            let w = proxy.size.width
            let h = proxy.size.height
            ZStack {
                switch style {
                case .meadow:
                    LinearGradient(colors: [colors.sky.opacity(0.7), colors.highlightSoft], startPoint: .top, endPoint: .bottom)
                    Circle().fill(colors.butter).frame(width: h * 0.34, height: h * 0.34).position(x: w * 0.16, y: h * 0.26)
                    RollingHill(rise: 0.52, lift: 0.1, phase: 0.2).fill(colors.highlight.opacity(0.75))
                    RollingHill(rise: 0.7, lift: 0.08, phase: 1.1).fill(colors.accent.opacity(0.85))
                    // A few small flowers in the near grass, and one pea pod resting on it.
                    ForEach(0 ..< 7, id: \.self) { index in
                        let x = CGFloat(index) / 7 + 0.09
                        Circle().fill([colors.coral, colors.butter, colors.lavender][index % 3])
                            .frame(width: h * 0.06, height: h * 0.06)
                            .position(x: w * x, y: h * (0.8 + 0.07 * CGFloat(index % 3)))
                    }
                    PeaBodyShape().fill(colors.surface.opacity(0.85))
                        .frame(width: h * 0.3, height: h * 0.28).position(x: w * 0.8, y: h * 0.72)
                case .grove:
                    LinearGradient(colors: [colors.accentSoft, colors.highlightSoft], startPoint: .top, endPoint: .bottom)
                    // Rows of pod-shaped trees, the far row paler, so the grove has depth.
                    ForEach(0 ..< 6, id: \.self) { index in
                        PeaBodyShape().fill(colors.highlight.opacity(0.7))
                            .frame(width: h * 0.55, height: h * 0.78)
                            .position(x: w * (CGFloat(index) / 5.2 + 0.04), y: h * 0.52)
                    }
                    ForEach(0 ..< 4, id: \.self) { index in
                        PeaBodyShape().fill(index % 2 == 0 ? colors.accent : colors.accentStrong)
                            .frame(width: h * 0.8, height: h * 1.05)
                            .position(x: w * (CGFloat(index) / 3.4 + 0.1), y: h * 0.78)
                    }
                    RollingHill(rise: 0.88, lift: 0.04, phase: 2.0).fill(colors.accentStrong)
                    // Fireflies.
                    ForEach(0 ..< 9, id: \.self) { index in
                        Circle().fill(colors.butter)
                            .frame(width: h * (index % 2 == 0 ? 0.05 : 0.035), height: h * (index % 2 == 0 ? 0.05 : 0.035))
                            .position(x: w * (0.06 + 0.11 * CGFloat(index)), y: h * (0.18 + 0.2 * CGFloat((index * 5) % 4) / 3))
                    }
                }
            }
            .frame(width: w, height: h)
        }
    }
}

/// A band of soft hill from the bottom edge up to `rise` of the height.
private struct RollingHill: Shape {
    let rise: CGFloat
    let lift: CGFloat
    let phase: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let base = rect.minY + rect.height * rise
        path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: base + rect.height * lift * sin(phase)))
        let steps = 24
        for step in 0 ... steps {
            let t = CGFloat(step) / CGFloat(steps)
            path.addLine(to: CGPoint(
                x: rect.minX + rect.width * t,
                y: base + rect.height * lift * sin(phase + t * 2 * .pi * 1.1)
            ))
        }
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

#if os(iOS)
    #Preview("Banners") {
        VStack(spacing: Spacing.md) {
            ForEach(ProfileBannerStyle.allCases, id: \.self) { style in
                ProfileBannerView(rewardID: "profilebanner:\(style.rawValue)")
                    .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
            }
            ProfileBannerView(rewardID: "profilebanner:unknown")
        }
        .padding()
        .theme(.matcha)
    }
#endif
