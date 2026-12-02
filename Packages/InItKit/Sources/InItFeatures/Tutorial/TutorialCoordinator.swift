import Foundation
import InItCore
import Observation

/// One stop on the tour.
struct TutorialStep: Identifiable, Equatable {
    enum Presentation: Equatable {
        /// Over the app's own screen.
        case app
        /// The real goal editor, shown for a moment and never saved.
        case goalEditor
        /// The real friends screen.
        case friends
    }

    let id: String
    let tab: AppTab
    let target: TutorialTarget
    /// A tab to point at (the tab bar's icon for it), instead of a control inside the screen.
    let spotlightsTab: AppTab?
    let line: String
    let seconds: Double
    var presentation: Presentation = .app
    /// When, within the step, the goal editor opens (for the step that demonstrates it).
    var opensEditorAt: Double?
}

/// Runs the walkthrough: which step, for how long, where the spotlight points, and when it ends.
///
/// Time only counts while the app is in the foreground and the tour is not paused, so leaving the
/// app never skips it and a pause really pauses. Everything is the app's real navigation: it only
/// selects tabs and presents real screens that cannot save anything.
@MainActor
@Observable
final class TutorialCoordinator {
    enum State: Equatable { case idle, running, paused, finished }

    /// The default tour: seven stops, 26 seconds.
    static let script: [TutorialStep] = [
        TutorialStep(
            id: "today", tab: .today, target: .todayCommitments, spotlightsTab: nil,
            line: "This is where we show up every day.", seconds: 4
        ),
        TutorialStep(
            id: "goal", tab: .today, target: .newGoal, spotlightsTab: nil,
            line: "Want to grow something new? Let's plant another goal!", seconds: 4, opensEditorAt: 2
        ),
        TutorialStep(
            id: "explore", tab: .explore, target: .tabBar, spotlightsTab: .explore,
            line: "Find inspiration and see what others are growing!", seconds: 4
        ),
        TutorialStep(
            id: "circles", tab: .circles, target: .circleActions, spotlightsTab: nil,
            line: "Growing is better together!", seconds: 4
        ),
        TutorialStep(
            id: "friends", tab: .circles, target: .friendSearch, spotlightsTab: nil,
            line: "Find your friends and keep each other going!", seconds: 3, presentation: .friends
        ),
        TutorialStep(
            id: "profile", tab: .profile, target: .editProfile, spotlightsTab: nil,
            line: "Make this space yours! Add a picture and tell us about yourself.", seconds: 3
        ),
        TutorialStep(
            id: "milo", tab: .milo, target: .tabBar, spotlightsTab: .milo,
            line: "And I'm Milo! Every time you grow, I grow with you.", seconds: 4
        ),
    ]

    static var totalSeconds: Double {
        script.reduce(0) { $0 + $1.seconds }
    }

    let steps: [TutorialStep]
    private(set) var state: State = .idle
    private(set) var index = 0
    /// Seconds spent on the current step.
    private(set) var stepElapsed: Double = 0
    /// The goal editor is open for the demonstration.
    private(set) var showsGoalEditor = false

    private let userID: UserID
    private let store: TutorialProgressStore
    private let tick: Double
    private let sleep: @Sendable (Double) async -> Void
    private var loop: Task<Void, Never>?
    /// Paused by the person (not by the app leaving the foreground).
    private var pausedByPerson = false
    private var inBackground = false
    /// Called once when the tour ends, finished or skipped.
    var onFinish: (() -> Void)?

    init(
        userID: UserID,
        store: TutorialProgressStore = TutorialProgressStore(),
        steps: [TutorialStep] = TutorialCoordinator.script,
        tick: Double = 0.1,
        sleep: @escaping @Sendable (Double) async -> Void = { try? await Task.sleep(for: .seconds($0)) }
    ) {
        self.userID = userID
        self.store = store
        self.steps = steps
        self.tick = tick
        self.sleep = sleep
    }

    var currentStep: TutorialStep? {
        state == .finished || state == .idle ? nil : steps[min(index, steps.count - 1)]
    }

    /// Whether the tour is on screen (running or paused).
    var isActive: Bool {
        state == .running || state == .paused
    }

    /// 0...1 through the whole tour.
    var progress: Double {
        guard !steps.isEmpty else { return 1 }
        let done = steps.prefix(index).reduce(0) { $0 + $1.seconds } + (isActive ? stepElapsed : 0)
        return min(1, done / steps.reduce(0) { $0 + $1.seconds })
    }

    var isDue: Bool {
        store.load(for: userID)?.isDue ?? false
    }

    // MARK: Control

    /// Starts the tour, picking up at the step an interrupted one stopped on.
    func start(resuming: Bool = true) {
        guard state != .running else { return }
        let saved = resuming ? store.load(for: userID) : nil
        index = saved?.status == .running ? min(saved?.step ?? 0, steps.count - 1) : 0
        stepElapsed = 0
        showsGoalEditor = false
        state = .running
        save(.running)
        run()
    }

    func pause() {
        guard state == .running else { return }
        pausedByPerson = true
        state = .paused
    }

    func resume() {
        guard state == .paused else { return }
        pausedByPerson = false
        if !inBackground {
            state = .running
        }
    }

    /// Tap: on to the next step now.
    func advance() {
        guard isActive else { return }
        goToNext()
    }

    func skip() {
        guard isActive else { return }
        finish(.skipped)
    }

    private func goToNext() {
        showsGoalEditor = false
        if index + 1 >= steps.count {
            finish(.completed)
        } else {
            index += 1
            stepElapsed = 0
            save(.running)
        }
    }

    private func finish(_ status: TutorialProgress.Status) {
        loop?.cancel()
        showsGoalEditor = false
        state = .finished
        save(status)
        onFinish?()
    }

    private func save(_ status: TutorialProgress.Status) {
        store.save(TutorialProgress(status: status, step: index), for: userID)
    }

    // MARK: Time

    private func run() {
        loop?.cancel()
        let tick = tick
        let sleep = sleep
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await sleep(tick)
                guard !Task.isCancelled, let self else { return }
                elapse(tick)
                if state == .finished {
                    return
                }
            }
        }
    }

    /// Advances the clock by `seconds`, only while running. A long span carries across stops.
    func elapse(_ seconds: Double) {
        var remaining = seconds
        while remaining > 0, state == .running, let step = currentStep {
            let used = min(remaining, step.seconds - stepElapsed)
            stepElapsed += used
            remaining -= used
            if let opens = step.opensEditorAt, stepElapsed >= opens, stepElapsed < step.seconds - 0.000_001 {
                showsGoalEditor = true
            }
            if stepElapsed >= step.seconds - 0.000_001 {
                goToNext()
            }
        }
    }

    /// The app left the foreground (or came back): time stops while it is away.
    func setForeground(_ isForeground: Bool) {
        inBackground = !isForeground
        if !isForeground, state == .running {
            state = .paused
        } else if isForeground, state == .paused, !pausedByPerson {
            state = .running
        }
    }
}
