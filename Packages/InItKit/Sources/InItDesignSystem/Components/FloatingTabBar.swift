import SwiftUI

/// One destination in the floating tab bar.
public struct TabBarItem<ID: Hashable & Sendable>: Identifiable {
    public enum Icon: Sendable, Hashable {
        case symbol(String)
        /// Milo's face as a glyph.
        case pea
    }

    public let id: ID
    public let title: String
    public let icon: Icon
    public let accessibilityIdentifier: String?

    public init(id: ID, title: String, icon: Icon, accessibilityIdentifier: String? = nil) {
        self.id = id
        self.title = title
        self.icon = icon
        self.accessibilityIdentifier = accessibilityIdentifier
    }
}

/// The app's navigation: a deep-green capsule that floats above the content.
///
/// It behaves as a real tab bar for assistive technology and UI automation: the container carries
/// the tab-bar trait and each item is a button with the selected trait, so VoiceOver announces
/// "Today, tab, 1 of 5" and tests can address `tabBars.buttons["Today"]`.
public struct FloatingTabBar<ID: Hashable & Sendable>: View {
    private let items: [TabBarItem<ID>]
    @Binding private var selection: ID
    @Environment(\.colors) private var colors
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Namespace private var highlight

    public init(items: [TabBarItem<ID>], selection: Binding<ID>) {
        self.items = items
        _selection = selection
    }

    /// Labels are dropped at the largest text sizes, where five of them cannot fit; the icons and
    /// their accessibility labels remain.
    private var showsLabels: Bool {
        dynamicTypeSize < .accessibility1
    }

    public var body: some View {
        HStack(spacing: 0) {
            ForEach(items) { item in
                button(item)
            }
        }
        .padding(Spacing.xs + Spacing.xxs)
        .frame(height: Size.tabBarHeight)
        .background(colors.navigation, in: Capsule())
        .shadow(color: colors.shadow, radius: Elevation.floatingShadowRadius, y: Elevation.floatingShadowY)
        .padding(.horizontal, Spacing.lg)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isTabBar)
    }

    private func button(_ item: TabBarItem<ID>) -> some View {
        let isSelected = item.id == selection
        return Button {
            guard !isSelected else { return }
            withAnimation(Motion.snappy(reduceMotion: reduceMotion)) { selection = item.id }
        } label: {
            VStack(spacing: Spacing.xxs) {
                icon(item.icon, isSelected: isSelected)
                    .frame(height: 24)
                if showsLabels {
                    Text(item.title)
                        .font(Typography.label)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
            .foregroundStyle(isSelected ? colors.navigationSelectedContent : colors.navigationContent.opacity(0.78))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                if isSelected {
                    Capsule().fill(colors.navigationSelected).matchedGeometryEffect(id: "selected", in: highlight)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.title)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
        .accessibilityIdentifier(item.accessibilityIdentifier ?? "")
    }

    @ViewBuilder
    private func icon(_ icon: TabBarItem<ID>.Icon, isSelected: Bool) -> some View {
        switch icon {
        case let .symbol(name):
            Image(systemName: name)
                .symbolVariant(isSelected ? .fill : .none)
                .font(.system(size: 19, weight: .semibold))
        case .pea:
            PeaGlyph(size: 23, filled: isSelected)
        }
    }
}

#if os(iOS)
    #Preview("Tab bar") {
        VStack {
            Spacer()
            FloatingTabBar(
                items: [
                    TabBarItem(id: "today", title: "Today", icon: .symbol("sun.max")),
                    TabBarItem(id: "explore", title: "Explore", icon: .symbol("safari")),
                    TabBarItem(id: "milo", title: "Milo", icon: .pea),
                    TabBarItem(id: "circles", title: "Circles", icon: .symbol("person.3")),
                    TabBarItem(id: "profile", title: "Profile", icon: .symbol("person.crop.circle")),
                ],
                selection: .constant("today")
            )
        }
        .theme(.matcha)
    }
#endif
