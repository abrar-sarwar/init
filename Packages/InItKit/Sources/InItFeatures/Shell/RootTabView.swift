import InItDesignSystem
import SwiftUI

/// The main navigation shell. Owns one view model per tab so state survives tab switches.
@MainActor
public struct RootTabView: View {
    private let dependencies: AppDependencies
    @State private var selection: AppTab
    @State private var today: TodayViewModel
    @State private var explore: ExploreViewModel
    @State private var milo: MiloViewModel
    @State private var circles: CirclesViewModel
    @State private var profile: ProfileViewModel
    @State private var miloLook: MiloLookModel
    @Environment(\.scenePhase) private var scenePhase

    private let session: SessionController?

    public init(dependencies: AppDependencies, session: SessionController? = nil, initialTab: AppTab = .today) {
        self.dependencies = dependencies
        self.session = session
        _selection = State(initialValue: initialTab)
        _today = State(initialValue: TodayViewModel(dependencies: dependencies))
        _explore = State(initialValue: ExploreViewModel(dependencies: dependencies))
        _milo = State(initialValue: MiloViewModel(dependencies: dependencies))
        _circles = State(initialValue: CirclesViewModel(dependencies: dependencies))
        _profile = State(initialValue: ProfileViewModel(dependencies: dependencies))
        _miloLook = State(initialValue: MiloLookModel(dependencies: dependencies))
    }

    public var body: some View {
        TabView(selection: $selection) {
            ForEach(AppTab.allCases) { tab in
                Tab(tab.title, systemImage: tab.systemImage, value: tab) {
                    content(for: tab)
                }
            }
        }
        .environment(\.dependencies, dependencies)
        .environment(\.miloStyle, miloLook.style)
        .environment(miloLook)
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

#if os(iOS)
    #Preview("Root") {
        RootTabView(dependencies: .preview).theme(.matcha)
    }
#endif
