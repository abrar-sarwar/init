import Foundation
import InItCore
import Observation

/// Shared focus ("Lock In") for the signed-in person: rooms they can join, the room they're in,
/// and what a finished session logged.
///
/// Times shown are worked out from the room's server-stamped events (`FocusRoomRules`); the
/// countdown on screen is only a display of the room's planned end. Logging a finished session to
/// a goal writes one entry per room and person, so seeing the summary twice logs nothing extra.
@MainActor
@Observable
public final class LockInViewModel {
    public struct Person: Identifiable, Sendable, Hashable {
        public let participation: FocusParticipation
        public let name: String
        public let note: String?
        public let isViewer: Bool
        public var id: UserID {
            participation.userID
        }
    }

    /// What a session added up to, once the viewer has left it or it has ended.
    public struct Finished: Sendable, Hashable {
        public let room: FocusRoom
        public let ownSeconds: TimeInterval
        public let combinedSeconds: TimeInterval
        public let participantCount: Int
        /// The goal the session counted toward, and where that goal now stands.
        public let goal: Goal?
        public let goalStatus: CommitmentStatus?
        /// True when the session was too short to log (under a minute).
        public let tooShortToLog: Bool
    }

    public enum Length: Int, CaseIterable, Identifiable, Sendable {
        case twentyFive = 25
        case fortyFive = 45
        case sixty = 60
        case ninety = 90
        public var id: Int {
            rawValue
        }
    }

    public enum Audience: String, CaseIterable, Identifiable, Sendable {
        case solo
        case friends
        public var id: String {
            rawValue
        }

        public var title: String {
            switch self {
            case .solo: "Just me"
            case .friends: "Friends can join"
            }
        }
    }

    public private(set) var joinable: [FocusRoomSummary] = []
    public private(set) var current: FocusRoomSummary?
    public private(set) var people: [Person] = []
    public private(set) var finished: Finished?
    public private(set) var errorMessage: String?
    public private(set) var isWorking = false
    /// Goals a session can count toward: the viewer's own goals measured in time.
    public private(set) var goals: [Goal] = []

    // Start form
    public var note = ""
    public var length: Length = .twentyFive
    public var audience: Audience = .friends
    public var goalID: GoalID?

    private let dependencies: AppDependencies

    public init(dependencies: AppDependencies) {
        self.dependencies = dependencies
    }

    private var me: UserID {
        dependencies.currentUserID
    }

    private var now: Date {
        dependencies.dateProvider.now()
    }

    /// Whether friends exist here at all: without the backend, sessions are solo.
    public var canShare: Bool {
        dependencies.friends != nil
    }

    public var isPaused: Bool {
        current?.participation(of: me)?.state == .paused
    }

    /// Seconds left by the room's plan, for the countdown. `nil` for an open-ended room.
    public func remaining(at date: Date) -> TimeInterval? {
        current?.remainingSeconds(now: date)
    }

    public func load() async {
        goals = await ((try? dependencies.goals.goals(ownedBy: me)) ?? []).filter { $0.target.metric == .duration }
        if goalID == nil {
            goalID = goals.first?.id
        }
        do {
            let rooms = try await dependencies.focusRooms.rooms(visibleTo: me, now: now)
            current = rooms.first { $0.isOpen && $0.participation(of: me).map { $0.state != .left } == true }
            joinable = rooms.filter { $0.isOpen && $0.participation(of: me) == nil && $0.room.hostID != me }
            await loadPeople()
            errorMessage = nil
        } catch {
            errorMessage = "Couldn't load focus sessions. Pull to try again."
        }
    }

    private func loadPeople() async {
        guard let current else {
            people = []
            return
        }
        let ids = current.participants.map(\.userID)
        let profiles = await (try? dependencies.profiles.profiles(for: ids)) ?? []
        let names = Dictionary(profiles.map { ($0.id, $0.displayName) }, uniquingKeysWith: { first, _ in first })
        let notes = await (try? dependencies.focusRooms.intents(in: current.room.id, viewer: me)) ?? [:]
        let hidden = await dependencies.blocks.hidden(from: me)
        people = current.participants.filter { !hidden.contains($0.userID) }.map { part in
            Person(
                participation: part,
                name: part.userID == me ? "You" : (names[part.userID] ?? "Someone"),
                note: notes[part.userID]?.sharedNote,
                isViewer: part.userID == me
            )
        }
    }

    // MARK: Actions

    public func start() async {
        await perform {
            let title = self.note.trimmingCharacters(in: .whitespacesAndNewlines)
            let room = FocusRoom(
                hostID: self.me,
                title: title.isEmpty ? "Lock in" : String(title.prefix(60)),
                access: self.canShare && self.audience == .friends ? .friends : .solo,
                startsAt: self.now,
                plannedSeconds: TimeInterval(self.length.rawValue * 60),
                createdAt: self.now
            )
            self.current = try await self.dependencies.focusRooms.open(
                room, intent: FocusIntent(sharedNote: self.note, goalID: self.goalID), viewer: self.me, now: self.now
            )
        }
    }

    public func join(_ summary: FocusRoomSummary) async {
        await perform {
            self.current = try await self.dependencies.focusRooms.join(
                summary.room.id, intent: FocusIntent(sharedNote: self.note, goalID: self.goalID), viewer: self.me, eventID: UUID(),
                now: self.now
            )
        }
    }

    public func togglePause() async {
        guard let room = current?.room else { return }
        let kind: FocusRoomEvent.Kind = isPaused ? .resume : .pause
        await perform {
            self.current = try await self.dependencies.focusRooms.record(kind, in: room.id, viewer: self.me, eventID: UUID(), now: self.now)
        }
    }

    public func leave() async {
        guard let room = current?.room else { return }
        await perform {
            let summary = try await self.dependencies.focusRooms.record(
                .leave,
                in: room.id,
                viewer: self.me,
                eventID: UUID(),
                now: self.now
            )
            await self.finish(summary)
        }
    }

    /// Called as the countdown reaches zero, or when the screen opens on a room that has ended.
    public func refreshCurrent() async {
        guard let room = current?.room, let summary = try? await dependencies.focusRooms.room(room.id, viewer: me, now: now) else { return }
        if summary.isOpen, summary.participation(of: me)?.state != .left {
            current = summary
            await loadPeople()
        } else {
            await finish(summary)
        }
    }

    private func finish(_ summary: FocusRoomSummary) async {
        let own = summary.participation(of: me)
        let intents = await (try? dependencies.focusRooms.intents(in: summary.room.id, viewer: me)) ?? [:]
        let linked = intents[me]?.goalID ?? goalID
        var goal: Goal?
        var status: CommitmentStatus?
        var tooShort = true
        if let own, let linked, let found = try? await dependencies.goals.goal(id: linked), found.ownerID == me,
           let entry = FocusRoomRules.entry(for: own, in: summary.room, goal: linked, endedAt: summary.endedAt ?? now) {
            tooShort = false
            // One entry per room and person: recording it again replaces it.
            _ = try? await CommitmentService(dependencies: dependencies).record(entry, for: found)
            goal = found
            status = await CommitmentService(dependencies: dependencies).status(for: found)
        } else if let own {
            tooShort = own.focusedSeconds < FocusRoomRules.minimumLoggedSeconds
        }
        finished = Finished(
            room: summary.room,
            ownSeconds: own?.focusedSeconds ?? 0,
            combinedSeconds: summary.combinedSeconds,
            participantCount: summary.participants.count,
            goal: goal,
            goalStatus: status,
            tooShortToLog: tooShort
        )
        current = nil
        people = []
    }

    public func dismissFinished() {
        finished = nil
    }

    private func perform(_ action: @escaping @MainActor () async throws -> Void) async {
        guard !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            try await action()
            errorMessage = nil
            await loadPeople()
        } catch let error as FocusRoomError {
            errorMessage = error.errorDescription
        } catch {
            errorMessage = "That didn't go through. Check your connection and try again."
        }
    }
}
