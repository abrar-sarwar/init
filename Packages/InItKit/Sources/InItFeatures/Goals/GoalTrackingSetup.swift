import InItCore
import InItDesignSystem
import SwiftUI

/// One row on the new-goal form saying how the goal is tracked.
///
/// Shown whenever Apple Health has a reading that fits the goal, so nobody has to go looking to
/// learn whether Health is involved: the row says "Tracking with Apple Health" (or that it could
/// be), names the gym when visits count too, and opens the full setup. One row, so the form still
/// fits on one screen.
struct GoalTrackingRow: View {
    let viewModel: GoalEditorViewModel
    let action: () -> Void
    @Environment(\.colors) private var colors

    private var isOn: Bool {
        viewModel.tracksWithHealth && viewModel.isHealthConnected
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: Spacing.md) {
                Image(systemName: "heart.fill").foregroundStyle(isOn ? colors.coral : colors.textTertiary).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(viewModel.healthHeadline).font(Typography.bodyEmphasis).foregroundStyle(colors.textPrimary)
                        .accessibilityIdentifier("goal.health.headline")
                    Text(viewModel.trackingRowDetail).font(Typography.caption).foregroundStyle(colors.textSecondary)
                        .multilineTextAlignment(.leading)
                        .accessibilityIdentifier("goal.health.detail")
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(Typography.footnote.weight(.bold)).foregroundStyle(colors.textTertiary)
                    .accessibilityHidden(true)
            }
            .padding(Spacing.md)
            .frame(minHeight: Size.minimumTouchTarget)
            .background(colors.surface, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.md, style: .continuous).strokeBorder(
                isOn ? colors.accentStrong : colors.border,
                lineWidth: isOn ? Spacing.xxs : Size.hairline
            ))
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens tracking for this goal")
        .accessibilityIdentifier("goal.tracking.row")
    }
}

/// How the goal is counted when Apple Health has nothing for it: the focus timer or check-ins by hand,
/// one native menu on the form. It starts on what the name suggests ("Study 45 minutes" runs the timer).
struct GoalTrackingMenu: View {
    let viewModel: GoalEditorViewModel
    @Environment(\.colors) private var colors

    var body: some View {
        Menu {
            Picker("Tracked by", selection: Binding(
                get: { viewModel.chosenTrackingSource?.id },
                set: { viewModel.chooseTracking($0) }
            )) {
                Label("Check-ins by hand", systemImage: "hand.tap").tag(TrackingSourceID?.none)
                ForEach(viewModel.otherTrackingSources) { source in
                    Label(source.title, systemImage: source.symbolName).tag(TrackingSourceID?.some(source.id))
                }
            }
        } label: {
            HStack(spacing: Spacing.sm) {
                Image(systemName: viewModel.chosenTrackingSource?.symbolName ?? "hand.tap")
                    .foregroundStyle(colors.accentStrong).frame(width: 22)
                    .accessibilityHidden(true)
                Text("Tracked by").font(Typography.body).foregroundStyle(colors.textSecondary)
                Spacer(minLength: Spacing.sm)
                Text(viewModel.chosenTrackingSource?.title ?? "Check-ins by hand")
                    .font(Typography.bodyEmphasis).foregroundStyle(colors.textPrimary)
                Image(systemName: "chevron.up.chevron.down").font(Typography.footnote).foregroundStyle(colors.textTertiary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, Spacing.lg)
            .padding(.vertical, Spacing.md + Spacing.xxs)
            .frame(minHeight: Size.minimumTouchTarget)
            .background(colors.surface, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.md, style: .continuous).strokeBorder(colors.border, lineWidth: Size.hairline))
            .contentShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        }
        .accessibilityLabel("Tracked by: \(viewModel.chosenTrackingSource?.title ?? "Check-ins by hand")")
        .accessibilityIdentifier("goal.tracking.menu")
    }
}

/// How a goal is tracked, in full: Apple Health, and for a goal that counts workouts, the gym.
///
/// Opened from the row on the form. For a goal that counts workouts it asks which gym the person
/// goes to: a visit there then counts as a session too, and a session that was both recorded in
/// Health and spent at the gym is still one session (`GymPickup`).
///
/// Nothing is requested by showing this. Health is asked from "Connect Apple Health", and location
/// when a gym is saved, because saving a gym is the ask to notice visits there.
@MainActor
struct GoalTrackingSetup: View {
    @Bindable var viewModel: GoalEditorViewModel
    @Environment(\.colors) private var colors

    /// The form keeps to one row, so by the time this page is open the person asked for the detail.
    private var showsGymDetails: Bool {
        true
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text("How it's tracked").font(Typography.subheadline.weight(.semibold)).foregroundStyle(colors.textSecondary)
                .accessibilityAddTraits(.isHeader)
            // The card is the one place Apple Health is connected and switched on or off here; it carries the
            // `goal.health.*` identifiers the editor's UI tests use.
            AutomaticallyTrackedCard(model: viewModel.trackingCardModel, editorStatus: { viewModel.healthHeadline })
            if viewModel.isHealthSimulated {
                Chip("Simulated Apple Health", systemImage: "hammer", tone: .info)
            }
            if viewModel.canCountGymVisits {
                Card(padding: Spacing.md) {
                    gym
                }
            }
        }
        .onChange(of: viewModel.suitableSources.map(\.id), initial: true) { _, _ in viewModel.syncTrackingCard() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("goal.trackingSetup")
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
            }
            if showsGymDetails {
                gymDetails
            }
        }
    }

    @ViewBuilder private var gymDetails: some View {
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
