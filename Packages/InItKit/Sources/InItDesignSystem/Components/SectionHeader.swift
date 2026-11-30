import SwiftUI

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
                if let subtitle {
                    Text(subtitle).font(Typography.subheadline).foregroundStyle(colors.textSecondary)
                }
            }
            Spacer()
            if let actionTitle, let action {
                Button(actionTitle, action: action).font(Typography.bodyEmphasis).foregroundStyle(colors.accentStrong)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
