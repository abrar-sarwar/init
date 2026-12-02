import InItCore
import InItDesignSystem
import SwiftUI

/// The session itself: a calm room, a big clock, almost nothing else. Pause and finish are the only controls that matter;
/// sound and the room's scene are one tap away and never start by themselves.
@MainActor
struct FocusSessionView: View {
    let controller: FocusSessionController
    let onMinimise: () -> Void
    @State private var player = AmbientSoundPlayer()
    @State private var sound: AmbientSound = .silence
    @State private var volume: Float = 0.5
    @State private var confirmEnd = false
    @State private var showEnvironments = false
    @Environment(\.colors) private var colors
    @Environment(\.reducedMotionEnabled) private var reduceMotion

    var body: some View {
        // The clock is read from timestamps once a second; nothing counts down in memory.
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            content
                .task(id: Int(Date().timeIntervalSince1970)) { await controller.refresh() }
        }
        .background(colors.background.ignoresSafeArea())
        .confirmationDialog("End this session?", isPresented: $confirmEnd, titleVisibility: .visible) {
            Button("End and save \(FocusStatsBuilder.duration(controller.snapshot?.focusedSeconds ?? 0))", role: .destructive) {
                Task {
                    player.stop()
                    await controller.end()
                    onMinimise()
                }
            }
            Button("Keep focusing", role: .cancel) {}
        } message: {
            Text("What you've done so far still counts.")
        }
        .sheet(isPresented: $showEnvironments) {
            FocusEnvironmentPicker(
                selection: Binding(get: { controller.environment }, set: { controller.environment = $0 }),
                unlocked: Set(FocusEnvironment.allCases)
            )
            .presentationDetents([.medium])
        }
        .onChange(of: controller.active == nil) { _, ended in
            if ended {
                player.stop()
                onMinimise()
            }
        }
        .onDisappear { player.stop() }
        .accessibilityIdentifier("screen.focusSession")
    }

    private var snapshot: FocusClockSnapshot? {
        controller.snapshot
    }

    private var content: some View {
        VStack(spacing: 0) {
            topBar
            FocusSceneHost(
                environment: controller.active?.environment ?? controller.environment, snapshot: snapshot, roster: controller.roomRoster,
                peopleStates: Dictionary(controller.roomPeople.map { ($0.userID, $0.state) }, uniquingKeysWith: { a, _ in a }),
                myState: stateForMe
            )
            .frame(maxHeight: 340)
            .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
            .padding(.horizontal, Spacing.screenMargin)
            Spacer(minLength: Spacing.md)
            clock
            Spacer(minLength: Spacing.md)
            if !controller.roomPeople.isEmpty {
                people
            }
            controls
        }
        .padding(.bottom, Spacing.lg)
    }

    private var stateForMe: MiloAnimationState {
        guard let snapshot else { return .idle }
        if !controller.isRunning {
            return .relaxed
        }
        return snapshot.phase.isBreak ? .relaxed : .focused
    }

    private var topBar: some View {
        HStack {
            Button { onMinimise() } label: { Image(systemName: "chevron.down").frame(
                width: Size.minimumTouchTarget,
                height: Size.minimumTouchTarget
            ) }
            .accessibilityLabel("Minimise").accessibilityIdentifier("lockin.minimise")
            Spacer()
            VStack(spacing: 0) {
                Text(controller.active?.title.isEmpty == false ? controller.active?
                    .title ?? "" : (controller.active?.clock.plan.kind.title ?? "Focus"))
                    .font(Typography.headline).lineLimit(1)
                if let cycle = snapshot, let total = cycle.totalCycles, total > 1 {
                    Text("Round \(min(cycle.cycle, total)) of \(total)").font(Typography.caption).foregroundStyle(colors.textSecondary)
                }
            }
            Spacer()
            Menu {
                Section("Ambient sound") {
                    ForEach(AmbientSound.allCases) { option in
                        Button { choose(option) } label: { Label(
                            option.title,
                            systemImage: sound == option ? "checkmark" : option.symbolName
                        ) }
                    }
                }
                Button { showEnvironments = true } label: { Label("Change scene", systemImage: "photo") }
            } label: { Image(systemName: sound == .silence ? "speaker.slash" : "speaker.wave.2").frame(
                width: Size.minimumTouchTarget,
                height: Size.minimumTouchTarget
            ) }
            .accessibilityLabel("Sound and scene").accessibilityIdentifier("focus.sound")
        }
        .foregroundStyle(colors.textPrimary)
        .padding(.horizontal, Spacing.sm)
    }

    private func choose(_ option: AmbientSound) {
        sound = option
        player.volume = volume
        player.play(option)
    }

    private var clock: some View {
        VStack(spacing: Spacing.xs) {
            Text(snapshot?.phaseCaption.uppercased() ?? "")
                .font(Typography.label).tracking(1.4).foregroundStyle(colors.textSecondary)
                .accessibilityIdentifier("lockin.phase")
            Text(snapshot?.clockText ?? "--:--")
                .font(.system(size: 76, weight: .heavy, design: .rounded)).monospacedDigit()
                .minimumScaleFactor(0.6).lineLimit(1)
                .foregroundStyle(snapshot?.phase.isBreak == true ? colors.accentStrong : colors.textPrimary)
                .contentTransition(.numericText())
                .accessibilityIdentifier("lockin.clock")
            if let snapshot, snapshot.phaseRemaining != nil {
                ProgressView(value: snapshot.phaseProgress).tint(colors.accentStrong).frame(maxWidth: 220)
                    .accessibilityHidden(true)
            }
            if snapshot?.phase.isBreak == true {
                Text("Stand up, stretch, sip some water.").font(Typography.subheadline).foregroundStyle(colors.textSecondary)
            } else if controller.clockWasAdjusted {
                Text("The device clock changed. The timer didn't.").font(Typography.caption).foregroundStyle(colors.textTertiary)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(snapshot?.phaseCaption ?? "Focus"), \(snapshot.map { spoken($0) } ?? "")")
    }

    private func spoken(_ snapshot: FocusClockSnapshot) -> String {
        let seconds = Int(snapshot.phaseRemaining ?? snapshot.phaseElapsed)
        let m = seconds / 60, s = seconds % 60
        return "\(m) minutes \(s) seconds \(snapshot.phaseRemaining == nil ? "so far" : "left")"
    }

    private var people: some View {
        VStack(spacing: Spacing.xs) {
            HStack(spacing: Spacing.md) {
                ForEach(controller.roomPeople.prefix(6)) { person in
                    VStack(spacing: 2) {
                        Circle().fill(color(for: person.state)).frame(width: 8, height: 8)
                        Text(person.isViewer ? "You" : person.name.split(separator: " ").first.map(String.init) ?? person.name)
                            .font(Typography.caption).lineLimit(1)
                        Text(status(person)).font(Typography.label).foregroundStyle(colors.textSecondary)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("\(person.name), \(status(person))")
                    .accessibilityIdentifier("lockin.person")
                }
            }
            if let room = controller.room {
                Text("Together: \(FocusStatsBuilder.duration(room.combinedSeconds))").font(Typography.caption)
                    .foregroundStyle(colors.textSecondary)
                    .accessibilityIdentifier("lockin.together")
            }
            Text("Status is what people chose to show. InIt can't tell if anyone is concentrating.")
                .font(Typography.label).foregroundStyle(colors.textTertiary)
        }
        .padding(.bottom, Spacing.sm)
    }

    private func status(_ person: FocusSessionController.RoomPerson) -> String {
        switch person.state {
        case .left: "Finished"
        case .paused: "Away"
        case .focusing:
            // In a Pomodoro room everyone follows the room's rhythm, so the person's own phase is the room's.
            controller.room?.room.pomodoro != nil && snapshot?.phase.isBreak == true ? "On break" : "Focusing"
        }
    }

    private func color(for state: FocusParticipation.State) -> Color {
        switch state {
        case .focusing: colors.success
        case .paused: colors.warning
        case .left: colors.textTertiary
        }
    }

    private var controls: some View {
        VStack(spacing: Spacing.sm) {
            if snapshot?.phase.isBreak == true {
                Button { Task { await controller.skipBreak() } } label: { Label("Skip break", systemImage: "forward.end") }
                    .buttonStyle(.inIt(.tertiary))
                    .accessibilityIdentifier("focus.skipBreak")
            }
            controlRow
        }
    }

    private var controlRow: some View {
        HStack(spacing: Spacing.lg) {
            Button { confirmEnd = true } label: {
                Label("Finish", systemImage: "flag.checkered")
            }
            .buttonStyle(.inIt(.secondary))
            .accessibilityIdentifier("lockin.leave")
            Button {
                Task {
                    if controller.isRunning {
                        await controller.pause()
                    } else {
                        await controller.resume()
                    }
                }
            } label: {
                Image(systemName: controller.isRunning ? "pause.fill" : "play.fill")
                    .font(.title2.weight(.bold)).foregroundStyle(colors.textOnAccent)
                    .frame(width: 72, height: 72).background(colors.accentStrong, in: Circle())
            }
            .accessibilityLabel(controller.isRunning ? "Pause" : "Resume")
            .accessibilityIdentifier("lockin.pause")
        }
        .padding(.horizontal, Spacing.screenMargin)
    }
}

struct FocusEnvironmentPicker: View {
    @Binding var selection: FocusEnvironment
    let unlocked: Set<FocusEnvironment>
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colors) private var colors

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: Spacing.md)], spacing: Spacing.md) {
                    ForEach(FocusEnvironment.allCases) { env in
                        let isOpen = unlocked.contains(env) || env.isUnlockedByDefault
                        Button {
                            if isOpen {
                                selection = env
                                dismiss()
                            }
                        } label: {
                            VStack(alignment: .leading, spacing: Spacing.xs) {
                                FocusSceneView(look: env.look, dusk: env == .nightStudy ? 0.7 : 0.1, growth: 0.6, isBreak: false, milos: [])
                                    .frame(height: 110)
                                    .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                                        .strokeBorder(
                                            selection == env ? colors.accentStrong : colors.border,
                                            lineWidth: selection == env ? 3 : Size.hairline
                                        ))
                                    .opacity(isOpen ? 1 : 0.5)
                                Text(env.title).font(Typography.bodyEmphasis).foregroundStyle(colors.textPrimary)
                                Text(isOpen ? env.detail : (FocusRewards.requirement(for: env) ?? "Earned by focusing"))
                                    .font(Typography.caption)
                                    .foregroundStyle(colors.textSecondary).lineLimit(2)
                            }
                        }
                        .buttonStyle(.plain)
                        .disabled(!isOpen)
                        .accessibilityAddTraits(selection == env ? [.isSelected] : [])
                        .accessibilityIdentifier("focus.env.\(env.rawValue)")
                    }
                }
                .padding(Spacing.screenMargin)
            }
            .background(colors.background)
            .navigationTitle("Scene")
            .inlineTitle()
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}
