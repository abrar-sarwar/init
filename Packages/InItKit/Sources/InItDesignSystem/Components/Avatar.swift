import SwiftUI

/// Initials-based avatar placeholder. Remote images arrive with the media phase.
public struct Avatar: View {
    private let initials: String
    private let url: URL?
    private let size: CGFloat
    @Environment(\.colors) private var colors

    public init(initials: String, url: URL? = nil, size: CGFloat = 44) {
        self.initials = initials
        self.url = url
        self.size = size
    }

    public var body: some View {
        ZStack {
            if let url {
                RemoteImage(url: url).frame(width: size, height: size).clipShape(Circle())
            } else {
                Text(initials)
                    .font(.system(size: size * 0.38, weight: .bold, design: .rounded))
                    .foregroundStyle(colors.textOnAccent)
                    .frame(width: size, height: size)
                    .background(
                        LinearGradient(colors: [colors.accent, colors.accentStrong], startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: Circle()
                    )
            }
        }
        .overlay(Circle().strokeBorder(colors.surface, lineWidth: 2))
        .accessibilityLabel("Avatar")
    }
}

/// Decorative banner placeholder. Seeded so each profile/circle gets a stable gradient.
public struct Banner: View {
    private let seed: Int
    private let height: CGFloat
    @Environment(\.colors) private var colors

    public init(seed: Int, height: CGFloat = 140) {
        self.seed = seed
        self.height = height
    }

    public var body: some View {
        let hue = Double(abs(seed) % 360) / 360
        LinearGradient(
            colors: [colors.accent, Color(hue: hue, saturation: 0.35, brightness: 0.85)],
            startPoint: .topLeading, endPoint: .bottomTrailing
        )
        .frame(height: height)
        .accessibilityHidden(true)
    }
}
