import InItCore
import InItDesignSystem
import SwiftUI

/// A moment, not a modal: Milo notices something, friends' Milos arrive one by one, a line of connection draws between
/// commitments, and a shared commitment appears. It sits on top of a goal that is already saved, closes with one tap, and
/// never makes anyone join anything.
@MainActor
public struct GoalMatchDiscoveryView: View {
    @State private var viewModel: GoalMatchDiscoveryViewModel
    @State private var showEditor = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colors) private var colors
    @Environment(\.miloStyle) private var miloStyle
    @Environment(\.reducedMotionEnabled) private var reduceMotion

    public init(viewModel: GoalMatchDiscoveryViewModel) {
        _viewModel = State(initialValue: viewModel)
    }

    private var phase: GoalMatchDiscoveryViewModel.Phase {
        viewModel.phase
    }

    public var body: some View {
        VStack(spacing: Spacing.md) {
            HStack {
                Spacer()
                Button("Not now") { dismiss() }
                    .font(Typography.subheadline).foregroundStyle(colors.textSecondary)
                    .frame(minHeight: Size.minimumTouchTarget)
                    .accessibilityIdentifier("match.close")
            }
            if case let .created(title, invited) = viewModel.outcome {
                created(title: title, invited: invited)
            } else {
                stage
                VStack(spacing: Spacing.xs) {
                    Text(viewModel.headline).font(Typography.title).foregroundStyle(colors.textPrimary).multilineTextAlignment(.center)
                        .accessibilityIdentifier("match.headline")
                    Text(viewModel.sentence).font(Typography.subheadline).foregroundStyle(colors.textSecondary)
                        .multilineTextAlignment(.center)
                }
                .opacity(phase.rawValue >= 1 ? 1 : 0.0)
                if phase == .suggesting {
                    suggestion.transition(.move(edge: .bottom).combined(with: .opacity))
                }
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, Spacing.screenMargin)
        .padding(.bottom, Spacing.lg)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(colors.background.ignoresSafeArea())
        .task { await play() }
        .sensoryFeedback(.impact(weight: .light), trigger: phase)
        .sheet(isPresented: $showEditor) { SharedCommitmentEditorView(viewModel: viewModel) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("screen.goalMatch")
    }

    private func play() async {
        await viewModel.load()
        if reduceMotion {
            viewModel.skipToEnd()
            return
        }
        for _ in 0 ..< 3 {
            try? await Task.sleep(for: .milliseconds(850))
            withAnimation(Motion.bouncy(reduceMotion: false)) { viewModel.advance() }
        }
    }

    // MARK: Stage

    private static func spots(_ n: Int) -> [CGPoint] {
        switch n {
        case 0: []
        case 1: [CGPoint(x: 0.78, y: 0.42)]
        case 2: [CGPoint(x: 0.2, y: 0.42), CGPoint(x: 0.8, y: 0.42)]
        case 3: [CGPoint(x: 0.17, y: 0.5), CGPoint(x: 0.83, y: 0.5), CGPoint(x: 0.5, y: 0.14)]
        default: [CGPoint(x: 0.14, y: 0.55), CGPoint(x: 0.86, y: 0.55), CGPoint(x: 0.3, y: 0.15), CGPoint(x: 0.7, y: 0.15)]
        }
    }

    private var stage: some View {
        GeometryReader { proxy in
            let w = proxy.size.width, h = proxy.size.height
            let spots = Self.spots(viewModel.people.count)
            let me = CGPoint(x: w * 0.5, y: h * 0.66)
            ZStack {
                ForEach(Array(spots.enumerated()), id: \.offset) { _, spot in
                    Path { p in
                        p.move(to: CGPoint(x: me.x, y: me.y - h * 0.12))
                        p.addQuadCurve(
                            to: CGPoint(x: w * spot.x, y: h * spot.y + h * 0.08),
                            control: CGPoint(x: (me.x + w * spot.x) / 2, y: min(me.y, h * spot.y) - h * 0.1)
                        )
                    }
                    .trim(from: 0, to: phase.rawValue >= 2 ? 1 : 0)
                    .stroke(colors.accentStrong.opacity(0.55), style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: [2, 7]))
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.8), value: phase)
                }
                ForEach(Array(zip(viewModel.people, spots).enumerated()), id: \.offset) { index, pair in
                    let (person, spot) = pair
                    VStack(spacing: 2) {
                        MiloAvatarView(
                            state: phase.rawValue >= 2 ? .excited : .waving,
                            size: 74,
                            style: person.style ?? MiloStyle.classic,
                            animated: false
                        )
                        Text(person.name).font(Typography.caption).foregroundStyle(colors.textPrimary)
                        Text(person.match.label).font(Typography.label).foregroundStyle(colors.textSecondary)
                    }
                    .position(x: w * spot.x, y: h * spot.y + 20)
                    .offset(y: phase.rawValue >= 1 ? 0 : -60)
                    .scaleEffect(phase.rawValue >= 1 ? 1 : 0.4)
                    .opacity(phase.rawValue >= 1 ? 1 : 0)
                    .animation(reduceMotion ? nil : Motion.bouncy(reduceMotion: false).map { $0.delay(Double(index) * 0.18) }, value: phase)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("\(person.name), working on \(person.match.label.lowercased())")
                }
                VStack(spacing: 2) {
                    ZStack(alignment: .topTrailing) {
                        MiloAvatarView(
                            state: phase == .noticing ? .surprised : (phase.rawValue >= 2 ? .excited : .happy),
                            size: 104,
                            style: miloStyle,
                            animated: false
                        )
                        if phase == .noticing {
                            Text("!").font(.system(size: 26, weight: .black, design: .rounded)).foregroundStyle(colors.textOnAccent)
                                .frame(width: 30, height: 30).background(colors.accentStrong, in: Circle()).offset(x: 6, y: -6)
                        }
                    }
                    Text("You").font(Typography.caption).foregroundStyle(colors.textPrimary)
                }
                .position(me)
                .accessibilityHidden(true)
            }
        }
        .frame(height: 300)
    }

    // MARK: Suggestion

    private var suggestion: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text("Better together?").font(Typography.headline).foregroundStyle(colors.textPrimary)
                Text(
                    "\(viewModel.draft.title): \(viewModel.draft.days) days, \(viewModel.draft.mode.title.lowercased()), with a target of its own for each of you."
                )
                .font(Typography.subheadline).foregroundStyle(colors.textSecondary)
            }
            if viewModel.people.count > 1 {
                ForEach(viewModel.people) { person in
                    Button { viewModel.toggle(person.id) } label: {
                        HStack {
                            Image(systemName: viewModel.selected.contains(person.id) ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(colors.accentStrong)
                            Text(person.name).font(Typography.bodyEmphasis).foregroundStyle(colors.textPrimary)
                            Spacer()
                            Text(person.match.label).font(Typography.caption).foregroundStyle(colors.textSecondary)
                        }
                        .frame(minHeight: Size.minimumTouchTarget)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(viewModel.selected.contains(person.id) ? [.isSelected] : [])
                    .accessibilityIdentifier("match.person.\(person.id.rawValue.uuidString)")
                }
            }
            if case let .failed(message) = viewModel.outcome {
                NoticeBanner(message, kind: .error)
            }
            Button {
                Task { await viewModel.invite() }
            } label: {
                HStack {
                    if viewModel.outcome == .creating {
                        ProgressView().tint(colors.textOnAccent)
                    }
                    Text(viewModel.people.count > 1 && viewModel.invitees.count == viewModel.people
                        .count ? "Invite everyone" : "Invite \(viewModel.invitees.count)")
                }
            }
            .buttonStyle(.inIt(.primary, fullWidth: true))
            .disabled(viewModel.invitees.isEmpty || viewModel.outcome == .creating)
            .accessibilityIdentifier("match.invite")
            HStack {
                Button("Customize") { showEditor = true }.buttonStyle(.inIt(.secondary)).accessibilityIdentifier("match.customize")
                Spacer()
                Button("Continue solo") { dismiss() }.buttonStyle(.inIt(.tertiary)).accessibilityIdentifier("match.solo")
            }
            Button("Don't suggest these again") {
                Task {
                    await viewModel.dismissMatches()
                    dismiss()
                }
            }
            .font(Typography.caption).foregroundStyle(colors.textTertiary)
            .accessibilityIdentifier("match.dismiss")
        }
        .padding(Spacing.lg)
        .background(colors.surface, in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous).strokeBorder(colors.border, lineWidth: Size.hairline))
    }

    private func created(title: String, invited: Int) -> some View {
        VStack(spacing: Spacing.lg) {
            Spacer()
            MiloAvatarView(state: .celebrating, size: 150, style: miloStyle, animated: !reduceMotion).accessibilityHidden(true)
            Text("Invitations sent").font(Typography.title).foregroundStyle(colors.textPrimary).accessibilityIdentifier("match.sent")
            Text("\(title) starts when they say yes. Your own goal stays exactly as it is.")
                .font(Typography.subheadline).foregroundStyle(colors.textSecondary).multilineTextAlignment(.center)
            Spacer()
            Button("Done") { dismiss() }.buttonStyle(.inIt(.primary, fullWidth: true)).accessibilityIdentifier("match.done")
        }
    }
}

/// Change the name, length, mode, targets and people before inviting. Everything the person chose stays theirs to change.
struct SharedCommitmentEditorView: View {
    let viewModel: GoalMatchDiscoveryViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colors) private var colors
    @State private var dailyText = ""

    private var vm: GoalMatchDiscoveryViewModel {
        viewModel
    }

    var body: some View {
        @Bindable var model = viewModel
        NavigationStack {
            Form {
                Section("Name") { TextField("Shared commitment", text: $model.draft.title).accessibilityIdentifier("match.editor.title") }
                Section("How long") {
                    Picker("Days", selection: $model.draft.days) {
                        ForEach(GoalMatchingService.Draft.durations, id: \.self) { Text("\($0) days").tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
                Section {
                    Picker("Mode", selection: $model.draft.mode) {
                        ForEach(CommitmentMode.allCases) { mode in Text(mode.title).tag(mode) }
                    }
                    Text(model.draft.mode.detail).font(Typography.caption).foregroundStyle(colors.textSecondary)
                } header: { Text("Together, side by side or friendly competition") }
                Section("Targets") {
                    Stepper(
                        "Each day: \(Int(model.draft.dailyTarget)) \(model.draft.unitLabel)",
                        value: $model.draft.dailyTarget,
                        in: 1 ... 1000
                    )
                    if model.draft.mode == .together {
                        Stepper(
                            "Shared total: \(Int(model.draft.sharedTarget))",
                            value: $model.draft.sharedTarget,
                            in: 1 ... 100_000,
                            step: 5
                        )
                    }
                    Text("Everyone can set a target of their own when they join.").font(Typography.caption)
                        .foregroundStyle(colors.textSecondary)
                }
                Section("Invite") {
                    ForEach(vm.people) { person in
                        Toggle(
                            person.name,
                            isOn: Binding(get: { model.selected.contains(person.id) }, set: { _ in model.toggle(person.id) })
                        )
                    }
                }
            }
            .navigationTitle("Customize")
            .inlineTitle()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.accessibilityIdentifier("match.editor.done") }
            }
        }
    }
}
