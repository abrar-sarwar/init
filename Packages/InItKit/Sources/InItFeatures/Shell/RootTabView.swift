import InItDesignSystem
import SwiftUI

/// The main navigation shell. Owns one view model per tab so state survives tab switches.
///
/// The five destinations are unchanged; only the bar is ours. Each tab's screen is created the
/// first time it is opened and then kept alive, so its navigation stack and scroll position are
/// still there when you come back. The floating bar steps aside while the keyboard is up.
@MainActor
public struct RootTabView: View {
    private let dependencies: AppDependencies
    @State private var selection: AppTab
    @State private var visited: Set<AppTab>
    @State private var today: TodayViewModel
    @State private var explore: ExploreViewModel
    @State private var milo: MiloViewModel
    @State private var circles: CirclesViewModel
    @State private var profile: ProfileViewModel
    @State private var miloLook: MiloLookModel
    @State private var keyboardVisible = false
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colors) private var colors

    private let session: SessionController?

    public init(dependencies: AppDependencies, session: SessionController? = nil, initialTab: AppTab = .today) {
        self.dependencies = dependencies
        self.session = session
        _selection = State(initialValue: initialTab)
        _visited = State(initialValue: [initialTab])
        _today = State(initialValue: TodayViewModel(dependencies: dependencies))
        _explore = State(initialValue: ExploreViewModel(dependencies: dependencies))
        _milo = State(initialValue: MiloViewModel(dependencies: dependencies))
        _circles = State(initialValue: CirclesViewModel(dependencies: dependencies))
        _profile = State(initialValue: ProfileViewModel(dependencies: dependencies))
        _miloLook = State(initialValue: MiloLookModel(dependencies: dependencies))
    }

    /// Space the floating bar occupies above the home indicator.
    private var barClearance: CGFloat {
        Size.tabBarHeight + Spacing.sm
    }

    public var body: some View {
        ZStack {
            colors.background.ignoresSafeArea()
            ForEach(AppTab.allCases) { tab in
                if visited.contains(tab) {
                    content(for: tab)
                        // Every screen in the tab, pushed ones included, ends above the bar.
                        .safeAreaInset(edge: .bottom, spacing: 0) {
                            Color.clear.frame(height: keyboardVisible ? 0 : barClearance)
                        }
                        .opacity(tab == selection ? 1 : 0)
                        .allowsHitTesting(tab == selection)
                        .accessibilityHidden(tab != selection)
                        .zIndex(tab == selection ? 1 : 0)
                }
            }
        }
        .overlay(alignment: .bottom) {
            if !keyboardVisible {
                FloatingTabBar(items: Self.items, selection: $selection)
                    .padding(.bottom, Spacing.xs)
                    // Content dissolves into the page behind the bar instead of peeking out below it.
                    .background(alignment: .bottom) {
                        LinearGradient(
                            stops: [
                                .init(color: colors.background.opacity(0), location: 0),
                                .init(color: colors.background, location: 0.55),
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .frame(height: barClearance + Spacing.xxxl)
                        .ignoresSafeArea(edges: .bottom)
                        .allowsHitTesting(false)
                    }
            }
        }
        .onChange(of: selection) { _, tab in visited.insert(tab) }
        .trackingKeyboard($keyboardVisible)
        .environment(\.dependencies, dependencies)
        .environment(\.miloStyle, miloLook.style)
        .environment(miloLook)
        .environment(\.selectTab) { tab in selection = tab }
        .task { await miloLook.load() }
        .task {
            // While the app is open, new Health data refreshes Today on its own.
            for await _ in TrackingCoordinator(dependencies: dependencies).changes() {
                await today.load()
            }
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            Task {
                await TrackingCoordinator(dependencies: dependencies).reconcilePlaces()
                await today.load()
            }
        }
    }

    static let items: [TabBarItem<AppTab>] = AppTab.allCases.map { tab in
        TabBarItem(
            id: tab,
            title: tab.title,
            icon: tab == .milo ? .pea : .symbol(tab.systemImage),
            accessibilityIdentifier: "tab.\(tab.rawValue)"
        )
    }

    @ViewBuilder
    private func content(for tab: AppTab) -> some View {
        switch tab {
        case .today: TodayView(viewModel: today, dependencies: dependencies)
        case .explore: ExploreView(viewModel: explore, dependencies: dependencies)
        case .milo: MiloView(viewModel: milo) { Task { await today.load() } }
        case .circles: CirclesView(viewModel: circles, dependencies: dependencies)
        case .profile: ProfileView(viewModel: profile, dependencies: dependencies, session: session)
        }
    }
}

// MARK: - Switching tabs from inside a screen

private struct SelectTabKey: EnvironmentKey {
    static let defaultValue: @MainActor @Sendable (AppTab) -> Void = { _ in }
}

public extension EnvironmentValues {
    /// Lets a screen send the person to another tab ("find a circle" from Today, for example).
    var selectTab: @MainActor @Sendable (AppTab) -> Void {
        get { self[SelectTabKey.self] }
        set { self[SelectTabKey.self] = newValue }
    }
}

#if os(iOS)
    #Preview("Root") {
        RootTabView(dependencies: .preview).theme(.matcha)
    }
#endif
