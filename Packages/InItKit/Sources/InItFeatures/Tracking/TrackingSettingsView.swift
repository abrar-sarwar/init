import InItCore
import InItDesignSystem
import Observation
import SwiftUI

@MainActor
@Observable
public final class TrackingSettingsViewModel {
    public private(set) var statuses: [TrackingCoordinator.SourceStatus] = []
    public private(set) var gym = GymSettings()
    public private(set) var usesSampleData = false
    public private(set) var report: TrackingCoordinator.Report?
    public private(set) var isSyncing = false
    public private(set) var healthAuthorization: TrackingAuthorization?
    public private(set) var isConnectingHealth = false
    public private(set) var results: [PlaceResult] = []
    public private(set) var searchMessage: String?
    public private(set) var isSearching = false
    public var query = ""
    private let dependencies: AppDependencies
    private let coordinator: TrackingCoordinator

    public init(dependencies: AppDependencies) {
        self.dependencies = dependencies
        coordinator = TrackingCoordinator(dependencies: dependencies)
    }

    public var canUseSampleData: Bool {
        dependencies.buildInfo.isDevelopment && dependencies.tracking.sampleProvider != nil
    }

    public var healthStatuses: [TrackingCoordinator.SourceStatus] {
        statuses.filter { $0.source.permission == .health }
    }

    public var gymStatus: TrackingCoordinator.SourceStatus? {
        statuses.first { $0.source.id == .gymAttendance }
    }

    public var canAddPlace: Bool {
        gym.locations.count < GymSettings.maximumLocations
    }

    public func load() async {
        var loaded: [TrackingCoordinator.SourceStatus] = []
        for source in TrackingSource.all {
            if let status = await coordinator.status(for: source.id) {
                loaded.append(status)
            }
        }
        statuses = loaded
        healthAuthorization = await coordinator.healthAuthorizationStatus()
        gym = await dependencies.tracking.store.gymSettings()
        usesSampleData = await dependencies.tracking.store.usesSampleData()
    }

    public func connectAppleHealth() async {
        guard !isConnectingHealth else { return }
        isConnectingHealth = true
        defer { isConnectingHealth = false }
        let result = await coordinator.connectAppleHealth()
        if result == .requested {
            await sync()
        } else {
            healthAuthorization = result
        }
    }

    public func connect(_ source: TrackingSourceID) async {
        await coordinator.connect(source)
        await load()
        await sync()
    }

    public func sync() async {
        guard !isSyncing else { return }
        isSyncing = true
        report = await coordinator.sync()
        isSyncing = false
        await load()
    }

    public func setSampleData(_ value: Bool) async {
        guard canUseSampleData else { return }
        await dependencies.tracking.store.setUsesSampleData(value)
        if !value {
            await coordinator.removeSampleProgress()
        }
        await load()
        await sync()
    }

    public func setPreference(_ preference: WorkoutPlacePreference?) async {
        gym.preference = preference
        await dependencies.tracking.store.saveGymSettings(gym)
    }

    public func search() async {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count >= 2 else {
            results = []
            searchMessage = nil
            return
        }
        guard let places = dependencies.tracking.places else {
            searchMessage = "Place search isn't available in this build."
            return
        }
        isSearching = true
        defer { isSearching = false }
        do {
            results = try await places.search(text)
            searchMessage = results.isEmpty ? "No places found for \"\(text)\"." : nil
        } catch {
            results = []
            searchMessage = "Couldn't search right now. Check your connection and try again."
        }
    }

    public func add(_ place: PlaceResult) async {
        guard canAddPlace, !gym.locations.contains(where: { $0.name == place.name && $0.latitude == place.latitude }) else { return }
        gym.locations.append(GymLocation(name: place.name, latitude: place.latitude, longitude: place.longitude))
        await persistGym()
        results = []
        query = ""
    }

    public func remove(_ location: GymLocation) async {
        gym.locations.removeAll { $0.id == location.id }
        await persistGym()
    }

    private func persistGym() async {
        await dependencies.tracking.store.saveGymSettings(gym)
        gym = await dependencies.tracking.store.gymSettings()
        await dependencies.tracking.gymMonitor?.monitor(gym.locations)
    }
}

/// Everything about automatic tracking in one place: what's connected, what isn't available here,
/// and the places saved for gym visits. Nothing is requested until the user taps Connect.
@MainActor
public struct TrackingSettingsView: View {
    @State private var viewModel: TrackingSettingsViewModel
    @State private var showHealthInstructions = false
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colors) private var colors

    public init(viewModel: TrackingSettingsViewModel) {
        _viewModel = State(initialValue: viewModel)
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.xl) {
                    // Milo explains the choice in plain words before any permission is asked for.
                    MiloSays("This part is optional. Every check-in counts in full, however it's recorded.", state: .relaxed)
                    Text("Missing data is never treated as a missed day, and saying no to a permission changes nothing else.")
                        .font(Typography.footnote).foregroundStyle(colors.textSecondary)
                    health
                    gymSection
                    if viewModel.canUseSampleData {
                        sampleData
                    }
                }
                .padding(.horizontal, Spacing.screenMargin)
                .padding(.vertical, Spacing.lg)
            }
            .background(colors.background)
            .navigationTitle("Tracking")
            .inlineTitle()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.accessibilityIdentifier("tracking.done") }
            }
        }
        .task { await viewModel.load() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task { await viewModel.load() }
            }
        }
        .accessibilityIdentifier("screen.tracking")
    }

    private var health: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            SectionHeader("Apple Health", subtitle: "Read-only. InIt never writes to Health or uses it for ads.")
            ForEach(viewModel.healthStatuses) { status in
                sourceRow(status)
            }
            if case let .unavailable(reason) = viewModel.healthAuthorization {
                Text(reason).font(Typography.footnote).foregroundStyle(colors.textSecondary)
            }
            if viewModel.healthAuthorization == .requested {
                Text("Access requested. Apple Health controls which data InIt can read.")
                    .font(Typography.footnote).foregroundStyle(colors.textSecondary)
                Button("Manage Health Access") { showHealthInstructions = true }
                    .buttonStyle(.inItSecondary)
            } else if viewModel.healthStatuses.contains(where: { $0.availability.isAvailable && !$0.usingSampleData }) {
                Button("Connect Apple Health") { Task { await viewModel.connectAppleHealth() } }
                    .buttonStyle(.inIt(.primary, fullWidth: true))
                    .disabled(viewModel.isConnectingHealth)
                    .accessibilityIdentifier("tracking.health.connect")
            }
            if let date = viewModel.healthStatuses.filter({ !$0.usingSampleData }).compactMap(\.lastSync).max() {
                Text("Latest data sync: \(date.formatted(date: .abbreviated, time: .shortened))")
                    .font(Typography.caption).foregroundStyle(colors.textSecondary)
            }
            Text("To change permissions, open Health, tap Summary and your profile picture, then Apps under Privacy, and select InIt.")
                .font(Typography.footnote).foregroundStyle(colors.textSecondary)
            syncSection
        }
        .alert("Manage Health Access", isPresented: $showHealthInstructions) {
            Button("Done", role: .cancel) {}
        } message: {
            Text("Open Health, tap Summary and your profile picture, then tap Apps under Privacy and select InIt.")
        }
    }

    private func sourceRow(_ status: TrackingCoordinator.SourceStatus) -> some View {
        Card(padding: Spacing.md) {
            HStack(alignment: .center, spacing: Spacing.md) {
                IconBadge(systemImage: status.source.symbolName, tint: status.isActive ? .green : .neutral, size: Size.miloRow)
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(status.source.title).font(Typography.bodyEmphasis).foregroundStyle(colors.textPrimary)
                    Text(status.summary).font(Typography.caption)
                        .foregroundStyle(status.isActive ? colors.success : colors.textSecondary)
                }
                Spacer(minLength: 0)
                if status.source.permission != .health, status.canConnect {
                    Button("Connect") { Task { await viewModel.connect(status.source.id) } }
                        .buttonStyle(.inItTertiary)
                        .accessibilityIdentifier("tracking.connect.\(status.source.id.rawValue)")
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("tracking.source.\(status.source.id.rawValue)")
    }

    private var gymSection: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            SectionHeader("Gym visits", subtitle: "Saved places stay on this device. Nobody else sees where or when you train.")
            if let status = viewModel.gymStatus {
                sourceRow(status)
            }
            FlowLayout(spacing: Spacing.xs) {
                ForEach(WorkoutPlacePreference.allCases) { place in
                    SelectableChip(place.title, isSelected: viewModel.gym.preference == place) {
                        Task { await viewModel.setPreference(viewModel.gym.preference == place ? nil : place) }
                    }
                }
            }
            ForEach(viewModel.gym.locations) { location in
                Card(padding: Spacing.md) {
                    HStack(spacing: Spacing.md) {
                        Image(systemName: "mappin.circle.fill").foregroundStyle(colors.accentStrong)
                        Text(location.name).font(Typography.body).foregroundStyle(colors.textPrimary)
                        Spacer(minLength: 0)
                        Button { Task { await viewModel.remove(location) } } label: {
                            Image(systemName: "trash").foregroundStyle(colors.danger)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Remove \(location.name)")
                        .accessibilityIdentifier("tracking.gym.remove")
                    }
                }
            }
            if viewModel.canAddPlace {
                HStack(spacing: Spacing.sm) {
                    InItTextField(
                        "Search for a gym or place",
                        text: $viewModel.query,
                        systemImage: "magnifyingglass",
                        identifier: "tracking.gym.search"
                    )
                    .onSubmit { Task { await viewModel.search() } }
                    Button("Search") { Task { await viewModel.search() } }
                        .buttonStyle(.inItTertiary)
                        .disabled(viewModel.isSearching)
                        .accessibilityIdentifier("tracking.gym.searchButton")
                }
            } else {
                Text("You can save up to \(GymSettings.maximumLocations) places.").font(Typography.caption)
                    .foregroundStyle(colors.textTertiary)
            }
            if let message = viewModel.searchMessage {
                NoticeBanner(message, kind: .info)
            }
            ForEach(viewModel.results) { place in
                Button { Task { await viewModel.add(place) } } label: {
                    Card(padding: Spacing.md) {
                        HStack(spacing: Spacing.md) {
                            VStack(alignment: .leading, spacing: Spacing.xxs) {
                                Text(place.name).font(Typography.bodyEmphasis).foregroundStyle(colors.textPrimary)
                                Text(place.subtitle).font(Typography.caption).foregroundStyle(colors.textSecondary).lineLimit(2)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "plus.circle.fill").foregroundStyle(colors.accentStrong)
                        }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("tracking.gym.result")
            }
            Text(
                "A visit counts after 20 minutes at a saved place. Training somewhere else, at home or outside counts just the same: log it or let a recorded workout speak for it. Visits are noticed while InIt is open."
            )
            .font(Typography.caption).foregroundStyle(colors.textTertiary)
        }
    }

    private var sampleData: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            SectionHeader("Development", subtitle: "Only visible in development builds")
            Card(padding: Spacing.md, tinted: true) {
                Toggle(isOn: Binding(get: { viewModel.usesSampleData }, set: { value in Task { await viewModel.setSampleData(value) } })) {
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Text("Use sample health data").font(Typography.bodyEmphasis)
                        Text(
                            "Made-up readings for the simulator, labelled as sample data wherever they show up. Says nothing about real Health data."
                        )
                        .font(Typography.caption).foregroundStyle(colors.textSecondary)
                    }
                }
                .tint(colors.accentStrong)
                .accessibilityIdentifier("tracking.sampleData")
            }
        }
    }

    private var syncSection: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Button { Task { await viewModel.sync() } } label: {
                HStack {
                    if viewModel.isSyncing {
                        ProgressView()
                    }
                    Text("Sync now")
                }
            }
            .buttonStyle(.inIt(.secondary, fullWidth: true))
            .disabled(viewModel.isSyncing)
            .accessibilityIdentifier("tracking.sync")
            if let report = viewModel.report {
                Text(report
                    .recorded == 0 ? "No new progress was recorded." :
                    "Recorded \(report.recorded) new \(report.recorded == 1 ? "entry" : "entries").")
                    .font(Typography.footnote).foregroundStyle(colors.textSecondary)
                    .accessibilityIdentifier("tracking.report")
                ForEach(report.notes, id: \.self) { note in
                    Text(note).font(Typography.caption).foregroundStyle(colors.textTertiary)
                }
            }
        }
    }
}

/// Compact tracking status for one goal, shown on its detail screen.
@MainActor
struct GoalTrackingCard: View {
    let goal: Goal
    let dependencies: AppDependencies
    let onChanged: () -> Void
    @State private var status: TrackingCoordinator.SourceStatus?
    /// Set when visits to a saved gym count toward this goal as well.
    @State private var gymLine: String?
    @State private var showSettings = false
    @State private var busy = false
    @Environment(\.colors) private var colors

    var body: some View {
        // A stack, not a Group: modifiers on an empty Group attach to nothing, so `.task` would
        // never run while there is no status to show yet.
        VStack(spacing: 0) {
            if let status {
                Card(padding: Spacing.md) {
                    VStack(alignment: .leading, spacing: Spacing.sm) {
                        HStack(spacing: Spacing.md) {
                            IconBadge(systemImage: status.source.symbolName, tint: status.isActive ? .green : .neutral, size: Size.miloRow)
                            VStack(alignment: .leading, spacing: Spacing.xxs) {
                                Text(status.source
                                    .permission == .health ? "Tracked with Apple Health" : "Tracked by \(status.source.title)")
                                    .font(Typography.bodyEmphasis).foregroundStyle(colors.textPrimary)
                                Text(status.source.permission == .health ? "\(status.source.title) · \(status.summary)" : status.summary)
                                    .font(Typography.caption)
                                    .foregroundStyle(status.isActive ? colors.success : colors.textSecondary)
                                if let gymLine {
                                    Text(gymLine).font(Typography.caption).foregroundStyle(colors.textSecondary)
                                        .accessibilityIdentifier("goal.tracking.gym")
                                }
                            }
                            Spacer(minLength: 0)
                            Button { showSettings = true } label: { Image(systemName: "gearshape") }
                                .accessibilityLabel("Tracking settings")
                                .accessibilityIdentifier("goal.tracking.settings")
                        }
                        if status.canConnect {
                            Button(status.source.permission == .health ? "Connect Apple Health" : "Connect \(status.source.title)") {
                                run { await TrackingCoordinator(dependencies: dependencies).connect(status.source.id) }
                            }
                            .buttonStyle(.inIt(.tertiary, fullWidth: true))
                            .disabled(busy)
                            .accessibilityIdentifier("goal.tracking.connect")
                        } else if !status.isActive {
                            Text("Manual check-ins work exactly the same, so nothing is lost.")
                                .font(Typography.caption).foregroundStyle(colors.textTertiary)
                        }
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("goal.tracking")
            }
        }
        .task(id: goal.trackingSource) { await refresh() }
        .sheet(isPresented: $showSettings, onDismiss: { run {} }) {
            TrackingSettingsView(viewModel: TrackingSettingsViewModel(dependencies: dependencies))
        }
    }

    private func refresh() async {
        guard goal.tracking == .automaticWhenAuthorized, let source = goal.trackingSource else {
            status = nil
            gymLine = nil
            return
        }
        status = await TrackingCoordinator(dependencies: dependencies).status(for: source)
        let gym = await dependencies.tracking.store.gymSettings()
        let names = gym.locations.map(\.name)
        gymLine = GymPickup.applies(to: goal) && gym.countsVisits(for: goal.id) && !names.isEmpty
            ? "Visits to \(names.count == 1 ? names[0] : "your saved places") count too."
            : nil
    }

    private func run(_ action: @escaping () async -> Void) {
        Task {
            busy = true
            await action()
            await TrackingCoordinator(dependencies: dependencies).sync()
            await refresh()
            busy = false
            onChanged()
        }
    }
}
