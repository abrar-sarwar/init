import InItCore
import InItDesignSystem
import InItFixtures
import SwiftUI

/// The four sections of a circle's home.
enum CircleOverviewTab: String, CaseIterable, Identifiable, Sendable {
    case overview
    case activity
    case goals
    case members

    var id: String {
        rawValue
    }

    var title: String {
        switch self {
        case .overview: "Overview"
        case .activity: "Activity"
        case .goals: "Goals"
        case .members: "Members"
        }
    }
}

/// Equal-width segments in one capsule. Compact to look at, a full touch target to use.
struct CircleOverviewTabBar: View {
    @Binding var selection: CircleOverviewTab
    /// Sections with something waiting (join requests), marked with a small dot.
    var attention: Set<CircleOverviewTab> = []
    @Namespace private var pill
    @Environment(\.colors) private var colors
    @Environment(\.reducedMotionEnabled) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    /// The coloured part of a segment. The touch target around it is `Size.minimumTouchTarget`.
    private static let segmentHeight = Size.minimumTouchTarget - Spacing.sm

    var body: some View {
        // At accessibility text sizes four segments cannot share one row without cutting their words: they stack.
        let stacked = typeSize.isAccessibilitySize
        let layout = stacked ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
        return layout {
            ForEach(CircleOverviewTab.allCases) { tab in
                segment(tab)
            }
        }
        .padding(.horizontal, Spacing.xxs)
        .background {
            if stacked {
                RoundedRectangle(cornerRadius: Radius.lg, style: .continuous).fill(colors.surfaceTinted).padding(.vertical, Spacing.xxs)
            } else {
                Capsule().fill(colors.surfaceTinted).padding(.vertical, Spacing.xxs)
            }
        }
        .hapticOnChange(selection)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Circle sections")
    }

    private func segment(_ tab: CircleOverviewTab) -> some View {
        let isSelected = selection == tab
        return Button {
            withAnimation(Motion.snappy(reduceMotion: reduceMotion)) { selection = tab }
        } label: {
            HStack(spacing: Spacing.xs) {
                Text(tab.title)
                    .font(Typography.footnote.weight(.semibold))
                    .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                    .minimumScaleFactor(0.75)
                if attention.contains(tab) {
                    Circle().fill(isSelected ? colors.textOnAccent : colors.coral).frame(width: Spacing.sm, height: Spacing.sm)
                        .accessibilityHidden(true)
                }
            }
            .foregroundStyle(isSelected ? colors.textOnAccent : colors.textSecondary)
            .padding(.horizontal, Spacing.xs)
            .frame(maxWidth: .infinity, minHeight: Self.segmentHeight)
            .background {
                if isSelected {
                    Capsule().fill(colors.accent).matchedGeometryEffect(id: "selection", in: pill)
                }
            }
            // Clear space above and below that still takes the tap.
            .padding(.vertical, Spacing.xs)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
        .accessibilityValue(attention.contains(tab) ? "Something is waiting here" : "")
        .accessibilityIdentifier("circle.tab.\(tab.rawValue)")
    }
}

/// Who the circle is, in two lines: its picture, name and tagline, then its facts. Members also
/// get the chat one tap away, and whoever runs the circle gets its settings.
struct CircleOverviewHeader: View {
    let circle: InItCore.Circle
    let showsChat: Bool
    let canManage: Bool
    let inviteCode: String?
    let pendingRequestCount: Int
    let onChat: () -> Void
    let onEdit: () -> Void
    let onNewChallenge: () -> Void
    let onMessageOfTheDay: () -> Void
    let onRequests: () -> Void
    @Environment(\.colors) private var colors
    @Environment(\.dynamicTypeSize) private var typeSize

    private static let avatarSize = Size.iconBadge + Spacing.sm
    private static let bannerHeight = Spacing.xxxl + Spacing.xl

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            // A banner the circle chose is part of who it is. Without one, no filler is drawn.
            if let banner = circle.bannerURL {
                // Drawn inside a frame the width of the page: a wide picture framed directly reports its
                // own width, and the page grows sideways with it.
                Color.clear
                    .frame(maxWidth: .infinity)
                    .frame(height: Self.bannerHeight)
                    .overlay { RemoteImage(url: banner) }
                    .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
                    .accessibilityHidden(true)
            }
            HStack(alignment: .center, spacing: Spacing.md) {
                avatar
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(circle.name)
                        .font(Typography.title2)
                        .foregroundStyle(colors.textPrimary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    if let tagline = circle.tagline, !tagline.isEmpty {
                        Text(tagline)
                            .font(Typography.subheadline)
                            .foregroundStyle(colors.textSecondary)
                            .multilineTextAlignment(.leading)
                            .lineLimit(2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            let factsRow = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.sm))
                : AnyLayout(HStackLayout(alignment: .center, spacing: Spacing.sm))
            factsRow {
                facts.frame(maxWidth: .infinity, alignment: .leading)
                if showsChat {
                    Button(action: onChat) { Image(systemName: "bubble.left.and.bubble.right.fill") }
                        .buttonStyle(RoundIconButtonStyle(.primary))
                        .accessibilityLabel("Group chat")
                        .accessibilityIdentifier("circle.chat")
                }
                if canManage {
                    manageMenu
                }
            }
        }
        .padding(.top, Spacing.sm)
    }

    private var avatar: some View {
        CircleAvatar(identity: circle.resolvedIdentity, name: circle.name, side: Self.avatarSize)
    }

    private var facts: some View {
        FlowLayout(spacing: Spacing.xs) {
            Chip(
                "\(circle.memberCount.formatted()) \(circle.memberCount == 1 ? "member" : "members")",
                systemImage: "person.2"
            )
            VisibilityChip(circle.visibility)
            if circle.isDevelopmentExample {
                Chip("Development example", systemImage: "theatermasks", tone: .warning)
            } else if circle.isOfficial {
                Chip("Official starter community", systemImage: "checkmark.seal", tone: .info)
            }
            ForEach(circle.focusCategories.prefix(2)) { Chip($0.displayName, systemImage: $0.symbolName) }
        }
    }

    private var manageMenu: some View {
        Menu {
            Button(action: onEdit) { Label("Edit circle", systemImage: "pencil") }
            Button(action: onNewChallenge) { Label("New challenge", systemImage: "flag") }
                .accessibilityIdentifier("circle.manage.newChallenge")
            Button(action: onMessageOfTheDay) { Label("Message of the day", systemImage: "megaphone") }
            if pendingRequestCount > 0 {
                Button(action: onRequests) {
                    Label("Join requests (\(pendingRequestCount))", systemImage: "person.badge.clock")
                }
            }
            if let inviteCode {
                ShareLink(item: CircleOverviewInvite.message(circle: circle, code: inviteCode)) {
                    Label("Share invite code", systemImage: "square.and.arrow.up")
                }
            }
        } label: {
            Image(systemName: "slider.horizontal.3")
                .font(Typography.headline)
                .foregroundStyle(colors.accentStrong)
                .frame(width: Size.minimumTouchTarget, height: Size.minimumTouchTarget)
                .background(colors.accentSoft, in: Circle())
                .contentShape(Circle())
        }
        .accessibilityLabel("Circle settings")
        .accessibilityIdentifier("circle.menu")
    }
}

/// The words that go out with an invite code, wherever it is shared from.
enum CircleOverviewInvite {
    static func message(circle: InItCore.Circle, code: String) -> String {
        "Join my circle \"\(circle.name)\" on InIt with code \(code)"
    }
}

/// A plain title for a block within a section, with an optional way to see more.
struct CircleOverviewTitle: View {
    private let title: String
    private let actionTitle: String?
    private let action: (() -> Void)?
    @Environment(\.colors) private var colors

    init(_ title: String, actionTitle: String? = nil, action: (() -> Void)? = nil) {
        self.title = title
        self.actionTitle = actionTitle
        self.action = action
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.sm) {
            Text(title)
                .font(Typography.title3)
                .foregroundStyle(colors.textPrimary)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.plain)
                    .font(Typography.footnote.weight(.semibold))
                    .foregroundStyle(colors.accentStrong)
            }
        }
    }
}

/// A new milestone, said once. Pea green because it is something achieved.
struct CircleOverviewMilestoneBanner: View {
    let milestone: CircleMilestone
    /// Other milestones reached at the same time.
    let moreCount: Int
    let onDismiss: () -> Void
    @Environment(\.colors) private var colors

    var body: some View {
        HStack(alignment: .top, spacing: Spacing.md) {
            Image(systemName: "sparkles").font(Typography.headline).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(milestone.title).font(Typography.headline)
                Text(moreCount > 0 ? "\(milestone.detail) And \(moreCount) more to see in Activity." : milestone.detail)
                    .font(Typography.footnote)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(Typography.caption)
                    .frame(width: Size.minimumTouchTarget, height: Size.minimumTouchTarget, alignment: .topTrailing)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss")
            .accessibilityIdentifier("circle.milestone.dismiss")
        }
        .foregroundStyle(colors.textOnSelected)
        .padding(.leading, Spacing.md)
        .padding(.vertical, Spacing.md)
        .padding(.trailing, Spacing.sm)
        .background(colors.selected, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("circle.milestone.new")
    }
}

#if os(iOS)
    #Preview("Circle header") {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            CircleOverviewHeader(
                circle: DevelopmentFixtures.studyLockIn,
                showsChat: true,
                canManage: true,
                inviteCode: "ABC234",
                pendingRequestCount: 2,
                onChat: {},
                onEdit: {},
                onNewChallenge: {},
                onMessageOfTheDay: {},
                onRequests: {}
            )
            CircleOverviewTabBar(selection: .constant(.overview), attention: [.members])
        }
        .padding(Spacing.screenMargin)
        .theme(.matcha)
    }
#endif
