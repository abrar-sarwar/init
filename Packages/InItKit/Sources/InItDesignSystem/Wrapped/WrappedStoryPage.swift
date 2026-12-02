import SwiftUI

/// One page of the in-app Wrapped viewer.
public struct WrappedStoryPageContent: Sendable, Hashable, Identifiable {
    public let id: String
    public var eyebrow: String
    /// The big figure, or `nil` for a text-only page.
    public var value: String?
    public var title: String
    public var detail: String?
    public var symbolName: String
    public var badges: [WrappedCardContent.Badge]
    public var lines: [String]
    public var showsMilo: Bool
    /// Milo speaks the title: it is his line, so it is set in his voice (`Typography.scriptLarge`).
    public var titleIsMiloLine: Bool
    /// A separate line of Milo's, shown under the detail in his voice.
    public var miloLine: String?

    public init(
        id: String,
        eyebrow: String,
        value: String? = nil,
        title: String,
        detail: String? = nil,
        symbolName: String,
        badges: [WrappedCardContent.Badge] = [],
        lines: [String] = [],
        showsMilo: Bool = false,
        titleIsMiloLine: Bool = false,
        miloLine: String? = nil
    ) {
        self.id = id
        self.eyebrow = eyebrow
        self.value = value
        self.title = title
        self.detail = detail
        self.symbolName = symbolName
        self.badges = badges
        self.lines = lines
        self.showsMilo = showsMilo
        self.titleIsMiloLine = titleIsMiloLine
        self.miloLine = miloLine
    }
}

/// A story page: the same dark green and cream as the share cards, so what you page through is
/// what you can share. Type follows Dynamic Type; the page scrolls rather than clips at large sizes.
public struct WrappedStoryPage: View {
    private let content: WrappedStoryPageContent
    private let style: MiloStyle
    @Environment(\.colors) private var colors
    @Environment(\.reducedMotionEnabled) private var reduceMotion
    @State private var appeared = false

    public init(content: WrappedStoryPageContent, style: MiloStyle) {
        self.content = content
        self.style = style
    }

    public var body: some View {
        GeometryReader { proxy in
            let unit = proxy.size.width / 360
            ZStack {
                colors.navigation
                PeaPodBackdrop(arrangement: .corner, husk: colors.navigationContent, pea: colors.navigationSelected, unit: unit)
                ScrollView {
                    VStack(alignment: .leading, spacing: Spacing.md) {
                        HStack(spacing: Spacing.sm) {
                            Image(systemName: content.symbolName)
                                .font(.system(.footnote, design: .rounded, weight: .bold))
                                .foregroundStyle(colors.navigation)
                                .frame(width: Size.miloInline + Spacing.sm, height: Size.miloInline + Spacing.sm)
                                .background(Circle().fill(colors.navigationSelected))
                                .accessibilityHidden(true)
                            Text(content.eyebrow.uppercased())
                                .font(Typography.label)
                                .tracking(Typography.eyebrowTracking)
                                .foregroundStyle(colors.navigationContent.opacity(0.85))
                        }
                        if let value = content.value {
                            Text(value)
                                .font(Typography.hero(size: 72))
                                .monospacedDigit()
                                .foregroundStyle(colors.navigationSelected)
                                .minimumScaleFactor(0.5)
                                .lineLimit(1)
                                .scaleEffect(appeared ? 1 : 0.9, anchor: .leading)
                                .opacity(appeared ? 1 : 0)
                        }
                        Text(content.title)
                            .font(content.titleIsMiloLine ? Typography
                                .scriptLarge : (content.value == nil ? Typography.display : Typography.title2))
                            .foregroundStyle(colors.navigationContent)
                            .fixedSize(horizontal: false, vertical: true)
                        if let detail = content.detail {
                            Text(detail)
                                .font(Typography.callout)
                                .foregroundStyle(colors.navigationContent.opacity(0.85))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if let miloLine = content.miloLine {
                            Text(miloLine)
                                .font(Typography.script)
                                .foregroundStyle(colors.navigationSelected)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        ForEach(content.lines, id: \.self) { line in
                            HStack(alignment: .firstTextBaseline, spacing: Spacing.sm) {
                                Circle().fill(colors.navigationSelected).frame(width: Spacing.sm, height: Spacing.sm)
                                    .accessibilityHidden(true)
                                Text(line).font(Typography.bodyEmphasis).foregroundStyle(colors.navigationContent)
                            }
                        }
                        if !content.badges.isEmpty {
                            HStack(alignment: .top, spacing: Spacing.md) {
                                ForEach(content.badges) { badge in
                                    VStack(spacing: Spacing.xs) {
                                        AchievementBadgeView(
                                            artworkID: badge.artworkID,
                                            rarity: badge.rarity,
                                            size: 76 * min(unit, 1.15),
                                            animated: !reduceMotion
                                        )
                                        Text(badge.title).font(Typography.label).foregroundStyle(colors.navigationContent)
                                            .multilineTextAlignment(.center).lineLimit(2).frame(width: 84 * min(unit, 1.15))
                                    }
                                }
                            }
                        }
                        Spacer(minLength: Spacing.md)
                        if content.showsMilo {
                            MiloAvatarView(state: .proud, size: Size.miloHero, style: style, animated: !reduceMotion, grounded: true)
                                .frame(maxWidth: .infinity, alignment: .trailing)
                        }
                    }
                    .padding(Spacing.xl)
                    .frame(minHeight: proxy.size.height, alignment: .topLeading)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: Radius.xl, style: .continuous))
        .onAppear {
            withAnimation(Motion.standard(reduceMotion: reduceMotion)) { appeared = true }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(spoken)
    }

    private var spoken: String {
        [content.eyebrow, content.value, content.title, content.detail, content.miloLine].compactMap(\.self).joined(separator: ". ")
            + (content.lines.isEmpty ? "" : ". " + content.lines.joined(separator: ". "))
            + (content.badges.isEmpty ? "" : ". " + content.badges.map(\.title).joined(separator: ", "))
    }
}
