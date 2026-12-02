import InItCore
import InItDesignSystem
import SwiftUI

/// "Automatically tracked": where a commitment's progress can come from, in plain words.
///
/// It names the provider with its own icon, says why it is asked for (never the framework's name),
/// shows whether it is connected and whether this goal is being filled in, when it last read
/// something, and lets the person switch source, disconnect, fall back to check-ins by hand or open
/// the system's settings. It asks the system for nothing by being shown.
@MainActor
public struct AutomaticallyTrackedCard: View {
    @Bindable var model: AutomaticTrackingCardModel
    /// The goal editor's one-line status ("Tracking with Apple Health"). When set, the card also carries the
    /// editor's accessibility identifiers (`goal.health.status`, `goal.health.connect`, `goal.health.toggle`)
    /// and shows an on/off switch for a connected source instead of the two buttons.
    private let editorStatus: (() -> String)?
    @Environment(\.colors) private var colors
    @Environment(\.reducedMotionEnabled) private var reduceMotion
    @Environment(\.openURL) private var openURL

    public init(model: AutomaticTrackingCardModel) {
        self.model = model
        editorStatus = nil
    }

    init(model: AutomaticTrackingCardModel, editorStatus: @escaping () -> String) {
        self.model = model
        self.editorStatus = editorStatus
    }

    public var body: some View {
        // A stack rather than a Group, so `.task` always has something to attach to.
        VStack(spacing: 0) {
            if model.isOffered, let state = model.state {
                Card(padding: Spacing.md) {
                    VStack(alignment: .leading, spacing: Spacing.md) {
                        header(state)
                        statusLines(state)
                        if state.choices.count > 1 {
                            choices(state)
                        }
                        if let message = model.message {
                            Text(message).font(Typography.caption).foregroundStyle(colors.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("tracking.card.message")
                        }
                        actions(state)
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("tracking.card")
                .animation(Motion.standard(reduceMotion: reduceMotion), value: model.isTracking)
                .animation(Motion.standard(reduceMotion: reduceMotion), value: model.message)
            }
        }
        .task(id: model.source) { await model.refresh() }
    }

    private func header(_ state: AutomaticTrackingCardState) -> some View {
        HStack(alignment: .top, spacing: Spacing.md) {
            IconBadge(systemImage: state.symbolName, tint: state.connection.isGood ? .green : .neutral, size: Size.miloRow)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text("Automatically tracked").font(Typography.subheadline.weight(.semibold)).foregroundStyle(colors.textSecondary)
                    .accessibilityAddTraits(.isHeader)
                if let editorStatus {
                    Text(editorStatus()).font(Typography.bodyEmphasis).foregroundStyle(colors.textPrimary)
                        .accessibilityIdentifier("goal.health.status")
                } else {
                    Text(state.title).font(Typography.bodyEmphasis).foregroundStyle(colors.textPrimary)
                }
                if state.isRecommended {
                    Text("Recommended for this commitment").font(Typography.caption).foregroundStyle(colors.textTertiary)
                }
            }
            Spacer(minLength: 0)
        }
    }

    private func statusLines(_ state: AutomaticTrackingCardState) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(state.explanation).font(Typography.footnote).foregroundStyle(colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            statusRow("Connection", state.connection.text, good: state.connection.isGood, id: "tracking.card.connection")
            statusRow("This commitment", state.tracking.text, good: state.tracking == .tracking, id: "tracking.card.status")
            if let date = state.lastSync {
                statusRow(
                    "Last read",
                    date.formatted(date: .abbreviated, time: .shortened),
                    good: false,
                    id: "tracking.card.lastSync"
                )
            }
        }
    }

    private func statusRow(_ label: String, _ value: String, good: Bool, id: String) -> some View {
        // Wraps under the label at large type sizes instead of squeezing.
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.sm) {
                Text(label).font(Typography.caption).foregroundStyle(colors.textTertiary)
                Text(value).font(Typography.caption.weight(.semibold)).foregroundStyle(good ? colors.success : colors.textPrimary)
                Spacer(minLength: 0)
            }
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(label).font(Typography.caption).foregroundStyle(colors.textTertiary)
                Text(value).font(Typography.caption.weight(.semibold)).foregroundStyle(good ? colors.success : colors.textPrimary)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(id)
    }

    private func choices(_ state: AutomaticTrackingCardState) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text("Track with").font(Typography.caption).foregroundStyle(colors.textTertiary)
            FlowLayout(spacing: Spacing.xs) {
                ForEach(state.choices) { choice in
                    SelectableChip(choice.title, isSelected: choice.id == state.sourceID) {
                        Task { await model.choose(choice.id) }
                    }
                    .accessibilityIdentifier("tracking.card.choice.\(choice.id.rawValue)")
                }
            }
        }
    }

    private func actions(_ state: AutomaticTrackingCardState) -> some View {
        VStack(spacing: Spacing.sm) {
            if editorStatus != nil, state.connection.isGood {
                // The editor's own switch, with the semantics of "Track with Apple Health".
                Toggle("Track with \(state.title)", isOn: Binding(
                    get: { model.isTracking },
                    set: { isOn in Task { isOn ? await model.turnOn() : await model.useManual() } }
                ))
                .tint(colors.accentStrong)
                .frame(minHeight: Size.minimumTouchTarget)
                .accessibilityIdentifier("goal.health.toggle")
            } else if state.tracking == .off {
                Button { Task { await model.turnOn() } } label: {
                    HStack(spacing: Spacing.sm) {
                        if model.isBusy {
                            ProgressView()
                        }
                        Text(state.connection == .notConnected || state
                            .connection == .turnedOff ? "Connect and track" : "Track automatically")
                    }
                }
                .buttonStyle(.inIt(.primary, fullWidth: true))
                .disabled(model.isBusy || state.connection == .accessOff)
                .accessibilityIdentifier(editorStatus == nil ? "tracking.card.turnOn" : "goal.health.connect")
            } else {
                Button("Use check-ins by hand instead") { Task { await model.useManual() } }
                    .buttonStyle(.inIt(.secondary, fullWidth: true))
                    .accessibilityIdentifier("tracking.card.manual")
            }
            if state.canDisconnect {
                Button("Disconnect") { Task { await model.disconnect() } }
                    .buttonStyle(.inIt(.tertiary, fullWidth: true))
                    .accessibilityHint("Stops InIt reading this for every commitment. Your history stays.")
                    .accessibilityIdentifier("tracking.card.disconnect")
            }
            if state.offersSettingsLink {
                Button("Open Settings") { openSettings() }
                    .buttonStyle(.inIt(.tertiary, fullWidth: true))
                    .accessibilityIdentifier("tracking.card.settings")
            }
            Text("Check-ins by hand always count in full, whether or not this is on.")
                .font(Typography.caption).foregroundStyle(colors.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func openSettings() {
        #if canImport(UIKit)
            if let url = URL(string: UIApplication.openSettingsURLString) {
                openURL(url)
            }
        #endif
    }
}

#if os(iOS)
    #Preview("Automatically tracked") {
        let dependencies = AppDependencies.preview
        let steps = TrackingSource.source(.healthSteps).map { [$0] } ?? []
        ScrollView {
            AutomaticallyTrackedCard(model: AutomaticTrackingCardModel(
                dependencies: dependencies,
                suitable: steps + (TrackingSource.source(.healthWorkouts).map { [$0] } ?? []),
                source: .healthSteps,
                isTracking: false,
                onChange: { _, _ in }
            ))
            .padding(Spacing.md)
        }
        .theme(.matcha)
    }
#endif
