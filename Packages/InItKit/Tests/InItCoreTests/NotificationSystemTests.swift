import Foundation
import Testing
@testable import InItCore

@Suite("Notification system rules")
struct NotificationSystemTests {
    static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    /// 2026-12-03 14:00 UTC.
    static let afternoon = Date(timeIntervalSince1970: 1_796_306_400)
    static let context = DeliveryContext(calendar: utc)

    static func at(hour: Int, minute: Int = 0, dayOffset: Int = 0) -> Date {
        let day = utc.date(byAdding: .day, value: dayOffset, to: utc.startOfDay(for: afternoon))!
        return utc.date(bySettingHour: hour, minute: minute, second: 0, of: day)!
    }

    static func notice(
        _ kind: NotificationKind, key: String = UUID().uuidString, circle: CircleID? = nil, at: Date = afternoon
    ) -> InItNotification {
        InItNotification(kind: kind, title: "t", artwork: .symbol("x"), createdAt: at, dedupeKey: key, circleID: circle)
    }

    // MARK: Policy

    @Test("A category switched off is never shown, in the app or on the lock screen")
    func categoryOff() {
        var prefs = NotificationPreferences()
        prefs.social = false
        for channel in [NotificationChannel.inApp, .system] {
            let decision = NotificationPolicy.decide(
                Self.notice(.friendRequest), channel: channel, preferences: prefs, deliveries: [], now: Self.afternoon,
                context: Self.context
            )
            #expect(decision == .suppress(.categoryOff))
        }
    }

    @Test("The same notification is shown once per channel, however many times it arrives")
    func dedupe() {
        let first = Self.notice(.friendRequest, key: "fr|a")
        let log = [DeliveryRecord(first, channel: .inApp, at: Self.afternoon.addingTimeInterval(-60))]
        #expect(NotificationPolicy.decide(
            Self.notice(.friendRequest, key: "fr|a"), channel: .inApp, preferences: .default, deliveries: log,
            now: Self.afternoon, context: Self.context
        ) == .suppress(.duplicate))
        // The lock-screen copy of it is a different delivery.
        #expect(NotificationPolicy.decide(
            Self.notice(.friendRequest, key: "fr|a"), channel: .system, preferences: .default, deliveries: log,
            now: Self.afternoon, context: Self.context
        ) == .deliver)
    }

    @Test("A burst from one circle inside the cooldown is folded, and the cooldown ends")
    func cooldown() {
        let circle = CircleID()
        let log = [DeliveryRecord(
            Self.notice(.accountability, circle: circle),
            channel: .inApp,
            at: Self.afternoon.addingTimeInterval(-60)
        )]
        #expect(NotificationPolicy.decide(
            Self.notice(.accountability, circle: circle), channel: .inApp, preferences: .default, deliveries: log,
            now: Self.afternoon, context: Self.context
        ) == .suppress(.cooldown))
        // Another circle isn't affected.
        #expect(NotificationPolicy.decide(
            Self.notice(.accountability, circle: CircleID()), channel: .inApp, preferences: .default, deliveries: log,
            now: Self.afternoon, context: Self.context
        ) == .deliver)
        #expect(NotificationPolicy.decide(
            Self.notice(.accountability, circle: circle), channel: .inApp, preferences: .default, deliveries: log,
            now: Self.afternoon.addingTimeInterval(NotificationKind.accountability.cooldown), context: Self.context
        ) == .deliver)
    }

    @Test("Lock-screen nudges stop at the daily cap; requests someone is waiting on and scheduled reminders don't")
    func dailyCap() {
        var prefs = NotificationPreferences()
        prefs.reminderFrequency = .gentle
        let log = (0 ..< 4).map { index in
            DeliveryRecord(
                dedupeKey: "k\(index)", groupKey: "g\(index)", kind: .milo, channel: .system, at: Self.at(hour: 9 + index)
            )
        }
        #expect(NotificationPolicy.decide(
            Self.notice(.milo), channel: .system, preferences: prefs, deliveries: log, now: Self.afternoon, context: Self.context
        ) == .suppress(.dailyCap))
        #expect(NotificationPolicy.decide(
            Self.notice(.friendRequest), channel: .system, preferences: prefs, deliveries: log, now: Self.afternoon,
            context: Self.context
        ) == .deliver)
        #expect(NotificationPolicy.decide(
            Self.notice(.goalReminder), channel: .system, preferences: prefs, deliveries: log, now: Self.afternoon,
            context: Self.context
        ) == .deliver)
        // Yesterday's don't count.
        #expect(NotificationPolicy.decide(
            Self.notice(.milo), channel: .system, preferences: prefs, deliveries: log, now: Self.at(hour: 14, dayOffset: 1),
            context: Self.context
        ) == .deliver)
    }

    @Test("Quiet hours hold what can wait until they end, across midnight; a chosen reminder still fires")
    func quietHours() {
        let late = Self.at(hour: 23, minute: 30)
        #expect(NotificationPolicy.decide(
            Self.notice(.accountability), channel: .system, preferences: .default, deliveries: [], now: late, context: Self.context
        ) == .hold(until: Self.at(hour: 8, dayOffset: 1)))
        let early = Self.at(hour: 6)
        #expect(NotificationPolicy.decide(
            Self.notice(.accountability), channel: .system, preferences: .default, deliveries: [], now: early, context: Self.context
        ) == .hold(until: Self.at(hour: 8)))
        #expect(NotificationPolicy.decide(
            Self.notice(.goalReminder), channel: .system, preferences: .default, deliveries: [], now: late, context: Self.context
        ) == .deliver)
        // In the app, the person is looking: quiet hours are about the lock screen.
        #expect(NotificationPolicy.decide(
            Self.notice(.accountability), channel: .inApp, preferences: .default, deliveries: [], now: late, context: Self.context
        ) == .deliver)
        var off = NotificationPreferences()
        off.quietHours = .off
        #expect(NotificationPolicy.decide(
            Self.notice(.accountability), channel: .system, preferences: off, deliveries: [], now: late, context: Self.context
        ) == .deliver)
    }

    @Test("Quiet hours that don't wrap midnight")
    func quietHoursSameDay() {
        let siesta = QuietHours(startMinute: 13 * 60, endMinute: 15 * 60)
        #expect(siesta.contains(Self.afternoon, calendar: Self.utc))
        #expect(siesta.end(after: Self.afternoon, calendar: Self.utc) == Self.at(hour: 15))
        #expect(!siesta.contains(Self.at(hour: 15), calendar: Self.utc))
        #expect(!QuietHours.off.isEnabled)
    }

    @Test("A focus session holds banners; focus's own and confirmations still show")
    func focusHold() {
        let focusing = DeliveryContext(isFocusing: true, calendar: Self.utc)
        #expect(NotificationPolicy.decide(
            Self.notice(.friendRequest), channel: .inApp, preferences: .default, deliveries: [], now: Self.afternoon, context: focusing
        ) == .hold(until: nil))
        #expect(NotificationPolicy.decide(
            Self.notice(.focusComplete), channel: .inApp, preferences: .default, deliveries: [], now: Self.afternoon, context: focusing
        ) == .deliver)
        #expect(NotificationPolicy.decide(
            Self.notice(.confirmation), channel: .inApp, preferences: .default, deliveries: [], now: Self.afternoon, context: focusing
        ) == .deliver)
    }

    @Test("Advice only counts with AI suggestions on, only makes things quieter, and never touches requests or reminders")
    func adviceIsAdvisory() {
        let suppress = NotificationAdvice(action: .suppress, reason: "test")
        // Off by default: ignored.
        #expect(NotificationPolicy.decide(
            Self.notice(.milo), channel: .inApp, preferences: .default, deliveries: [], now: Self.afternoon,
            context: Self.context, advice: suppress
        ) == .deliver)
        var prefs = NotificationPreferences()
        prefs.recommendations = true
        #expect(NotificationPolicy.decide(
            Self.notice(.milo), channel: .inApp, preferences: prefs, deliveries: [], now: Self.afternoon,
            context: Self.context, advice: suppress
        ) == .suppress(.advised))
        for kind in [NotificationKind.friendRequest, .directMessage, .goalReminder, .focusComplete, .circleInvitation] {
            #expect(NotificationPolicy.decide(
                Self.notice(kind), channel: .inApp, preferences: prefs, deliveries: [], now: Self.afternoon,
                context: Self.context, advice: suppress
            ) == .deliver)
        }
        // A delay can't be in the past, and is capped at half a day.
        let far = NotificationAdvice(action: .delay(until: Self.afternoon.addingTimeInterval(86_400 * 3)), reason: "")
        #expect(NotificationPolicy.decide(
            Self.notice(.milo), channel: .inApp, preferences: prefs, deliveries: [], now: Self.afternoon,
            context: Self.context, advice: far
        ) == .hold(until: Self.afternoon.addingTimeInterval(NotificationAdvice.maximumDelay)))
        let past = NotificationAdvice(action: .delay(until: Self.afternoon.addingTimeInterval(-60)), reason: "")
        #expect(NotificationPolicy.decide(
            Self.notice(.milo), channel: .inApp, preferences: prefs, deliveries: [], now: Self.afternoon,
            context: Self.context, advice: past
        ) == .deliver)
    }

    // MARK: Intelligence

    @Test("On-device advice folds kinds that are almost never opened, and leaves requests alone")
    func ruleBasedAdvice() async {
        let rules = RuleBasedNotificationIntelligence()
        let ignored = NotificationSignals(delivered: [.milo: 10, .friendRequest: 10], opened: [:])
        #expect(await rules.advise(Self.notice(.milo), signals: ignored, now: Self.afternoon, calendar: Self.utc).action == .group)
        #expect(await rules.advise(Self.notice(.friendRequest), signals: ignored, now: Self.afternoon, calendar: Self.utc) == .asIs)
        // Too little history to judge.
        let thin = NotificationSignals(delivered: [.milo: 3], opened: [:])
        #expect(await rules.advise(Self.notice(.milo), signals: thin, now: Self.afternoon, calendar: Self.utc) == .asIs)
        // A Milo nudge at 14:00 for someone who's active at 7:00 waits for 7:00 the next morning.
        let morning = NotificationSignals(usualActiveHours: [7])
        #expect(await rules.advise(Self.notice(.milo), signals: morning, now: Self.afternoon, calendar: Self.utc).action
            == .delay(until: Self.at(hour: 7, dayOffset: 1)))
    }

    @Test("Signals carry counts and hours only, and need three visits to call an hour usual")
    func signals() {
        var book = NotificationBook()
        book.logDelivery(DeliveryRecord(Self.notice(.milo), channel: .system, at: Self.afternoon))
        book.logResponse(EngagementRecord(kind: .milo, response: .opened, at: Self.afternoon))
        let times = [Self.at(hour: 7), Self.at(hour: 7, dayOffset: -1), Self.at(hour: 7, dayOffset: -2), Self.at(hour: 20)]
        let signals = NotificationSignals.from(book: book, activityTimes: times, calendar: Self.utc)
        #expect(signals.delivered[.milo] == 1)
        #expect(signals.opened[.milo] == 1)
        #expect(signals.usualActiveHours == [7])
    }

    // MARK: Book

    @Test("History dedupes, sorts newest first, never stores confirmations, and keeps read marks across a merge")
    func book() {
        var book = NotificationBook()
        let added = book.record(Self.notice(.friendRequest, key: "a", at: Self.at(hour: 9)))
        let again = book.record(Self.notice(.friendRequest, key: "a", at: Self.at(hour: 10)))
        let confirmation = book.record(Self.notice(.confirmation))
        #expect(added)
        #expect(!again)
        #expect(!confirmation)
        book.record(Self.notice(.milo, key: "b", at: Self.at(hour: 11)))
        #expect(book.items.map(\.dedupeKey) == ["b", "a"])
        #expect(book.unreadCount == 2)
        let first = book.items[1].id
        book.markRead([first], at: Self.afternoon)
        var remote = Self.notice(.friendRequest, key: "a")
        remote.readAt = nil
        book.merge(remote: [remote, Self.notice(.circleJoinRequest, key: "c", at: Self.at(hour: 12))])
        #expect(book.items.first { $0.dedupeKey == "a" }?.isRead == true)
        #expect(book.items.count == 3)
        book.markAllRead(at: Self.afternoon)
        #expect(book.unreadCount == 0)
    }

    @Test("History is bounded in size and age")
    func bookBounds() {
        var book = NotificationBook()
        for index in 0 ..< (NotificationBook.maximumItems + 20) {
            book.record(Self.notice(.milo, key: "\(index)", at: Self.afternoon.addingTimeInterval(Double(index))))
        }
        #expect(book.items.count == NotificationBook.maximumItems)
        #expect(book.items.first?.dedupeKey == "\(NotificationBook.maximumItems + 19)")
        book.prune(now: Self.afternoon.addingTimeInterval(NotificationBook.retention + 86_400))
        #expect(book.items.isEmpty)
    }

    @Test("Preferences from an older build decode with defaults; quiet defaults stay quiet")
    func preferencesDecoding() throws {
        let old = try JSONDecoder().decode(NotificationPreferences.self, from: Data(#"{"social": false}"#.utf8))
        #expect(!old.social)
        #expect(old.circles)
        #expect(!old.recommendations)
        #expect(!old.competitive)
        #expect(!old.sensitivePreviews)
        #expect(old.quietHours == QuietHours())
        var prefs = NotificationPreferences()
        prefs.reminderFrequency = .off
        #expect(!prefs.allows(.goals))
        #expect(prefs.allows(.focus))
    }

    // MARK: Links and payloads

    @Test("Every destination survives a round trip through its link; anything else is refused")
    func links() {
        let all: [NotificationDestination] = [
            .today, .goal(GoalID()), .circle(CircleID()), .friends, .messages, .notifications, .milo, .achievements, .focus,
            .commitment(GroupCommitmentID()), .notificationSettings,
        ]
        for destination in all {
            #expect(NotificationDestination(url: destination.url) == destination)
        }
        for bad in [
            "https://example.com/goal/x",
            "initapp://goal/not-a-uuid",
            "initapp://goal",
            "initapp://nowhere",
            "initapp://today/extra",
            "initapp://settings/billing"
        ] {
            #expect(NotificationDestination(link: bad) == nil)
        }
    }

    @Test("A push payload becomes a notification; malformed ones are dropped")
    func payload() {
        let actor = UUID()
        let info: [AnyHashable: Any] = ["init": [
            "v": 1, "id": "n1", "kind": "friend_request", "category": "social", "link": "initapp://friends",
            "actor_id": actor.uuidString, "actor_name": "Alex", "dedupe": "friend_request|x",
        ]]
        let parsed = PushPayload.notification(
            userInfo: info,
            title: "Alex wants to lock in with you",
            body: "b",
            receivedAt: Self.afternoon
        )
        #expect(parsed?.kind == .friendRequest)
        #expect(parsed?.destination == .friends)
        #expect(parsed?.actorID == UserID(actor))
        #expect(parsed?.dedupeKey == "friend_request|x")
        #expect(parsed?.artwork == .person(name: "Alex", avatarURL: nil))
        #expect(parsed?.actions == [.acceptFriend, .declineFriend])
        #expect(PushPayload.notification(
            userInfo: ["init": ["id": "n", "kind": "nonsense"]],
            title: "",
            body: "",
            receivedAt: Self.afternoon
        ) == nil)
        #expect(PushPayload.notification(userInfo: ["init": ["kind": "milo"]], title: "", body: "", receivedAt: Self.afternoon) == nil)
        #expect(PushPayload.notification(userInfo: ["aps": [:]], title: "", body: "", receivedAt: Self.afternoon) == nil)
        // A local notification's userInfo reads back the same way.
        let local = InItNotification(
            kind: .goalReminder, title: "Read", artwork: .milo(.happy), destination: .goal(GoalID()), createdAt: Self.afternoon,
            dedupeKey: "goal-reminder|x"
        )
        let back = PushPayload.notification(userInfo: PushPayload.userInfo(for: local), title: "Read", body: "", receivedAt: Self.afternoon)
        #expect(back?.destination == local.destination)
        #expect(back?.dedupeKey == local.dedupeKey)
    }

    // MARK: Voice

    @Test("Every line in the library passes the voice check: no emoji, no guilt, no pile of exclamation marks")
    func voice() {
        let moments: [NotificationVoice.Moment] = [
            .goalReminder, .goalReminderBehind, .lastOneToday, .circleActive, .friendCheckedIn(name: "Alex"), .everyoneShowedUp,
            .friendsGettingItDone(count: 3), .someoneCatchingUp, .circleOnARoll, .achievement, .streak(days: 7),
            .streak(days: 30), .personalBest, .allDoneToday, .habitForming, .sharedGoal, .sharedGoalWith(name: "Alex"),
            .circleCloseToGoal(sessionsLeft: 2), .lockInRequest, .focusStart, .focusComplete(minutes: 25), .focusBack,
            .focusReady, .miloMissedYou, .miloProud, .miloNoticed, .miloGrown, .weeklySummary,
        ]
        for moment in moments {
            for competitive in [false, true] {
                for line in NotificationVoice.lines(for: moment, competitive: competitive) {
                    #expect(NotificationVoice.violations(in: line).isEmpty, "\(line)")
                }
            }
        }
        #expect(NotificationVoice.lines(for: .friendsGettingItDone(count: 3)) == ["Three of your friends are getting it done."])
        #expect(NotificationVoice.lines(for: .streak(days: 7)) == ["Seven days. No small thing."])
    }

    @Test("Comparisons appear only for people who opted into competition")
    func competitiveOnlyWhenOptedIn() {
        #expect(!NotificationVoice.lines(for: .someoneCatchingUp).contains("Someone's catching up to you."))
        #expect(NotificationVoice.lines(for: .someoneCatchingUp, competitive: true) == ["Someone's catching up to you."])
    }

    @Test("The voice check catches what it should")
    func voiceCheck() {
        #expect(NotificationVoice.violations(in: "Nice work \u{1F525}").contains("emoji"))
        #expect(NotificationVoice.violations(in: "Go go go!!").contains("more than one exclamation mark"))
        #expect(!NotificationVoice.violations(in: "Don't break your streak").isEmpty)
        #expect(!NotificationVoice.violations(in: "You missed yesterday").isEmpty)
        #expect(NotificationVoice.violations(in: "Seven days. No small thing. #1").isEmpty)
    }

    @Test("A line is stable for its seed and rotates across seeds")
    func stableChoice() {
        let a = NotificationVoice.line(for: .goalReminder, seed: "goal|2026-12-03")
        #expect(a == NotificationVoice.line(for: .goalReminder, seed: "goal|2026-12-03"))
        let week = (1 ... 7).map { NotificationVoice.line(for: .goalReminder, seed: "goal|2026-12-0\($0)") }
        #expect(Set(week).count > 1)
    }
}
