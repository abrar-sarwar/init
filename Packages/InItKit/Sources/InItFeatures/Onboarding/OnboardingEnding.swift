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
    /// A hidden copy, built while the last question is still on screen: the finale's real view tree,
    /// held still at one moment, so every view it shows is made once ahead of time (the first making of
    /// a view costs a frame of setup) and the first second of the year starts recording in the
    /// background. Its clocks are paused; it plays no haptics, does not touch the ending's clock and
    /// cannot be seen, tapped or read by VoiceOver.
    var warmup: WarmupMoment?

    enum WarmupMoment {
        /// The first frame of the year.
        case start
        /// The closing lines and the button.
        case end
    }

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
        reduceMotion ? 0.3 : 1.7
    }

    private var timeline: TimelapseTimeline {
        TimelapseTimeline(reduceMotion: reduceMotion)
    }

    #if DEBUG
        /// The frame statistics are only gathered for the performance test, which uses the demo.
        private static let measuresFrames = ProcessInfo.processInfo.arguments.contains("--ui-test-ending-demo")
    #endif

    /// Where the clock is: the real one, or the moment a warm-up copy is held at.
    private func elapsed(at date: Date) -> Double {
        let flourish = Self.flourishDuration(reduceMotion: reduceMotion)
        return switch warmup {
        case .start: flourish + 0.02
        case .end: flourish + timeline.buttonAt + 0.1
        case nil: viewModel.endingElapsed(now: date)
        }
    }

    var body: some View {
        if warmup != nil || viewModel.endingHasBegun {
            let live = warmup == nil
            // Two layers on two clocks, so the words never make the picture redraw and the picture
            // never makes the words re-lay-out: the picture on every refresh of the screen (its
            // layers are recorded ahead, so a frame is only painting), the counter, the narration and
            // the button at 10 a second.
            ZStack {
                TimelineView(.animation(minimumInterval: nil, paused: !live || scenePhase != .active)) { context in
                    #if DEBUG
                        // Debug builds, performance test only: how steadily frames are delivered.
                        let _ = Self.measuresFrames && live ? frames.tick(context.date) : ()
                    #endif
                    sceneLayer(elapsed: elapsed(at: context.date), now: context.date)
                    #if DEBUG
                        .overlay(alignment: .bottomLeading) {
                            if Self.measuresFrames, live {
                                Color.clear.frame(width: 1, height: 1)
                                    .accessibilityElement()
                                    .accessibilityLabel(frames.summary)
                                    .accessibilityIdentifier("ending.frameStats")
                            }
                        }
                    #endif
                }
                TimelineView(.animation(minimumInterval: 1.0 / 10.0, paused: !live || scenePhase != .active)) { context in
                    textLayer(elapsed: elapsed(at: context.date))
                }
            }
            .endingHaptics(haptic, count: hapticCount)
            // The recordings made for the finale are no longer needed once it has gone.
            .onDisappear {
                if live {
                    LifetimeScene.releaseRecordings()
                }
            }
            // The ending's clock only runs while the app is in the foreground: leaving pauses it and
            // coming back resumes from the same moment.
            .onChange(of: scenePhase, initial: true) { _, phase in
                if live {
                    viewModel.endingSceneActivity(isActive: phase == .active)
                }
            }
            // A warm-up copy is drawn, but so faintly it can never be seen: drawn once, its fonts and
            // shapes are ready on the GPU too, which a hidden view would not be.
            .opacity(live ? 1 : 0.001)
            .allowsHitTesting(live)
            .accessibilityHidden(!live)
        }
    }

    /// What the time-lapse looks like at `elapsed`: a pure function of the clock.
    @ViewBuilder
    private func sceneLayer(elapsed: Double, now: Date) -> some View {
        let flourish = Self.flourishDuration(reduceMotion: reduceMotion)
        let t = elapsed - flourish
        let cover = reduceMotion ? (t > 0 ? 1.0 : 0) : TimelapseTimeline.smooth(t / 0.8)
        if t > -0.01 {
            let age = timeline.age(at: max(0, t))
            let showSecond = t >= timeline.secondMessageAt
            ZStack {
                #if DEBUG
                    // Measurement control: with this argument the picture is not drawn at all, so the
                    // frame pacing of the timeline itself (the simulator's floor) can be read.
                    if ProcessInfo.processInfo.arguments.contains("--ui-test-ending-blank") {
                        Color.clear
                    } else {
                        LifetimeScene(
                            leaves: viewModel.garden.leaves,
                            peas: viewModel.garden.peas,
                            age: age,
                            time: reduceMotion ? 0 : now.timeIntervalSinceReferenceDate,
                            style: viewModel.style,
                            milo: showSecond ? .waving : .happy,
                            onlyRecorded: true,
                            prepares: warmup != .end
                        )
                        .ignoresSafeArea()
                    }
                #else
                    LifetimeScene(
                        leaves: viewModel.garden.leaves,
                        peas: viewModel.garden.peas,
                        age: age,
                        time: reduceMotion ? 0 : now.timeIntervalSinceReferenceDate,
                        style: viewModel.style,
                        milo: showSecond ? .waving : .happy,
                        onlyRecorded: true,
                        prepares: warmup != .end
                    )
                    .ignoresSafeArea()
                #endif

                FinaleLight(age: age)
                #if DEBUG
                    if !ProcessInfo.processInfo.arguments.contains("--ui-test-finale-nocinema") {
                        CinematicFrame(cover: cover)
                    }
                #else
                    CinematicFrame(cover: cover)
                #endif
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // No dark backing: while the year dissolves in, the garden it grows from shows through.
            .opacity(cover)
            // While it is covering the screen, nothing underneath is reachable.
            .contentShape(Rectangle())
            .allowsHitTesting(true)
            .accessibilityHidden(true)
        }
    }

    /// The button that ends onboarding.
    private var finishButton: some View {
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
    }

    /// The day counter, Milo's words and the button.
    @ViewBuilder
    private func textLayer(elapsed: Double) -> some View {
        let flourish = Self.flourishDuration(reduceMotion: reduceMotion)
        let t = elapsed - flourish
        if t > -0.01 {
            let age = timeline.age(at: max(0, t))
            let milestone = TimelapseTimeline.milestoneIndex(atAge: age)
            let showFirst = t >= timeline.firstMessageAt
            let showSecond = t >= timeline.secondMessageAt
            let showButton = t >= timeline.buttonAt
            let cover = reduceMotion ? (t > 0 ? 1.0 : 0) : pow(TimelapseTimeline.smooth(t / 1.8), 2)
            VStack(spacing: Spacing.sm) {
                VStack(spacing: Spacing.sm) {
                    dayCounter(age: age, milestone: milestone)
                    narrationView(age: age, showFirst: showFirst, showSecond: showSecond)
                }
                // A soft shade behind the words, so they read over snow and bright sky alike: no box,
                // just darkness fading out at the edges.
                .background {
                    // Deeper for the closing lines, which sit over the top of the tree (snow, the star).
                    EllipticalGradient(
                        colors: [.black.opacity(0.5), .black.opacity(0.3), .clear],
                        center: .center,
                        startRadiusFraction: 0,
                        endRadiusFraction: 0.5
                    )
                    .opacity(showFirst ? 1 : 0.8)
                    .padding(.horizontal, -80)
                    .padding(.vertical, showFirst ? -90 : -60)
                    .animation(reduceMotion ? nil : .easeOut(duration: 1.0), value: showFirst)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
                Spacer(minLength: 0)
                if showButton {
                    finishButton
                        .disabled(viewModel.isWorking)
                        .transition(.opacity.combined(with: .offset(y: 10)))
                        // A warm-up copy's button is not the button: it never answers to the real name.
                        .accessibilityIdentifier(warmup == nil ? "onboarding.continue" : "onboarding.warmup.continue")
                }
            }
            // The same button, built out of sight while the year plays: the first time a view is
            // made costs a frame of setup, and this way that frame is spent here, not as it appears.
            .background(alignment: .bottom) {
                if !showButton {
                    finishButton
                        .hidden()
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, Spacing.screenMargin)
            .padding(.top, Spacing.xl)
            .padding(.bottom, Spacing.md)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.6), value: showButton)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
            .opacity(cover)
            // A soft tick for every week the counter passes, so the year is felt as it rolls by, growing
            // firmer through the seasons toward Day 365. At most one per update, never a burst.
            .onChange(of: Int(TimelapseTimeline.day(atAge: age) / 7)) { old, new in
                guard new > old, t > 0, t < timeline.arrival(of: 6) else { return }
                let day = TimelapseTimeline.day(atAge: age)
                haptic = day < 120 ? .soft : (day < 270 ? .light : .medium)
                hapticCount += 1
            }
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

    /// The title card for the stage the story is at, then the closing lines. Plain type straight on
    /// the picture, over a soft scrim for legibility: no bubble, no box. Each card swaps for the next
    /// in place with a slow dissolve.
    private func narrationView(age: Double, showFirst: Bool, showSecond: Bool) -> some View {
        let line = timeline.narration(atAge: age)
        return VStack(spacing: Spacing.sm) {
            if showFirst {
                // The year shown is an illustration of steady growth, not a prediction: "could".
                Text("This is what your tree could look like.")
                    .font(Typography.hero)
                    .tracking(Typography.tightTracking)
                    .foregroundStyle(.white)
                    .transition(.opacity.combined(with: .offset(y: 10)))
                Text("Your adventure starts today.")
                    .font(Typography.title3.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.95))
                    .opacity(showSecond ? 1 : 0)
            } else if let line {
                TypewriterText(line, reduceMotion: reduceMotion)
                    .font(Typography.title3)
                    .lineSpacing(3)
                    .foregroundStyle(.white)
                    .id(line)
                    // The old card leaves completely before the next one arrives: never two at once.
                    .transition(.asymmetric(
                        insertion: .opacity.animation(.easeIn(duration: 0.8).delay(0.55)),
                        removal: .opacity.animation(.easeOut(duration: 0.5))
                    ))
            }
        }
        .multilineTextAlignment(.center)
        // A tight shadow: a wide blur has to be redone every time a letter is typed.
        .shadow(color: .black.opacity(0.5), radius: 2, y: 1)
        .padding(.horizontal, Spacing.lg)
        .animation(reduceMotion ? nil : .easeInOut(duration: 1.0), value: line)
        .animation(reduceMotion ? nil : .easeOut(duration: 1.0), value: showFirst)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.9), value: showSecond)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("onboarding.ending.message")
    }

    /// The day, big: a small "DAY" over a large number that rolls up steadily through the year.
    private func dayCounter(age: Double, milestone: Int) -> some View {
        let day = Int(TimelapseTimeline.day(atAge: age).rounded())
        let season = TimelapseTimeline.season(atAge: age)
        return VStack(spacing: -4) {
            // The season, changing with the light. A label, not Milo speaking, so the system face.
            Text(season)
                .font(Typography.title3.weight(.semibold))
                .foregroundStyle(.white.opacity(0.92))
                .id(season)
                .transition(.opacity)
                .padding(.bottom, 8)
                .accessibilityIdentifier("onboarding.ending.season")
            Text("DAY")
                .font(.system(size: 14, weight: .bold, design: .rounded))
                .tracking(5)
                .foregroundStyle(.white.opacity(0.8))
            Text("\(day)")
                .font(.system(size: 78, weight: .heavy, design: .rounded))
                .monospacedDigit()
                .contentTransition(.numericText(value: Double(day)))
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
        }
        // A tight shadow: a wide blur would be redone every time the number rolls.
        .shadow(color: .black.opacity(0.45), radius: 2.5, y: 1.5)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.8), value: season)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(season). \(TimelapseTimeline.milestones[milestone].spoken)")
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

/// The light of the finale, one continuous progression: it begins in the dark, cozy garden of the
/// rest of onboarding, soft morning light comes up as growth begins, and it warms to golden hour.
/// Two multiplied washes over the scene (cheap, composited on the GPU): a deep green-blue night that
/// fades out over the first stages, and an amber glow that comes in from Day 66.
struct FinaleLight: View {
    let age: Double

    var body: some View {
        // The sky, ground and foliage carry the whole year's light themselves (`YearLook`); all that is
        // added here is a few soft rays of low sun at the very end. Their shape never changes, so they
        // are rasterised once and only their opacity moves.
        FinaleRays()
            .drawingGroup()
            .opacity(0.3 * TimelapseTimeline.smooth((age - 4.9) / 1.1))
            .blendMode(.plusLighter)
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// The look of a film: a soft vignette and a gentle scrim behind the words. Nothing black: the
/// garden flows straight into the year. Plain gradients, composited on the GPU.
struct CinematicFrame: View {
    let cover: Double

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                // The vignette and the title scrim never change, so they are drawn once.
                ZStack {
                    RadialGradient(
                        colors: [.clear, .black.opacity(0.28)],
                        center: .center,
                        startRadius: proxy.size.width * 0.45,
                        endRadius: proxy.size.height * 0.75
                    )
                    LinearGradient(colors: [.black.opacity(0.32), .clear], startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.3))
                }
                .drawingGroup()
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct FinaleRays: View {
    var body: some View {
        GeometryReader { proxy in
            ForEach(0 ..< 3, id: \.self) { i in
                LinearGradient(colors: [Color(red: 1, green: 0.88, blue: 0.55).opacity(0.5), .clear], startPoint: .top, endPoint: .bottom)
                    .frame(width: proxy.size.width * (0.16 + 0.05 * Double(i)), height: proxy.size.height * 0.9)
                    .rotationEffect(.degrees(-24 - Double(i) * 9), anchor: .top)
                    .position(x: proxy.size.width * (0.72 + 0.1 * Double(i)), y: proxy.size.height * 0.42)
                    .blur(radius: 14)
            }
        }
    }
}

/// A line that types itself out, letter by letter, with a soft cursor, then stays. Under Reduce
/// Motion it simply appears. Only this small view runs on its own clock, and only while typing.
struct TypewriterText: View {
    let text: String
    let reduceMotion: Bool
    @State private var start = Date()

    init(_ text: String, reduceMotion: Bool) {
        self.text = text
        self.reduceMotion = reduceMotion
    }

    private static let lettersPerSecond = 38.0

    var body: some View {
        let duration = Double(text.count) / Self.lettersPerSecond
        TimelineView(.animation(minimumInterval: nil, paused: reduceMotion)) { context in
            // A frame's timestamp can be a moment before `start` was set: never count fewer than none.
            let elapsed = max(0, context.date.timeIntervalSince(start))
            let shown = reduceMotion ? text.count : min(text.count, Int(elapsed * Self.lettersPerSecond))
            let typing = !reduceMotion && elapsed < duration + 0.6
            // The full line is laid out invisibly underneath, so the block never jumps as it types.
            ZStack(alignment: .center) {
                Text(text).hidden()
                Text(String(text.prefix(shown))) + Text(typing ? "|" : " ").foregroundColor(.white.opacity(0.6))
            }
        }
        .accessibilityLabel(text)
        .onAppear { start = Date() }
    }
}
