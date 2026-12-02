import InItCore
import InItDesignSystem
import SwiftUI

/// The walkthrough on screen: the app dimmed with a rounded window over the control being
/// explained, Milo beside it, and what he says. It sits over the real screens and swallows taps, so
/// nothing under it (a check-in, a friend request, a circle) can be triggered by accident; tapping
/// moves the tour on.
struct TutorialOverlay: View {
    let coordinator: TutorialCoordinator
    let frames: [TutorialTarget: CGRect]
    let size: CGSize
    let insets: EdgeInsets
    @Environment(\.reducedMotionEnabled) private var reduceMotion
    @Environment(\.colors) private var colors
    /// What the guide (Milo and his bubble) measures, so the room kept for it follows the text size.
    @State private var guideHeight = Size.tourGuideEstimate

    private var step: TutorialStep? {
        coordinator.currentStep
    }

    /// The window to cut in the dimming: the target's frame, or the tab-bar slot for a tab. `nil`
    /// when the control isn't on screen yet (still loading, or off screen): the tour carries on
    /// with Milo speaking over the dimmed screen.
    private var spotlight: CGRect? {
        guard let step else { return nil }
        if let tab = step.spotlightsTab, let bar = frames[.tabBar], let slot = AppTab.allCases.firstIndex(of: tab) {
            let width = bar.width / CGFloat(AppTab.allCases.count)
            return CGRect(x: bar.minX + width * CGFloat(slot), y: bar.minY, width: width, height: bar.height).insetBy(
                dx: Spacing.xs,
                dy: Spacing.xxs
            )
        }
        if let frame = frames[step.target], frame.width > 1, frame.height > 1 {
            return frame.insetBy(dx: -Size.tourSpotlightPadding, dy: -Size.tourSpotlightPadding)
        }
        if step.target == .editProfile {
            // The pencil in the navigation bar isn't always reported: it is at the top trailing edge.
            return CGRect(
                x: size.width - Size.tourPencilWidth - Size.tourPencilInset, y: insets.top,
                width: Size.tourPencilWidth, height: Size.minimumTouchTarget
            )
        }
        return nil
    }

    var body: some View {
        ZStack {
            dim
            if let spotlight {
                RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                    .stroke(Overlay.highlight, lineWidth: Size.selectionStroke)
                    .frame(width: spotlight.width, height: spotlight.height)
                    .position(x: spotlight.midX, y: spotlight.midY)
                    .allowsHitTesting(false)
            }
            guide
            controls
        }
        .animation(Motion.tour(reduceMotion: reduceMotion), value: step?.id)
        .animation(Motion.tour(reduceMotion: reduceMotion), value: spotlight)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("tutorial.overlay")
        .onChange(of: step?.id) { _, _ in
            if let line = step?.line {
                AccessibilityNotification.Announcement(line).post()
            }
        }
    }

    // MARK: Dimming with a window

    private var dim: some View {
        Overlay.scrim
            .mask {
                Rectangle()
                    .overlay(alignment: .topLeading) {
                        if let spotlight {
                            RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                                .frame(width: spotlight.width, height: spotlight.height)
                                .offset(x: spotlight.minX, y: spotlight.minY)
                                .blendMode(.destinationOut)
                        }
                    }
                    .compositingGroup()
            }
            .ignoresSafeArea()
            .contentShape(Rectangle())
            .onTapGesture { coordinator.advance() }
            .accessibilityElement()
            .accessibilityLabel("Next")
            .accessibilityHint("Goes to the next part of the tour")
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("tutorial.next")
    }

    // MARK: Milo and what he says

    /// Milo and his bubble go on the side of the spotlight with room, so they never cover it.
    private var guide: some View {
        let bubbleWidth = min(size.width - 2 * Spacing.screenMargin, Size.tourBubbleMaximumWidth)
        // Measured, not guessed: a large text size makes the bubble taller and the room kept for it grows with it.
        let groupHeight = guideHeight
        let target = spotlight
        // Room below the spotlight stops at the tab bar, which Milo and his bubble must not cover.
        let floor = (frames[.tabBar]?.minY ?? size.height - insets.bottom) - Self.controlsBand
        let below = target.map { floor - $0.maxY >= groupHeight + Spacing.xl } ?? false
        // And never under the pause and Skip controls at the top.
        let controlsBottom = insets.top + Size.minimumTouchTarget + Spacing.lg
        let wanted: CGFloat = if let target {
            below
                ? target.maxY + Spacing.lg + groupHeight / 2
                : max(controlsBottom + groupHeight / 2, target.minY - Spacing.lg - groupHeight / 2)
        } else {
            size.height * 0.42
        }
        // However it is placed, Milo and his bubble end above the pause and Skip row.
        let centerY = min(wanted, floor - groupHeight / 2 - 8)
        let centerX = min(
            max(target?.midX ?? size.width / 2, bubbleWidth / 2 + Spacing.screenMargin),
            size.width - bubbleWidth / 2 - Spacing.screenMargin
        )
        return VStack(spacing: Spacing.xs) {
            if !below, target != nil {
                bubble(width: bubbleWidth, tail: .bottom)
                MiloAvatarView(state: .waving, size: Size.miloTour, animated: !reduceMotion)
            } else {
                MiloAvatarView(state: .happy, size: Size.miloTour, animated: !reduceMotion)
                bubble(width: bubbleWidth, tail: .top)
            }
        }
        .frame(width: bubbleWidth)
        .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { guideHeight = $0 }
        .position(x: centerX, y: centerY)
        .allowsHitTesting(false)
    }

    private func bubble(width: CGFloat, tail: SpeechBubble.Tail) -> some View {
        SpeechBubble(step?.line ?? "", tail: tail)
            .frame(width: width)
            .id(step?.id)
            .transition(.opacity.combined(with: .scale(scale: 0.96)))
            .accessibilityIdentifier("tutorial.line")
    }

    // MARK: Progress, pause, skip

    /// The height the pause, progress and Skip row takes just above the tab bar (or the home
    /// indicator). It sits at the bottom, never at the top, because the app's own header (title,
    /// chat, bell) lives right under the status bar, and a 44 pt row there covers it on small phones.
    static let controlsBand: CGFloat = 60

    private var controls: some View {
        VStack {
            Spacer()
            HStack(alignment: .center) {
                Button {
                    coordinator.state == .paused ? coordinator.resume() : coordinator.pause()
                } label: {
                    Image(systemName: coordinator.state == .paused ? "play.fill" : "pause.fill")
                        .font(Typography.footnoteStrong)
                        .frame(width: Size.minimumTouchTarget, height: Size.minimumTouchTarget)
                        .background(Circle().fill(Overlay.highlight))
                        .foregroundStyle(colors.accentStrong)
                }
                .accessibilityLabel(coordinator.state == .paused ? "Resume the tour" : "Pause the tour")
                .accessibilityIdentifier("tutorial.pause")
                Spacer()
                progress
                Spacer()
                Button("Skip") { coordinator.skip() }
                    .font(Typography.bodyEmphasis)
                    .foregroundStyle(Overlay.onScrim)
                    .frame(minWidth: Size.minimumTouchTarget, minHeight: Size.minimumTouchTarget)
                    .accessibilityLabel("Skip the tour")
                    .accessibilityIdentifier("tutorial.skip")
            }
            .padding(.horizontal, Spacing.sm)
            .padding(.vertical, 4)
            .background(Capsule().fill(Color.black.opacity(0.35)))
            .padding(.horizontal, Spacing.md)
            .padding(.bottom, (frames[.tabBar].map { size.height - $0.minY } ?? insets.bottom) + 8)
        }
    }

    /// One small segment per stop, filling as the tour goes, so the length of the tour is clear
    /// without a number.
    private var progress: some View {
        HStack(spacing: Spacing.xs) {
            ForEach(Array(coordinator.steps.enumerated()), id: \.offset) { position, _ in
                Capsule()
                    .fill(position <= coordinator.index ? Overlay.segmentReached : Overlay.segmentAhead)
                    .frame(width: position == coordinator.index ? Size.tourSegmentActive : Size.tourSegment, height: Size.tourSegmentHeight)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Step \(coordinator.index + 1) of \(coordinator.steps.count)")
        .accessibilityIdentifier("tutorial.progress")
    }
}

/// Puts the tour over a screen: reads the frames of tagged controls in that screen and draws the
/// overlay above them. Used on the app's root and on each sheet the tour opens, because a sheet
/// covers everything beneath it, the overlay included.
private struct TutorialLayer: ViewModifier {
    let coordinator: TutorialCoordinator?
    /// The root layer steps aside while a sheet the tour opened shows its own, so there is only ever
    /// one set of tour controls on screen (and for VoiceOver).
    var isRoot = false

    private var isShown: Bool {
        guard let coordinator, coordinator.isActive else { return false }
        if isRoot, coordinator.showsGoalEditor || coordinator.currentStep?.presentation == .friends {
            return false
        }
        return true
    }

    func body(content: Content) -> some View {
        content.overlayPreferenceValue(TutorialTargetKey.self) { anchors in
            // The outer reader respects the safe area, so it knows the real insets (status bar, home
            // indicator); the inner one covers the whole screen, which is what the spotlight uses.
            GeometryReader { safe in
                GeometryReader { screen in
                    if let coordinator, isShown {
                        TutorialOverlay(
                            coordinator: coordinator,
                            frames: anchors.mapValues { screen[$0] },
                            size: screen.size,
                            insets: safe.safeAreaInsets
                        )
                        .transition(.opacity)
                    }
                }
                .ignoresSafeArea()
            }
        }
    }
}

/// Wires the tour into the tab shell: selects the tab each step is about, opens the real screens
/// some steps show (the goal editor, never saved; Friends), and stops time when the app leaves the
/// foreground.
private struct TutorialHost: ViewModifier {
    let coordinator: TutorialCoordinator?
    @Binding var selection: AppTab
    let dependencies: AppDependencies
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .modifier(TutorialLayer(coordinator: coordinator, isRoot: true))
            .onChange(of: coordinator?.currentStep?.tab) { _, tab in
                if let tab, tab != selection {
                    selection = tab
                }
            }
            .onChange(of: scenePhase) { _, phase in
                coordinator?.setForeground(phase == .active)
            }
            .sheet(isPresented: .constant(coordinator?.showsGoalEditor == true && coordinator?.isActive == true)) {
                // The real goal editor, shown for a moment so the person sees what planting a goal
                // looks like. It cannot be touched and has no way to save anything.
                GoalEditorView(
                    viewModel: GoalEditorViewModel(dependencies: dependencies, goal: nil, category: nil, newGoalID: GoalID()),
                    onSaved: { _ in }
                )
                .allowsHitTesting(false)
                .interactiveDismissDisabled()
                .modifier(TutorialLayer(coordinator: coordinator))
            }
            .sheet(isPresented: .constant(coordinator?.currentStep?.presentation == .friends && coordinator?.isActive == true)) {
                NavigationStack { FriendsView(dependencies: dependencies) }
                    .allowsHitTesting(false)
                    .interactiveDismissDisabled()
                    .modifier(TutorialLayer(coordinator: coordinator))
            }
    }
}

extension View {
    func tutorialHost(_ coordinator: TutorialCoordinator?, selection: Binding<AppTab>, dependencies: AppDependencies) -> some View {
        modifier(TutorialHost(coordinator: coordinator, selection: selection, dependencies: dependencies))
    }
}
