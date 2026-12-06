import InItCore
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
    @State private var explore: ClipsFeedViewModel
    @State private var milo: MiloViewModel
    @State private var circles: CirclesViewModel
    @State private var profile: ProfileViewModel
    @State private var miloLook: MiloLookModel
    @State private var keyboardVisible = false
    @State private var bar = FloatingBarState()
    @State private var people = PeopleSignal()
    @State private var celebrations: AchievementCelebrationCoordinator
    @State private var notifications: InAppNotificationPresenter
    @State private var routed: RoutedSheet?
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colors) private var colors
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let session: SessionController?
    private let tutorial: TutorialCoordinator?
    private let onReplayTutorial: @MainActor () -> Void

    init(
        dependencies: AppDependencies,
        session: SessionController? = nil,
        initialTab: AppTab = .today,
        tutorial: TutorialCoordinator? = nil,
        onReplayTutorial: @escaping @MainActor () -> Void = {}
    ) {
        self.dependencies = dependencies
        self.session = session
        self.tutorial = tutorial
        self.onReplayTutorial = onReplayTutorial
        _selection = State(initialValue: initialTab)
        _visited = State(initialValue: [initialTab])
        let today = TodayViewModel(dependencies: dependencies)
        today.isInFront = initialTab == .today
        _today = State(initialValue: today)
        _explore = State(initialValue: ClipsFeedViewModel(dependencies: dependencies))
        _milo = State(initialValue: MiloViewModel(dependencies: dependencies))
        _circles = State(initialValue: CirclesViewModel(dependencies: dependencies))
        _profile = State(initialValue: ProfileViewModel(dependencies: dependencies))
        _miloLook = State(initialValue: MiloLookModel(dependencies: dependencies))
        let celebrations = AchievementCelebrationCoordinator(dependencies: dependencies)
        _celebrations = State(initialValue: celebrations)
        // Banners wait while a focus session runs, the same way celebrations do.
        _notifications = State(initialValue: InAppNotificationPresenter(dependencies: dependencies) {
            if celebrations.heldReasons.contains(.focusSession) {
                return true
            }
            return await FocusActivity.isSessionRunning(dependencies: dependencies)
        })
    }

    /// Space the floating bar occupies above the home indicator.
    private var barClearance: CGFloat {
        Size.tabBarHeight + Spacing.sm
    }

    /// The bar steps aside for the keyboard and for screens with a bottom bar of their own.
    private var barVisible: Bool {
        !keyboardVisible && !bar.isHidden
    }

    /// Profile pictures kept in the private bucket are shown through short-lived links (or the owner's device copy).
    static func pictureResolver(for dependencies: AppDependencies) -> PictureURLResolver {
        guard let uploads = dependencies.profileMediaUploads else { return .identity }
        return PictureURLResolver { await uploads.displayURL(for: $0) }
    }

    public var body: some View {
        ZStack {
            colors.background.ignoresSafeArea()
            ForEach(AppTab.allCases) { tab in
                if visited.contains(tab) {
                    // Each tab's first screen hands `floatingBarClearance` to its own navigation
                    // stack, so every screen in the tab, pushed ones included, ends above the bar.
                    content(for: tab)
                        .environment(\.isOffScreen, tab != selection)
                        .opacity(tab == selection ? 1 : 0)
                        .allowsHitTesting(tab == selection)
                        .accessibilityHidden(tab != selection)
                        .zIndex(tab == selection ? 1 : 0)
                }
            }
        }
        .overlay(alignment: .bottom) {
            if barVisible {
                FloatingTabBar(items: Self.items, selection: $selection)
                    .tutorialTarget(.tabBar)
                    .padding(.bottom, Spacing.xs)
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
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
        .overlay {
            AchievementCelebrationOverlay(coordinator: celebrations, dependencies: dependencies) { selection = .milo }
        }
        .environment(\.celebrationCoordinator, celebrations)
        .inAppNotifications(notifications)
        .notificationDemo(notifications)
        .environment(notifications)
        .sheet(item: $routed) { sheet in
            RoutedSheetView(sheet: sheet, dependencies: dependencies)
        }
        .onAppear {
            notifications.open = { destination in route(destination) }
            NotificationEventBridge.shared.attach(notifications, userID: dependencies.currentUserID) { route($0) }
        }
        .onDisappear {
            NotificationEventBridge.shared.detach(notifications)
            notifications.reset()
        }
        .task { await NotificationSync(dependencies: dependencies).run() }
        .onReceive(NotificationCenter.default.publisher(for: .inItPushTokenChanged)) { _ in
            Task { await NotificationSync(dependencies: dependencies).registerDevice() }
        }
        .task { await celebrations.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: .achievementsUnlocked)) { _ in
            Task { await celebrations.refresh() }
        }
        .animation(Motion.standard(reduceMotion: reduceMotion), value: bar.isHidden)
        .onChange(of: selection) { _, tab in
            today.isInFront = tab == .today
            // A tab seen before is kept alive, so it is refreshed as it comes back to the front:
            // what changed elsewhere (a goal added, a circle joined, someone blocked) is there on
            // arrival. A tab opening for the first time loads itself.
            if !visited.insert(tab).inserted {
                refresh(tab)
            }
        }
        .trackingKeyboard($keyboardVisible)
        .environment(\.floatingBarClearance, barVisible ? barClearance : 0)
        .environment(bar)
        .environment(people)
        .environment(\.dependencies, dependencies)
        .environment(\.pictureURLResolver, Self.pictureResolver(for: dependencies))
        .environment(\.miloStyle, miloLook.style)
        .environment(miloLook)
        .environment(milo) // Settings > Milo & AI works on the same conversation and AI state as the Milo tab
        .environment(\.selectTab) { tab in selection = tab }
        .environment(\.replayTutorial, onReplayTutorial)
        .tutorialHost(tutorial, selection: $selection, dependencies: dependencies)
        .task { await miloLook.load() }
        .task {
            // Goals and check-ins from the server: restores them on a new phone, then sends what is waiting.
            guard let sync = dependencies.goalSync else { return }
            await sync.activate(for: dependencies.currentUserID)
            await today.load()
        }
        .task {
            // While the app is open, new Health data refreshes Today on its own.
            for await _ in TrackingCoordinator(dependencies: dependencies).changes() {
                await today.load()
            }
        }
        .task(id: scenePhase) {
            guard let presence = dependencies.friends as? any FriendPresenceProviding else { return }
            let owner = dependencies.currentUserID
            if scenePhase != .active {
                if await (try? presence.sharesPresence(viewer: owner)) == true {
                    try? await presence.publishPresence(.away, viewer: owner)
                }
                return
            }
            while !Task.isCancelled {
                guard await (try? presence.sharesPresence(viewer: owner)) == true else {
                    try? await Task.sleep(for: .seconds(45))
                    continue
                }
                let now = dependencies.dateProvider.now()
                let goals = await (try? dependencies.goals.goals(ownedBy: owner)) ?? []
                let timer = UserDefaultsFocusTimerStore()
                let focusing = goals.contains { goal in
                    guard let timer = timer.load(goalID: goal.id), timer.runningSince != nil,
                          timer.elapsed(now: now) < FocusTimerViewModel.maximumSeconds else { return false }
                    return timer.countdownEndsAt.map { $0 > now } ?? true
                }
                guard !Task.isCancelled else { return }
                try? await presence.publishPresence(focusing ? .focusing : .online, viewer: owner)
                try? await Task.sleep(for: .seconds(45))
            }
        }
        .task(id: scenePhase) {
            // Friends' progress without reopening the app: the shared parts of Today, and goals from the owner's
            // other phone, refresh on a timer while InIt is in front. Stops in the background.
            guard scenePhase == .active else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: TodayViewModel.sharedRefreshInterval)
                guard !Task.isCancelled else { return }
                await today.refreshShared()
                await dependencies.goalSync?.refresh()
            }
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            Task {
                await dependencies.goalSync?.refresh()
                await TrackingCoordinator(dependencies: dependencies).reconcilePlaces()
                await today.load()
                await AchievementEventPublisher(dependencies: dependencies).reconcile()
                await celebrations.refresh()
                await notifications.releaseHeld()
                await NotificationSync(dependencies: dependencies).run()
            }
        }
    }

    /// Takes the person to what a notification is about, without losing where they were.
    private func route(_ destination: NotificationDestination) {
        Task {
            switch await NotificationRoute.resolve(destination, dependencies: dependencies) {
            case let .tab(tab):
                routed = nil
                selection = tab
            case let .sheet(sheet):
                routed = sheet
            case .none:
                break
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

    private func refresh(_ tab: AppTab) {
        Task {
            switch tab {
            case .today: await today.load()
            case .explore: await explore.load()
            case .milo: await milo.load()
            case .circles: await circles.load()
            case .profile: await profile.load()
            }
        }
    }

    @ViewBuilder
    private func content(for tab: AppTab) -> some View {
        switch tab {
        case .today: TodayView(viewModel: today, dependencies: dependencies)
        case .explore:
            ClipsFeedView(
                viewModel: explore,
                embedded: true,
                isVisible: selection == .explore,
                dependencies: dependencies,
                onAskMilo: { proposal in
                    milo.discussJourney(proposal)
                    selection = .milo
                }
            ) {
                Task { await today.load() }
            }
            .accessibilityIdentifier(AppTab.explore.accessibilityIdentifier)
        case .milo: MiloView(viewModel: milo) { Task { await today.load() } }
        case .circles:
            CirclesView(
                viewModel: circles,
                dependencies: dependencies,
                recommendFirst: session?.profile?.participation == .findCommunity
            )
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
