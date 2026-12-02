import InItCore
import InItDesignSystem
import SwiftUI

/// The last stretch of onboarding, after the garden is complete and Milo's friends have gathered:
/// a time-lapse of the same tree over seven milestones, across one year, from Day 1 to Day 365, then two
/// lines and the way into Today.
///
/// It covers the screen once the flourish has played, and it cannot be skipped: there is no Skip,
/// nothing underneath can be tapped, and "I'm InIt" does not exist until the sequence is over. The
/// clock is a start date held by the view model, so being interrupted (a call, the app switcher)
/// resumes where the clock says rather than restarting or freezing. The picture is a pure function
/// of that clock (`TimelapseTimeline` and `LifetimeScene`).
///
/// The year shown is an illustration of steady growth. It is not a prediction and not anyone's real progress.
struct OnboardingEndingOverlay: View {
    let viewModel: OnboardingViewModel
    @Environment(\.colors) private var colors
    @Environment(\.reducedMotionEnabled) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var lastMilestone = 0
    @State private var haptic: MiloHaptic?
    @State private var hapticCount = 0
    #if DEBUG
        @State private var frames = EndingFrameStats()
    #endif

    /// How long the garden's own flourish plays before the time-lapse takes over.
    static func flourishDuration(reduceMotion: Bool) -> Double {
        reduceMotion ? 0.8 : 1.2
    }

    private var timeline: TimelapseTimeline {
        TimelapseTimeline(reduceMotion: reduceMotion)
    }

    var body: some View {
        if viewModel.endingHasBegun {
            // 30 frames a second is plenty for slow growth and a gentle sway, and halves the drawing work.
            TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: scenePhase != .active)) { context in
                content(elapsed: viewModel.endingElapsed(now: context.date), now: context.date)
                #if DEBUG
                    .overlay(alignment: .bottomLeading) {
                        // Debug builds only: lets a test read how steadily frames were delivered.
                        let _ = frames.tick(context.date)
                        Color.clear.frame(width: 1, height: 1)
                            .accessibilityElement()
                            .accessibilityLabel(frames.summary)
                            .accessibilityIdentifier("ending.frameStats")
                    }
                #endif
            }
            .endingHaptics(haptic, count: hapticCount)
            // The ending's clock only runs while the app is in the foreground: leaving pauses it and
            // coming back resumes from the same moment.
            .onChange(of: scenePhase, initial: true) { _, phase in
                viewModel.endingSceneActivity(isActive: phase == .active)
            }
        }
    }

    @ViewBuilder
    private func content(elapsed: Double, now: Date) -> some View {
        let flourish = Self.flourishDuration(reduceMotion: reduceMotion)
        let t = elapsed - flourish
        let cover = reduceMotion ? (t > 0 ? 1.0 : 0) : TimelapseTimeline.smooth(t / 0.5)
        if t > -0.01 {
            let age = timeline.age(at: max(0, t))
            let milestone = TimelapseTimeline.milestoneIndex(atAge: age)
            let showFirst = t >= timeline.firstMessageAt
            let showSecond = t >= timeline.secondMessageAt
            let showButton = t >= timeline.buttonAt
            ZStack {
                LifetimeScene(
                    leaves: viewModel.garden.leaves,
                    peas: viewModel.garden.peas,
                    age: age,
                    time: reduceMotion ? 0 : now.timeIntervalSinceReferenceDate,
                    style: viewModel.style,
                    milo: showSecond ? .waving : .happy
                )
                .ignoresSafeArea()
                // Morning, then afternoon, then golden hour: a warm wash that deepens from Day 66 on.
                LinearGradient(
                    colors: [Color(red: 1, green: 0.78, blue: 0.4).opacity(0), Color(red: 1, green: 0.7, blue: 0.3)],
                    startPoint: .top, endPoint: .bottom
                )
                .opacity(0.24 * TimelapseTimeline.smooth((age - 3) / 3))
                .blendMode(.multiply)
                .ignoresSafeArea()
                .allowsHitTesting(false)
                VStack(spacing: Spacing.md) {
                    dayCounter(age: age, milestone: milestone)
                    narrationView(age: age, showFirst: showFirst, showSecond: showSecond)
                    Spacer(minLength: 0)
                    if showButton {
                        Button {
                            Task { await viewModel.advance() }
                        } label: {
                            HStack(spacing: Spacing.sm) {
                                if viewModel.isWorking {
                                    ProgressView().tint(colors.textOnAccent)
                                }
                                Text("I'm InIt")
                            }
                        }
                        .buttonStyle(.inIt(.primary, fullWidth: true))
                        .disabled(viewModel.isWorking)
                        .transition(.opacity.combined(with: .offset(y: 10)))
                        .accessibilityIdentifier("onboarding.continue")
                    }
                }
                .padding(.horizontal, Spacing.screenMargin)
                .padding(.top, Spacing.xl)
                .padding(.bottom, Spacing.md)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.6), value: showButton)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
            .background(GardenPalette.paper.color.ignoresSafeArea())
            .opacity(cover)
            // While it is covering the screen, nothing underneath is reachable, and nothing on it
            // can end it early: the only control is the button that appears at the end.
            .contentShape(Rectangle())
            .allowsHitTesting(true)
            .onChange(of: beatIndex(at: elapsed)) { old, new in
                // One beat at a time, and never a catch-up of beats already passed.
                if new == old + 1 {
                    play(beat: new)
                }
            }
            .onChange(of: milestone) { _, new in
                guard new > lastMilestone else { return }
                lastMilestone = new
                AccessibilityNotification.Announcement(TimelapseTimeline.milestones[new].spoken).post()
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("onboarding.ending")
        }
    }

    /// Milo's words for the stage the story is at, then the closing lines. Each swaps for the next
    /// in place, so the text changes alongside the garden rather than stacking up.
    private func narrationView(age: Double, showFirst: Bool, showSecond: Bool) -> some View {
        let narration = timeline.narration(atAge: age)
        return VStack(spacing: Spacing.sm) {
            if showFirst {
                Text("Good things grow together.")
                    .font(Typography.title)
                    .foregroundStyle(GardenPalette.ink.color)
                    .transition(.opacity.combined(with: .offset(y: 8)))
                Text("Your journey starts today.")
                    .font(Typography.headline)
                    .foregroundStyle(GardenPalette.ink.color.opacity(0.75))
                    .opacity(showSecond ? 1 : 0)
            } else if let narration {
                VStack(spacing: Spacing.xs) {
                    // The finale is a fixed, sunlit illustration, so its bubbles are light too.
                    SpeechBubble(narration.line, tail: .bottom, onIllustration: true)
                        .id(narration.line)
                        .transition(.opacity.combined(with: .scale(scale: 0.96)))
                    if let follow = narration.follow {
                        SpeechBubble(follow, tail: .bottom, onIllustration: true)
                            .transition(.opacity.combined(with: .scale(scale: 0.96)))
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
        .multilineTextAlignment(.center)
        .padding(typeSize.isAccessibilitySize ? Spacing.md : 0)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.45), value: narration?.line)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.45), value: narration?.follow)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.8), value: showFirst)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.8), value: showSecond)
        .accessibilityIdentifier("onboarding.ending.message")
    }

    private func dayCounter(age: Double, milestone: Int) -> some View {
        Text(TimelapseTimeline.dayText(atAge: age))
            .font(Typography.numeral)
            .lineLimit(1)
            .minimumScaleFactor(0.4)
            .foregroundStyle(GardenPalette.ink.color)
            .padding(.horizontal, Spacing.md)
            .padding(.vertical, Spacing.xs)
            .background(Capsule().fill(GardenPalette.paper.color.opacity(0.9)))
            .accessibilityLabel(TimelapseTimeline.milestones[milestone].spoken)
            .accessibilityIdentifier("onboarding.ending.day")
    }

    /// One haptic per beat: soft at Day 7, light at 30, a subtle tap at 60, medium at 100, strong at
    /// 200, then a short rising pattern for the Day 365 reveal. Nothing buzzes while the counter
    /// climbs. Beats are edges of the foreground clock, so the app being backgrounded neither fires
    /// them early nor replays them afterwards.
    private func beats() -> [(time: Double, kind: MiloHaptic)] {
        let flourish = Self.flourishDuration(reduceMotion: reduceMotion)
        let timeline = timeline
        let finale = timeline.arrival(of: 6)
        var beats: [(time: Double, kind: MiloHaptic)] = []
        beats.append((timeline.arrival(of: 1), .soft))
        beats.append((timeline.arrival(of: 2), .light))
        beats.append((timeline.arrival(of: 3), .selection))
        beats.append((timeline.arrival(of: 4), .medium))
        beats.append((timeline.arrival(of: 5), .heavy))
        beats.append((finale, .heavy))
        beats.append((finale + 0.2, .medium))
        beats.append((finale + 0.42, .light))
        beats.append((finale + 0.8, .success))
        return beats.map { (time: $0.time + flourish, kind: $0.kind) }
    }

    private func beatIndex(at elapsed: Double) -> Int {
        beats().filter { $0.time <= elapsed }.count
    }

    private func play(beat index: Int) {
        guard index > 0, index <= beats().count else { return }
        haptic = beats()[index - 1].kind
        hapticCount += 1
    }
}

extension View {
    /// Plays the ending's haptics. Kept separate so the overlay's body stays about the picture.
    func endingHaptics(_ haptic: MiloHaptic?, count: Int) -> some View {
        miloHaptic(haptic, trigger: count)
    }
}
