import InItCore
import InItDesignSystem
import SwiftUI

/// How a goal is tracked, on the goal itself while it is being set up.
///
/// Shown whenever Apple Health has a reading that fits the goal, so nobody has to open "More
/// options" to learn whether Health is involved. For a goal that counts workouts it also asks which
/// gym the person goes to: a visit there then counts as a session too, and a session that was both
/// recorded in Health and spent at the gym is still one session (`GymPickup`).
///
/// Nothing is requested by showing this. Health is asked from "Connect Apple Health", and location
/// when a gym is saved, because saving a gym is the ask to notice visits there.
@MainActor
struct GoalTrackingSetup: View {
    @Bindable var viewModel: GoalEditorViewModel
    /// The person asked to add a gym on a goal that isn't plainly about one.
    @State private var askedForGym = false
    @Environment(\.colors) private var colors

    /// The search is open for a gym goal, or once a place is saved. Any other workout goal gets one
    /// quiet row, so "Walk the dog" isn't handed a form about gyms.
    private var showsGymDetails: Bool {
        askedForGym || viewModel.looksLikeGymGoal || !viewModel.gymLocations.isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text("How it's tracked").font(Typography.subheadline.weight(.semibold)).foregroundStyle(colors.textSecondary)
                .accessibilityAddTraits(.isHeader)
            Card(padding: Spacing.md) {
                VStack(alignment: .leading, spacing: Spacing.md) {
                    health
                    if viewModel.canCountGymVisits {
                        Rectangle().fill(colors.border).frame(height: Size.hairline).accessibilityHidden(true)
                        gym
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("goal.trackingSetup")
    }

    // MARK: Apple Health

    private var health: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            HStack(alignment: .top, spacing: Spacing.md) {
                IconBadge(
                    systemImage: "heart.fill",
                    tint: viewModel.tracksWithHealth && viewModel.isHealthConnected ? .coral : .neutral,
                    size: Size.miloRow
                )
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(viewModel.healthHeadline).font(Typography.bodyEmphasis).foregroundStyle(colors.textPrimary)
                        .accessibilityIdentifier("goal.health.headline")
                    Text(viewModel.healthDetail).font(Typography.caption).foregroundStyle(colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if viewModel.isHealthSimulated {
                        Chip("Simulated Apple Health", systemImage: "hammer", tone: .info)
                    }
                }
                Spacer(minLength: 0)
                if viewModel.isHealthConnected {
                    Toggle("Track with Apple Health", isOn: Binding(
                        get: { viewModel.tracksWithHealth },
                        set: { viewModel.setTracksWithHealth($0) }
                    ))
                    .labelsHidden()
                    .tint(colors.accentStrong)
                    .accessibilityIdentifier("goal.health.toggle")
                }
            }
            if viewModel.canConnectHealth {
                Button {
                    Task { await viewModel.connectAppleHealth() }
                } label: {
                    HStack(spacing: Spacing.sm) {
                        if viewModel.isConnectingHealth {
                            ProgressView()
                        }
                        Text("Connect Apple Health")
                    }
                }
                .buttonStyle(.inIt(.secondary, fullWidth: true))
                .disabled(viewModel.isConnectingHealth)
                .accessibilityIdentifier("goal.health.connect")
            }
        }
    }

    // MARK: The gym

    private var gym: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            HStack(alignment: .top, spacing: Spacing.md) {
                IconBadge(systemImage: "mappin.and.ellipse", tint: viewModel.isCountingGymVisits ? .green : .neutral, size: Size.miloRow)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text("Your gym").font(Typography.bodyEmphasis).foregroundStyle(colors.textPrimary)
                    Text(
                        viewModel.gymLocations.isEmpty
                            ? "Tell Milo where you train. A visit then counts too, even when no workout was recorded."
                            : "A visit and a workout recorded during it count as one session, never two."
                    )
                    .font(Typography.caption).foregroundStyle(colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if !showsGymDetails {
                    Button("Add") { askedForGym = true }
                        .buttonStyle(.inItTertiary)
                        .accessibilityLabel("Add your gym")
                        .accessibilityIdentifier("goal.gym.add")
                }
            }
            if showsGymDetails {
                gymDetails
            }
        }
    }

    @ViewBuilder private var gymDetails: some View {
        Group {
            ForEach(viewModel.gymLocations) { location in
                HStack(spacing: Spacing.sm) {
                    Image(systemName: "mappin.circle.fill").foregroundStyle(colors.accentStrong).accessibilityHidden(true)
                    Text(location.name).font(Typography.body).foregroundStyle(colors.textPrimary).lineLimit(2)
                    Spacer(minLength: 0)
                    Button { Task { await viewModel.removeGym(location) } } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(colors.textTertiary)
                            .frame(width: Size.minimumTouchTarget, height: Size.minimumTouchTarget)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Remove \(location.name)")
                    .accessibilityIdentifier("goal.gym.remove")
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("goal.gym.saved")
            }
            if !viewModel.gymLocations.isEmpty {
                Toggle(isOn: $viewModel.countsGymVisits) {
                    Text("Count visits for this goal").font(Typography.subheadline).foregroundStyle(colors.textPrimary)
                }
                .tint(colors.accentStrong)
                .accessibilityIdentifier("goal.gym.counts")
                if viewModel.countsGymVisits, !viewModel.tracksWithHealth {
                    Text("Visits count once this goal is tracked with Apple Health workouts.")
                        .font(Typography.caption).foregroundStyle(colors.textTertiary)
                }
                if let status = viewModel.gymStatusLine {
                    Text(status).font(Typography.caption).foregroundStyle(colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("goal.gym.status")
                }
                if viewModel.canAskForLocation {
                    Button("Allow location") { Task { await viewModel.allowLocation() } }
                        .buttonStyle(.inIt(.tertiary, fullWidth: true))
                        .accessibilityIdentifier("goal.gym.allow")
                }
            }
            if viewModel.canAddGym {
                HStack(spacing: Spacing.sm) {
                    InItTextField(
                        viewModel.gymLocations.isEmpty ? "Search for your gym" : "Add another place",
                        text: $viewModel.gymQuery,
                        systemImage: "magnifyingglass",
                        identifier: "goal.gym.search"
                    )
                    .plainTextField()
                    .submitLabel(.search)
                    .onSubmit { Task { await viewModel.searchGyms() } }
                    Button("Search") { Task { await viewModel.searchGyms() } }
                        .buttonStyle(.inItTertiary)
                        .disabled(viewModel.isSearchingGym)
                        .accessibilityIdentifier("goal.gym.searchButton")
                }
            }
            if let message = viewModel.gymSearchMessage {
                NoticeBanner(message, kind: .info)
            }
            ForEach(viewModel.gymResults) { place in
                Button { Task { await viewModel.addGym(place) } } label: {
                    HStack(spacing: Spacing.md) {
                        VStack(alignment: .leading, spacing: Spacing.xxs) {
                            Text(place.name).font(Typography.bodyEmphasis).foregroundStyle(colors.textPrimary)
                                .multilineTextAlignment(.leading)
                            Text(place.subtitle).font(Typography.caption).foregroundStyle(colors.textSecondary).lineLimit(2)
                                .multilineTextAlignment(.leading)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "plus.circle.fill").foregroundStyle(colors.accentStrong).accessibilityHidden(true)
                    }
                    .padding(Spacing.md)
                    .frame(minHeight: Size.minimumTouchTarget)
                    .background(colors.backgroundSoft, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("goal.gym.result")
            }
            Text("Saved places stay on this device. Nobody else sees where or when you train.")
                .font(Typography.caption).foregroundStyle(colors.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
