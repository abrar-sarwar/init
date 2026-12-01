import Foundation
import InItFixtures
import Testing
@testable import InItCore

@Suite("Circle activity events")
struct CircleActivityEventTests {
    typealias K = CommitmentTestKit

    @Test("Events have no field that can carry a health value or any other number about a person")
    func noSensitiveFields() {
        let event = CircleActivityEvent.memberJoined(circleID: K.circleID, member: K.ana, at: K.now)
        let labels = Set(Mirror(reflecting: event).children.compactMap(\.label))
        #expect(labels == [
            "id", "circleID", "kind", "actorID", "idempotencyKey", "occurredAt", "commitmentID", "title", "milestonePercent",
            "achievementID",
        ])
        // The only numeric field is a milestone of the circle's own target, and it can only be 25/50/75/100.
        let odd = CircleActivityEvent(
            circleID: K.circleID,
            kind: .milestoneReached,
            actorID: nil,
            idempotencyKey: "k",
            occurredAt: K.now,
            milestonePercent: 37
        )
        #expect(odd.milestonePercent == nil)
        let encoded = String(data: (try? JSONEncoder().encode(event)) ?? Data(), encoding: .utf8) ?? ""
        for word in ["steps", "weight", "sleep", "calorie", "heart", "value", "amount", "kcal"] {
            #expect(!encoded.lowercased().contains(word), "\(word) must not appear in an event")
        }
    }

    @Test("A personal-only commitment is announced without its name")
    func personalNamesStayPrivate() throws {
        let sleep = try K.commitment(
            mode: .together,
            metric: CommitmentMetric(source: .healthSleep, category: .sleep, tags: [.sleep]),
            target: 5
        )
        let event = CircleActivityEvent.memberCompleted(sleep, circleID: K.circleID, member: K.ana, day: K.today, at: K.now)
        #expect(event.title == nil)
        let steps = try K.commitment(mode: .together, target: 5)
        #expect(CircleActivityEvent.memberCompleted(steps, circleID: K.circleID, member: K.ana, day: K.today, at: K.now)
            .title == "Test commitment")
    }

    @Test("Titles are trimmed and capped; achievements carry an id and a title only")
    func titles() {
        let long = String(repeating: "x", count: 300)
        let event = CircleActivityEvent.achievementUnlocked(
            circleID: K.circleID,
            member: K.ana,
            achievementID: "week-one",
            title: "  \(long)  ",
            at: K.now
        )
        #expect(event.title?.count == CircleActivityEvent.maxTitleLength)
        #expect(event.achievementID == "week-one" && event.kind == .achievementUnlocked)
    }

    @Test("The same facts always give the same event, so republishing can't duplicate")
    func deterministic() throws {
        let c = try K.commitment(mode: .together, target: 5)
        let a = CircleActivityEvent.milestone(c, circleID: K.circleID, percent: 50, periodStart: K.monday, at: K.now)
        let b = CircleActivityEvent.milestone(
            c,
            circleID: K.circleID,
            percent: 50,
            periodStart: K.monday,
            at: K.now.addingTimeInterval(500)
        )
        let nextWeek = CircleActivityEvent.milestone(c, circleID: K.circleID, percent: 50, periodStart: K.monday.adding(days: 7), at: K.now)
        #expect(a.id == b.id && a.idempotencyKey == b.idempotencyKey)
        #expect(a.id != nextWeek.id)
    }

    @Test("Deriving events from a contribution: completion, 50/75 milestones and the finish, once each")
    func deriving() throws {
        let c = try K.commitment(mode: .together, target: 100)
        let people = [K.person(K.owner, in: c), K.person(K.ana, in: c)]
        let first = [K.contribution(c, K.owner, K.monday, 40)]
        let second = first + [K.contribution(c, K.ana, K.monday, 40, done: true)]
        let third = second + [K.contribution(c, K.owner, K.monday.adding(days: 1), 40)]
        let p0 = K.progress(c, people, [])
        let p1 = K.progress(c, people, first)
        let p2 = K.progress(c, people, second)
        let p3 = K.progress(c, people, third)
        #expect(CommitmentEventDeriver.events(
            for: first[0],
            by: people[0],
            commitment: c,
            circleID: K.circleID,
            before: p0,
            after: p1,
            now: K.now
        )
        .map(\.kind) == [.memberCompletedCommitment])
        let atEighty = CommitmentEventDeriver.events(
            for: second[1],
            by: people[1],
            commitment: c,
            circleID: K.circleID,
            before: p1,
            after: p2,
            now: K.now
        )
        #expect(Set(atEighty.map(\.kind)) == [.memberCompletedCommitment, .milestoneReached])
        #expect(atEighty.compactMap(\.milestonePercent).sorted() == [50, 75])
        let finish = CommitmentEventDeriver.events(
            for: third[2],
            by: people[0],
            commitment: c,
            circleID: K.circleID,
            before: p2,
            after: p3,
            now: K.now
        )
        #expect(finish.contains { $0.kind == .challengeCompleted })
        #expect(!finish.contains { $0.kind == .milestoneReached }) // 100% is the completion, not a milestone
    }
}

@Suite("Reactions, encouragement, preferences and unread")
struct ActivityRulesTests {
    typealias K = CommitmentTestKit
    let event = CircleActivityEvent.memberJoined(circleID: K.circleID, member: K.ana, at: K.now)

    @Test("One reaction per person per event per kind; not on your own event; a daily ceiling")
    func reactionRules() {
        #expect(ActivityRules.reaction(.clap, by: K.ben, on: event, existing: [], now: K.now) == .allowed)
        #expect(ActivityRules.reaction(.clap, by: K.ana, on: event, existing: [], now: K.now) == .ownEvent)
        let given = [EventReaction(eventID: event.id, userID: K.ben, kind: .clap, createdAt: K.now)]
        #expect(ActivityRules.reaction(.clap, by: K.ben, on: event, existing: given, now: K.now) == .alreadyGiven)
        #expect(ActivityRules.reaction(.heart, by: K.ben, on: event, existing: given, now: K.now) == .allowed)
        let many = (0 ..< ActivityRules.reactionsPerDay).map {
            EventReaction(eventID: StableID.uuid("e\($0)"), userID: K.ben, kind: .cheer, createdAt: K.now)
        }
        #expect(ActivityRules.reaction(.fire, by: K.ben, on: event, existing: many, now: K.now) == .dailyLimit)
        // Yesterday's reactions don't count against today.
        #expect(ActivityRules.reaction(.fire, by: K.ben, on: event, existing: many, now: K.now.addingTimeInterval(86_400)) == .allowed)
        #expect(ReactionKind.allCases.count == 5)
    }

    @Test("Encouragement: not to yourself, one per person per day, a few per day in all")
    func encouragementRules() {
        #expect(ActivityRules.encouragement(from: K.ben, to: K.ben, existing: [], now: K.now) == .toSelf)
        func sent(_ to: UserID, at: Date = K.now) -> Encouragement {
            Encouragement(circleID: K.circleID, senderID: K.ben, recipientID: to, preset: .keepGoing, sentAt: at)
        }
        #expect(ActivityRules.encouragement(from: K.ben, to: K.ana, existing: [sent(K.ana)], now: K.now) == .alreadyEncouragedToday)
        #expect(ActivityRules
            .encouragement(from: K.ben, to: K.ana, existing: [sent(K.ana)], now: K.now.addingTimeInterval(86_400)) == .allowed)
        let five = (0 ..< ActivityRules.encouragementsPerDay).map { sent(UserID(StableID.uuid("u\($0)"))) }
        #expect(ActivityRules.encouragement(from: K.ben, to: K.ana, existing: five, now: K.now) == .dailyLimit)
        #expect(EncouragementPreset.allCases.allSatisfy { !$0.text.isEmpty && $0.text.count < 60 })
    }

    @Test("Notification preferences are quiet by default and respect hidden kinds")
    func preferences() {
        let quiet = CircleNotificationPreference(circleID: K.circleID)
        #expect(quiet.level == .mentionsAndMilestones)
        #expect(!quiet.notifies(.memberJoined, isMention: false))
        #expect(quiet.notifies(.memberJoined, isMention: true))
        #expect(quiet.notifies(.milestoneReached, isMention: false))
        let all = CircleNotificationPreference(circleID: K.circleID, level: .all, hiddenKinds: [.focusSessionCompleted])
        #expect(all.notifies(.memberJoined, isMention: false))
        #expect(!all.notifies(.focusSessionCompleted, isMention: true))
        #expect(!CircleNotificationPreference(circleID: K.circleID, level: .muted).notifies(.milestoneReached, isMention: true))
        #expect(!CircleNotificationPreference(circleID: K.circleID, unsharedKinds: [.achievementUnlocked]).shares(.achievementUnlocked))
    }

    @Test("Unread counts skip your own events, blocked people, hidden kinds and anything already read")
    func unread() {
        let mark = K.now
        func event(_ key: String, by actor: UserID?, kind: CircleActivityKind, after: TimeInterval) -> CircleActivityEvent {
            CircleActivityEvent(
                circleID: K.circleID,
                kind: kind,
                actorID: actor,
                idempotencyKey: key,
                occurredAt: mark.addingTimeInterval(after)
            )
        }
        let events = [
            event("a", by: K.ana, kind: .memberJoined, after: 60), event("b", by: K.ben, kind: .memberJoined, after: 70),
            event("c", by: K.owner, kind: .memberJoined, after: 80), event("d", by: nil, kind: .milestoneReached, after: 90),
            event("e", by: K.ana, kind: .focusSessionCompleted, after: 100), event("f", by: K.ana, kind: .memberJoined, after: -60),
        ]
        #expect(ActivityRules.unreadCount(events: events, readAt: mark, viewer: K.owner, hidden: [], hiddenKinds: []) == 4)
        #expect(ActivityRules.unreadCount(
            events: events,
            readAt: mark,
            viewer: K.owner,
            hidden: [K.ben],
            hiddenKinds: [.focusSessionCompleted]
        ) == 2)
        #expect(ActivityRules.unreadCount(events: events, readAt: nil, viewer: K.owner, hidden: [], hiddenKinds: []) == 5)
    }
}

@Suite("Circle activity store")
struct CircleActivityRepositoryTests {
    typealias K = CommitmentTestKit

    private static func repo(
        hidden: @escaping @Sendable (UserID) -> Set<UserID> = { _ in [] }, clock: @escaping @Sendable () -> Date = { K.now },
        seed: CircleActivityBook = CircleActivityBook(),
        load: @escaping @Sendable () async -> CircleActivityBook? = { nil },
        save: @escaping @Sendable (CircleActivityBook) async -> Void = { _ in }
    ) -> InMemoryCircleActivityRepository {
        InMemoryCircleActivityRepository(
            seed: seed,
            environment: ActivityEnvironment(
                isMember: { user, circle in circle == K.circleID && [K.owner, K.ana, K.ben].contains(user) },
                circles: { [K.owner, K.ana, K.ben].contains($0) ? [K.circleID] : [] },
                hidden: { hidden($0) },
                name: { ["Owen", "Ana", "Ben"][[K.owner, K.ana, K.ben].firstIndex(of: $0) ?? 0] },
                now: clock
            ),
            load: load, save: save
        )
    }

    @Test("Publishing is idempotent, members only, and about yourself only")
    func publishing() async throws {
        let repo = Self.repo()
        let joined = CircleActivityEvent.memberJoined(circleID: K.circleID, member: K.ana, at: K.now)
        #expect(try await repo.publish(joined, viewer: K.ana))
        #expect(try await repo.publish(joined, viewer: K.ana) == false)
        await #expect(throws: GroupCommitmentError.notAllowed) { _ = try await repo.publish(joined, viewer: K.ben) } // not about Ben
        await #expect(throws: GroupCommitmentError.notAllowed) { _ = try await repo.publish(joined, viewer: K.cy) } // not a member
        #expect(try await repo.feed(circleID: K.circleID, viewer: K.owner, limit: 10).count == 1)
        await #expect(throws: GroupCommitmentError.notAllowed) { _ = try await repo.feed(circleID: K.circleID, viewer: K.cy, limit: 10) }
    }

    @Test("A person's opt-out of sharing a kind means it is never published")
    func optOut() async throws {
        let repo = Self.repo()
        try await repo.setPreference(
            CircleNotificationPreference(circleID: K.circleID, unsharedKinds: [.achievementUnlocked]),
            viewer: K.ana
        )
        let unlocked = CircleActivityEvent.achievementUnlocked(
            circleID: K.circleID,
            member: K.ana,
            achievementID: "x",
            title: "X",
            at: K.now
        )
        #expect(try await repo.publish(unlocked, viewer: K.ana) == false)
        #expect(try await repo.feed(circleID: K.circleID, viewer: K.owner, limit: 10).isEmpty)
        // Circle-wide events have no person to opt out.
        let c = try K.commitment(mode: .together, target: 10)
        #expect(try await repo.publish(.challengeStarted(c, circleID: K.circleID, at: K.now), viewer: K.ana))
    }

    @Test("Feed: newest first, reactions counted, blocked people and hidden kinds left out, own events not reactable")
    func feed() async throws {
        let repo = Self.repo(hidden: { $0 == K.owner ? [K.ben] : [] })
        let a = CircleActivityEvent.memberJoined(circleID: K.circleID, member: K.ana, at: K.now.addingTimeInterval(-300))
        let b = CircleActivityEvent.focusSessionCompleted(
            circleID: K.circleID,
            member: K.ben,
            sessionID: UUID(),
            at: K.now.addingTimeInterval(-200)
        )
        let c = CircleActivityEvent.memberJoined(circleID: K.circleID, member: K.owner, at: K.now.addingTimeInterval(-100))
        for (event, who) in [(a, K.ana), (b, K.ben), (c, K.owner)] {
            _ = try await repo.publish(event, viewer: who)
        }
        let items = try await repo.feed(circleID: K.circleID, viewer: K.owner, limit: 10)
        #expect(items.map(\.event.id) == [c.id, a.id]) // Ben's is hidden from Owen
        try await repo.setReaction(.clap, on: a.id, in: K.circleID, isOn: true, viewer: K.owner)
        try await repo.setReaction(.clap, on: a.id, in: K.circleID, isOn: true, viewer: K.owner) // idempotent
        try await repo.setReaction(.heart, on: a.id, in: K.circleID, isOn: true, viewer: K.ben)
        await #expect(throws: GroupCommitmentError.notAllowed) { try await repo.setReaction(
            .heart,
            on: a.id,
            in: K.circleID,
            isOn: true,
            viewer: K.ana
        ) }
        let after = try await repo.feed(circleID: K.circleID, viewer: K.owner, limit: 10)
        let joined = try #require(after.first { $0.event.id == a.id })
        #expect(joined.reactionCounts == [.clap: 1]) // Ben's heart is hidden from Owen too
        #expect(joined.viewerReactions == [.clap] && joined.actorName == "Ana")
        try await repo.setReaction(.clap, on: a.id, in: K.circleID, isOn: false, viewer: K.owner)
        #expect(try await repo.feed(circleID: K.circleID, viewer: K.owner, limit: 10).first { $0.event.id == a.id }?.totalReactions == 0)
        // Hiding a kind removes it from the feed.
        try await repo.setPreference(CircleNotificationPreference(circleID: K.circleID, hiddenKinds: [.memberJoined]), viewer: K.owner)
        #expect(try await repo.feed(circleID: K.circleID, viewer: K.owner, limit: 10).isEmpty)
    }

    @Test("Encouragement caps hold in the store")
    func encouragement() async throws {
        let repo = Self.repo()
        try await repo.encourage(.youGotThis, to: K.ana, in: K.circleID, commitmentID: nil, viewer: K.owner)
        await #expect(throws: GroupCommitmentError.rateLimited) { try await repo.encourage(
            .proudOfYou,
            to: K.ana,
            in: K.circleID,
            commitmentID: nil,
            viewer: K.owner
        ) }
        await #expect(throws: GroupCommitmentError.notAllowed) { try await repo.encourage(
            .proudOfYou,
            to: K.owner,
            in: K.circleID,
            commitmentID: nil,
            viewer: K.owner
        ) }
        await #expect(throws: GroupCommitmentError.notAllowed) { try await repo.encourage(
            .proudOfYou,
            to: K.cy,
            in: K.circleID,
            commitmentID: nil,
            viewer: K.owner
        ) }
        let received = try await repo.encouragementsReceived(in: K.circleID, viewer: K.ana)
        #expect(received.count == 1 && received[0].preset == .youGotThis)
    }

    @Test("Unread counts per circle fall to zero when read, and rise again with news")
    func unreadFlow() async throws {
        let repo = Self.repo(clock: { K.now })
        let joined = CircleActivityEvent.memberJoined(circleID: K.circleID, member: K.ana, at: K.now.addingTimeInterval(-3600))
        _ = try await repo.publish(joined, viewer: K.ana)
        #expect(try await repo.unreadCounts(viewer: K.owner)[K.circleID] == 1)
        #expect(try await repo.unreadCounts(viewer: K.ana)[K.circleID] == 0) // your own doesn't count
        try await repo.markRead(circleID: K.circleID, viewer: K.owner)
        #expect(try await repo.unreadCounts(viewer: K.owner)[K.circleID] == 0)
        let later = CircleActivityEvent.focusSessionCompleted(
            circleID: K.circleID,
            member: K.ben,
            sessionID: UUID(),
            at: K.now.addingTimeInterval(60)
        )
        _ = try await repo.publish(later, viewer: K.ben)
        #expect(try await repo.unreadCounts(viewer: K.owner)[K.circleID] == 1)
    }

    @Test("Relaunch keeps events, reactions, preferences and read marks")
    func relaunch() async throws {
        let box = Box<CircleActivityBook>()
        let load: @Sendable () async -> CircleActivityBook? = { await box.get() }
        let save: @Sendable (CircleActivityBook) async -> Void = { await box.set($0) }
        let first = Self.repo(load: load, save: save)
        let e = CircleActivityEvent.memberJoined(circleID: K.circleID, member: K.ana, at: K.now)
        _ = try await first.publish(e, viewer: K.ana)
        try await first.setReaction(.fire, on: e.id, in: K.circleID, isOn: true, viewer: K.ben)
        try await first.setPreference(CircleNotificationPreference(circleID: K.circleID, level: .muted), viewer: K.ben)
        try await first.markRead(circleID: K.circleID, viewer: K.ben)
        let second = Self.repo(seed: DevelopmentFixtures.sampleCircleActivityBook, load: load, save: save)
        let items = try await second.feed(circleID: K.circleID, viewer: K.owner, limit: 10)
        #expect(items.count == 1 && items[0].reactionCounts == [.fire: 1])
        #expect(try await second.preference(for: K.circleID, viewer: K.ben).level == .muted)
        #expect(try await second.unreadCounts(viewer: K.ben)[K.circleID] == 0)
    }
}

private actor Box<Value: Sendable> {
    var value: Value?
    func set(_ new: Value) {
        value = new
    }

    func get() -> Value? {
        value
    }
}

@Suite("Which circles matter on Today")
struct CircleRelevanceTests {
    typealias K = CommitmentTestKit

    private func summary(
        _ name: String, needs: Bool = false, unread: Int = 0, active: Int = 0, progress: Double? = nil, hoursAgo: Double? = nil,
        level: NotificationLevel = .mentionsAndMilestones
    ) -> CircleTodaySummary {
        CircleTodaySummary(
            circleID: CircleID(StableID.uuid("circle-\(name)")), name: name, memberIDs: [], memberCount: 3, dailyProgress: progress,
            activeCommitments: (0 ..< active).map { _ in
                .init(id: GroupCommitmentID(), title: "t", mode: .together, fraction: 0.5)
            },
            recentAccomplishments: [], unreadCount: unread, lastActivityAt: hoursAgo.map { K.now.addingTimeInterval(-$0 * 3600) },
            viewerHasOpenCommitmentToday: needs, notificationLevel: level
        )
    }

    @Test("A circle that needs you today comes first, then news, then recency")
    func ordering() {
        let ranked = CircleRelevance.rank([
            summary("Quiet", hoursAgo: 200), summary("News", unread: 4, hoursAgo: 3), summary("Needs you", needs: true, hoursAgo: 100),
            summary("Busy", active: 3, hoursAgo: 30),
        ], now: K.now)
        #expect(ranked.map(\.name) == ["Needs you", "News", "Busy", "Quiet"])
    }

    @Test("Ties break by name so the order never flickers; the limit trims")
    func ties() {
        let a = summary("Alpha", unread: 1), b = summary("beta", unread: 1), c = summary("Gamma", unread: 1)
        #expect(CircleRelevance.rank([c, b, a], now: K.now).map(\.name) == ["Alpha", "beta", "Gamma"])
        #expect(CircleRelevance.rank([c, b, a], now: K.now, limit: 2).count == 2)
        #expect(CircleRelevance.rank([], now: K.now).isEmpty)
    }

    @Test("Muted circles show only when they need you, and chatter never lifts them")
    func muted() {
        let muted = summary("Muted", unread: 9, level: .muted)
        let needed = summary("Muted but due", needs: true, unread: 9, level: .muted)
        let ranked = CircleRelevance.rank([muted, needed, summary("Other", unread: 1)], now: K.now)
        #expect(ranked.map(\.name) == ["Muted but due", "Other"])
        #expect(CircleRelevance.score(needed, now: K.now) > 50)
    }

    @Test("Nearly-done circles get a nudge and unread is capped")
    func nudge() {
        #expect(CircleRelevance.score(summary("a", progress: 0.8), now: K.now) > CircleRelevance.score(
            summary("b", progress: 0.2),
            now: K.now
        ))
        #expect(CircleRelevance.score(summary("c", unread: 500), now: K.now) == CircleRelevance.score(summary("d", unread: 10), now: K.now))
    }
}
