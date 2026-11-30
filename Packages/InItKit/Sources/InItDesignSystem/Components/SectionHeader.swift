import SwiftUI

/// A section title. Heavy and plain: sections are separated by type and space, not by boxes.
public struct SectionHeader: View {
    private let title: String
    private let subtitle: String?
    private let actionTitle: String?
    private let action: (() -> Void)?
    @Environment(\.colors) private var colors

    public init(_ title: String, subtitle: String? = nil, actionTitle: String? = nil, action: (() -> Void)? = nil) {
        self.title = title
        self.subtitle = subtitle
        self.actionTitle = actionTitle
        self.action = action
    }

    public var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(title).font(Typography.title2).foregroundStyle(colors.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                if let subtitle {
                    Text(subtitle).font(Typography.subheadline).foregroundStyle(colors.textSecondary)
                }
            }
            Spacer()
            if let actionTitle, let action {
                Button(actionTitle, action: action).buttonStyle(.plain).font(Typography.bodyEmphasis).foregroundStyle(colors.accentStrong)
            }
        }
    }
}

/// A large editorial headline with an optional small label above it. Scales with Dynamic Type.
public struct HeroTitle: View {
    private let eyebrow: String?
    private let title: String
    private let alignment: HorizontalAlignment
    @ScaledMetric(relativeTo: .largeTitle) private var size: CGFloat = 38
    @Environment(\.colors) private var colors

    public init(_ title: String, eyebrow: String? = nil, alignment: HorizontalAlignment = .leading) {
        self.title = title
        self.eyebrow = eyebrow
        self.alignment = alignment
    }

    public var body: some View {
        VStack(alignment: alignment, spacing: Spacing.xs) {
            if let eyebrow {
                Text(eyebrow.uppercased()).eyebrowStyle().foregroundStyle(colors.textTertiary)
            }
            Text(title)
                .font(Typography.hero(size: size))
                .tracking(Typography.tightTracking)
                .foregroundStyle(colors.textPrimary)
                .multilineTextAlignment(alignment == .center ? .center : .leading)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
        }
        .frame(maxWidth: .infinity, alignment: Alignment(horizontal: alignment, vertical: .center))
    }
}
