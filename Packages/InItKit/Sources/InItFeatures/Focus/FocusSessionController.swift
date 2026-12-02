import Foundation
import InItCore
import Observation

/// Focus Mode 2.0: starts, runs, restores and finishes a person's focus session.
///
/// The timer is `FocusClock`, built on timestamps, so nothing depends on a countdown that keeps firing: the screen only
/// reads it. A session is saved on every change and read back on launch. When a session also lives in a shared room, the
/// room records the pauses and the leave with the server's own clock, and this controller keeps working if the room can't be
/// reached. Progress is written once per session (the entry id comes from the session), so finishing twice, or after a retry,
/// counts once, and a collective goal reads that same entry rather than counting the minutes again.
@MainActor
@Observable
public final class FocusSessionController {
    public struct Completion: Sendable, Hashable {
        public let record: FocusSessionRecord
        public let goal: Goal?
        public let goalStatus: CommitmentStatus?
        /// Combined focus time across everyone in the room, when there was one.
        public let roomSeconds: TimeInterval?
        public let participantCount: Int
        public let endedEarly: Bool
        /// Achievements this session unlocked, if any.
        public let unlocked: [AchievementUnlock]
        /// Too short to keep (under a minute).
        public let wasTooShort: Bool
    }

    public private(set) var active: ActiveFocusSession?
    public private(set) var snapshot: FocusClockSnapshot?
    public private(set) var completion: Completion?
    public private(set) var stats: FocusStats?
    public private(set) var goals: [Goal] = []
    public private(set) var joinable: [FocusRoomSummary] = []
    public private(set) var room: FocusRoomSummary?
    public private(set) var roomPeople: [RoomPerson] = []
    /// Who is drawn in the shared room: real participants only, minus anyone blocked or who hides their Milo.
    public private(set) var roomRoster: PodRoster?
    public private(set) var errorMessage: String?
    public private(set) var clockWasAdjusted = false
    /// The environments this person has earned or started with.
    public private(set) var unlockedEnvironments: Set<FocusEnvironment> = Set(FocusEnvironment.allCases.filter(\.isUnlockedByDefault))
    public var environment: FocusEnvironment = .cozyStudy
    public var selectedGoalID: GoalID?
    public var audience: FocusAudience = .solo
    public var plan: FocusPlan = .quick(minutes: 25)
    /// What the person is working on, shown to the room. Empty uses the commitment's name.
    public var note = ""

    public struct RoomPerson: Identifiable, Sendable, Hashable {
        public let userID: UserID
        public let name: String
        public let state: FocusParticipation.State
        public let focusedSeconds: TimeInterval
        public let isViewer: Bool
        public var id: UserID {
            userID
        }
    }

    private let dependencies: AppDependencies
    private var finishing = false

    public init(dependencies: AppDependencies) {
        self.dependencies = dependencies
    }

    private var me: UserID {
        dependencies.currentUserID
    }

    private var sample: ClockAnchor {
        dependencies.focusTime.sample()
    }

    public var isRunning: Bool {
        active?.clock.isRunning ?? false
    }

    public var canShare: Bool {
        dependencies.friends != nil
    }

    // MARK: Loading

    /// Reads what the home screen shows, and resumes a session that was running when the app closed.
    public func load() async {
        goals = await ((try? dependencies.goals.goals(ownedBy: me)) ?? []).filter { !$0.isArchived && $0.target.metric == .duration }
        if selectedGoalID == nil {
            selectedGoalID = goals.first?.id
        }
        let records = await dependencies.focusHistory.records(for: me)
        stats = FocusStatsBuilder.stats(from: records, now: dependencies.dateProvider.now())
        let earned = await dependencies.achievements.earned(for: me)
        unlockedEnvironments = FocusRewards.unlocked(by: Set(earned.map(\.id)))
        if active == nil, let saved = dependencies.focusSessionStore.load(for: me) {
            active = saved
            environment = saved.environment
        }
        await refresh()
        await loadRooms()
    }

    private func loadRooms() async {
        guard let rooms = try? await dependencies.focusRooms.rooms(visibleTo: me, now: dependencies.dateProvider.now()) else { return }
        joinable = rooms.filter { $0.isOpen && $0.participation(of: me) == nil && $0.room.hostID != me }
        if let id = active?.roomID, let mine = rooms.first(where: { $0.room.id == id }) {
            room = mine
            await loadPeople(for: mine)
        }
    }

    private func loadPeople(for summary: FocusRoomSummary) async {
        let ids = summary.participants.map(\.userID)
        let profiles = await (try? dependencies.profiles.profiles(for: ids)) ?? []
        let names = Dictionary(profiles.map { ($0.id, $0.displayName) }, uniquingKeysWith: { a, _ in a })
        let hidden = await dependencies.blocks.hidden(from: me)
        let present = summary.participants.filter { !hidden.contains($0.userID) && $0.state != .left }
        roomPeople = present.map {
            RoomPerson(
                userID: $0.userID, name: $0.userID == me ? "You" : (names[$0.userID] ?? "Someone"),
                state: $0.state, focusedSeconds: $0.focusedSeconds, isViewer: $0.userID == me
            )
        }
        // The same privacy rules as a circle's pod: blocked people and people who hide their Milo are not drawn.
        let byID = Dictionary(profiles.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let candidates = present.map { part -> PodCandidate in
            let profile = byID[part.userID]
            return PodCandidate(
                userID: part.userID, displayName: part.userID == me ? "You" : (names[part.userID] ?? "Someone"),
                appearance: profile?.miloAppearance, hidesMilo: !(profile?.sharesMilo ?? true)
            )
        }
        roomRoster = PodRoster.make(
            candidates: candidates, viewer: me, blocked: hidden, memberCount: present.count, limit: Self.roomSeatLimit,
            catalog: dependencies.cosmetics
        )
    }

    /// The most Milos drawn in one room. Larger rooms show a count, so the scene stays calm and cheap to draw.
    public static let roomSeatLimit = 6

    // MARK: Ticking

    /// Called every second by the screen (and once on appearing). Finishes the session when its plan has run out.
    public func refresh() async {
        guard let active else {
            snapshot = nil
            return
        }
        let now = sample
        snapshot = active.clock.snapshot(at: now)
        clockWasAdjusted = active.clock.clockWasAdjusted(now: now)
        if snapshot?.isFinished == true {
            await complete(early: false)
        }
    }

    // MARK: Starting

    public func start() async {
        guard active == nil, completion == nil else { return }
        let now = sample
        let clock = FocusClock(plan: plan, startedAt: now)
        let typed = note.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = typed
            .isEmpty ? (goals.first { $0.id == selectedGoalID }?.title ?? "") : String(typed.prefix(FocusRoomRules.maximumNoteLength))
        var session = ActiveFocusSession(
            ownerID: me, clock: clock, goalID: selectedGoalID, environment: environment,
            audience: canShare ? audience : .solo, title: title
        )
        active = session
        persist()
        snapshot = clock.snapshot(at: now)
        errorMessage = nil
        if session.audience != .solo {
            session = await openRoom(for: session, at: now)
            active = session
            persist()
        }
        await scheduleNotifications()
    }

    private func openRoom(for session: ActiveFocusSession, at now: ClockAnchor) async -> ActiveFocusSession {
        var session = session
        let wall = now.wall
        let access: FocusRoomAccess = session.audience == .circle ? (session.circleID.map { .circle($0) } ?? .friends) : .friends
        let roomTitle = session.title.isEmpty ? "Lock in" : String(session.title.prefix(60))
        let focusRoom = FocusRoom(
            hostID: me, title: roomTitle, access: access, startsAt: wall,
            plannedSeconds: session.clock.plan.plannedFocusSeconds ?? session.clock.plan.totalSeconds,
            pomodoro: session.clock.plan.roomRhythm, createdAt: wall
        )
        do {
            let summary = try await dependencies.focusRooms.open(
                focusRoom, intent: FocusIntent(sharedNote: nil, goalID: session.goalID), viewer: me, now: wall
            )
            session.roomID = summary.room.id
            session.needsRoom = false
            room = summary
            await loadPeople(for: summary)
        } catch {
            // Offline or refused: the session carries on alone and tries again later.
            session.needsRoom = true
        }
        return session
    }

    /// Joins a room that is already running and follows its phases from where it has got to.
    public func join(_ summary: FocusRoomSummary) async {
        guard active == nil else { return }
        let now = sample
        do {
            let joined = try await dependencies.focusRooms.join(
                summary.room.id, intent: FocusIntent(sharedNote: nil, goalID: selectedGoalID), viewer: me,
                eventID: StableID.uuid("focus-join|\(summary.room.id.rawValue.uuidString)|\(me.rawValue.uuidString)"), now: now.wall
            )
            let plan: FocusPlan = if let rhythm = joined.room.pomodoro {
                .pomodoro(focusMinutes: rhythm.focusMinutes, breakMinutes: rhythm.breakMinutes, cycles: nil)
            } else if let seconds = joined.room.plannedSeconds {
                FocusPlan(kind: .shared, focusSeconds: seconds)
            } else {
                .stopwatch
            }
            let offset = max(0, now.wall.timeIntervalSince(joined.room.startsAt))
            let clock = FocusClock(plan: plan, startedAt: now, joinOffset: offset)
            active = ActiveFocusSession(
                ownerID: me, clock: clock, goalID: selectedGoalID, environment: environment,
                roomID: joined.room.id, audience: .friends, title: joined.room.title
            )
            persist()
            room = joined
            await loadPeople(for: joined)
            snapshot = clock.snapshot(at: now)
            await scheduleNotifications()
        } catch let error as FocusRoomError {
            errorMessage = error.errorDescription
        } catch {
            errorMessage = "Couldn't join that room. Check your connection and try again."
        }
    }

    // MARK: Controls

    public func pause() async {
        guard var session = active, session.clock.isRunning else { return }
        let now = sample
        session.clock = session.clock.pausing(at: now)
        active = session
        persist()
        snapshot = session.clock.snapshot(at: now)
        await dependencies.focusNotifier?.cancelAll()
        await mirror(.pause, at: now)
    }

    public func resume() async {
        guard var session = active, !session.clock.isRunning else { return }
        let now = sample
        session.clock = session.clock.resuming(at: now)
        active = session
        persist()
        snapshot = session.clock.snapshot(at: now)
        await scheduleNotifications()
        await mirror(.resume, at: now)
    }

    public func skipBreak() async {
        guard var session = active else { return }
        let now = sample
        session.clock = session.clock.skippingBreak(at: now)
        active = session
        persist()
        snapshot = session.clock.snapshot(at: now)
        await scheduleNotifications()
    }

    /// Ends the session where it stands.
    public func end() async {
        await complete(early: true)
    }

    private func mirror(_ kind: FocusRoomEvent.Kind, at now: ClockAnchor) async {
        guard let id = active?.roomID else { return }
        let event = StableID
            .uuid("focus-event|\(id.rawValue.uuidString)|\(me.rawValue.uuidString)|\(kind.rawValue)|\(Int(now.wall.timeIntervalSince1970))")
        if let summary = try? await dependencies.focusRooms.record(kind, in: id, viewer: me, eventID: event, now: now.wall) {
            room = summary
            await loadPeople(for: summary)
        }
    }

    /// Called every few seconds while a room is open (and on a realtime update): who is here and what they are doing.
    /// Also retries a room that couldn't be opened, and reconnects after a dropped connection.
    public func refreshRoom() async {
        guard let session = active else { return }
        if session.needsRoom {
            await reconnectRoom()
        }
        guard let id = active?.roomID else { return }
        if let summary = try? await dependencies.focusRooms.room(id, viewer: me, now: dependencies.dateProvider.now()) {
            room = summary
            await loadPeople(for: summary)
        }
    }

    /// Opens the room the session was meant to have, once there is a connection.
    public func reconnectRoom() async {
        guard var session = active, session.needsRoom else { return }
        session = await openRoom(for: session, at: sample)
        active = session
        persist()
    }

    // MARK: Finishing

    private func complete(early: Bool) async {
        guard let session = active, !finishing else { return }
        finishing = true
        defer { finishing = false }
        let now = sample
        let ended = session.clock.finishing(at: now)
        let snap = ended.snapshot(at: now)
        var summary: FocusRoomSummary?
        if let id = session.roomID {
            let event = StableID.uuid("focus-event|\(id.rawValue.uuidString)|\(me.rawValue.uuidString)|leave")
            summary = try? await dependencies.focusRooms.record(.leave, in: id, viewer: me, eventID: event, now: now.wall)
            if summary == nil {
                summary = try? await dependencies.focusRooms.room(id, viewer: me, now: now.wall)
            }
        }
        let others = (summary?.participants ?? []).filter { $0.userID != me }
        let hidden = await dependencies.blocks.hidden(from: me)
        let companions = others.map(\.userID).filter { !hidden.contains($0) }
        let together = min(snap.focusedSeconds, others.filter { !hidden.contains($0.userID) }.map(\.focusedSeconds).max() ?? 0)
        let record = FocusSessionRecord(
            ownerID: me, kind: session.clock.plan.kind, startedAt: session.clock.startedAt, endedAt: now.wall,
            focusedSeconds: snap.focusedSeconds.rounded(), breakSeconds: snap.breakSeconds.rounded(), goalID: session.goalID,
            environment: session.environment, roomID: session.roomID, companions: companions, togetherSeconds: together.rounded(),
            completedPlan: snap.isFinished && !early
        )
        var goal: Goal?
        var status: CommitmentStatus?
        // The id the achievement engine knows this session by: the progress entry's, when there is one (recording an entry already
        // tells the engine about a timer session), so the same minutes are never counted twice.
        var eventSessionID = record.id.uuidString
        if record.counts {
            await dependencies.focusHistory.save(record)
            if let goalID = session.goalID, let found = try? await dependencies.goals.goal(id: goalID), found.ownerID == me {
                let entry = ProgressEntry(
                    id: ProgressEntryID(StableID
                        .uuid("focus|\(goalID.rawValue.uuidString)|\(Int(session.clock.startedAt.timeIntervalSince1970))")),
                    goalID: goalID, value: record.focusedSeconds, recordedAt: now.wall, source: .timer, note: "Focus session"
                )
                let service = CommitmentService(dependencies: dependencies)
                // One entry per session: recording it again replaces it. A collective goal reads this same entry.
                if await (try? service.record(entry, for: found)) != nil {
                    eventSessionID = entry.id.description
                    goal = found
                    status = await service.status(for: found)
                    await dependencies.tracking.store.append(FocusSession(
                        id: record.id, goalID: goalID, mode: .stopwatch, startedAt: session.clock.startedAt, endedAt: now.wall,
                        seconds: record.focusedSeconds, outcome: .logged, entryID: entry.id
                    ))
                }
            }
        }
        var unlocked: [AchievementUnlock] = []
        if record.counts {
            unlocked = await publishAchievements(
                record: record,
                sessionID: eventSessionID,
                goal: goal,
                summary: summary,
                companions: companions
            )
        }
        completion = Completion(
            record: record, goal: goal, goalStatus: status, roomSeconds: summary?.combinedSeconds,
            participantCount: (summary?.participants.filter { !hidden.contains($0.userID) }.count) ?? 1,
            endedEarly: early && !snap.isFinished && !session.clock.plan.isOpenEnded, unlocked: unlocked, wasTooShort: !record.counts
        )
        active = nil
        snapshot = nil
        room = nil
        roomPeople = []
        roomRoster = nil
        persist()
        await dependencies.focusNotifier?.cancelAll()
        let records = await dependencies.focusHistory.records(for: me)
        stats = FocusStatsBuilder.stats(from: records, now: dependencies.dateProvider.now())
    }

    /// Tells the achievement engine what the session was. Events carry minutes, an area and who was there, and stay on the
    /// device; only unlocks are synced. Each event has a key from the session, so sending twice counts once.
    private func publishAchievements(
        record: FocusSessionRecord, sessionID: String, goal: Goal?, summary: FocusRoomSummary?, companions: [UserID]
    ) async -> [AchievementUnlock] {
        let day = DayKey(record.endedAt, calendar: .current)
        let minutes = Int(record.focusedSeconds / 60)
        let domain = goal.map { GoalFeatureExtractor.features(for: $0).domain } ?? .general
        var wholeCircle = false
        if case let .circle(circleID) = summary?.room.access, let manager = dependencies.circleManager, !companions.isEmpty {
            let members = await Set(manager.members(of: circleID))
            let present = Set(companions + [me])
            wholeCircle = !members.isEmpty && members.isSubset(of: present)
        }
        let events: [AchievementEvent] = [
            .focusSessionCompleted(sessionID: sessionID, minutes: minutes, at: record.endedAt, dayKey: day),
            .focusSessionDetail(
                sessionID: sessionID, minutes: minutes, at: record.endedAt, dayKey: day, domain: domain,
                partners: companions, wholeCircle: wholeCircle
            ),
        ]
        return await AchievementEventPublisher(dependencies: dependencies).publish(events)
    }

    public func dismissCompletion() {
        completion = nil
    }

    // MARK: Support

    private func persist() {
        dependencies.focusSessionStore.save(active, for: me)
    }

    private func scheduleNotifications() async {
        guard let notifier = dependencies.focusNotifier, let session = active, session.clock.isRunning else { return }
        let now = sample
        var items: [FocusNotification] = []
        if let change = session.clock.nextPhaseChange(at: now), let snap = snapshot, !(snap.phaseRemaining == nil) {
            let breakNext = snap.phase == .focus
            if let end = session.clock.plannedEnd(at: now), end <= change.addingTimeInterval(1) {
                items.append(FocusNotification(
                    id: "end",
                    kind: .sessionEnds,
                    at: end,
                    title: "Session complete",
                    body: "Nice work. Open InIt to see how it went."
                ))
            } else {
                items.append(FocusNotification(
                    id: "phase", kind: breakNext ? .breakStarts : .focusResumes, at: change,
                    title: breakNext ? "Time for a break" : "Break's over",
                    body: breakNext ? "Stretch, sip some water." : "Ready to lock back in?"
                ))
            }
        }
        await notifier.cancelAll()
        await notifier.schedule(items)
    }
}
