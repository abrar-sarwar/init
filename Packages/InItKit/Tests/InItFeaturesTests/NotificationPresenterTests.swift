import Foundation
import InItCore
import InItFixtures
import Testing
@testable import InItFeatures

@MainActor
@Suite("In-app notification presenter")
struct NotificationPresenterTests {
    /// The gap between banners passes at once; a banner's own display time never does, so it stays until the test
    /// dismisses it.
    static let sleep: @Sendable (Duration) async throws -> Void = { duration in
        if duration == InAppNotificationPresenter.gap {
            return
        }
        try await Task.sleep(for: .seconds(3600))
    }

    static func make(focusing: Bool = false, dependencies: AppDependencies? = nil) -> (InAppNotificationPresenter, AppDependencies) {
        var deps = dependencies ?? AppDependencies.preview
        deps.notificationBook = InMemoryNotificationBookStore()
        let presenter = InAppNotificationPresenter(dependencies: deps, isFocusing: { focusing }, sleep: sleep)
        return (presenter, deps)
    }

    static func notice(
        _ kind: NotificationKind = .friendRequest, key: String = UUID().uuidString, circle: CircleID? = nil,
        actor: UserID? = UserID(), destination: NotificationDestination? = .friends, now: Date
    ) -> InItNotification {
        InItNotification(
            kind: kind, title: "Title \(key)", body: "Body", artwork: .symbol("person"), destination: destination,
            createdAt: now, dedupeKey: key, actorID: actor, circleID: circle
        )
    }

    @Test("One banner at a time; the next arrives only after the first has left")
    func oneAtATime() async {
        let (presenter, deps) = Self.make()
        let now = deps.dateProvider.now()
        let first = Self.notice(key: "a", now: now)
        await presenter.post(first)
        await presenter.post(Self.notice(key: "b", now: now))
        #expect(presenter.banner?.dedupeKey == "a")
        #expect(presenter.waitingCount == 1)
        await presenter.dismiss(first.id)
        #expect(presenter.banner?.dedupeKey == "b")
        #expect(presenter.waitingCount == 0)
    }

    @Test("A burst from one circle folds into one banner instead of five")
    func burstFolds() async {
        let (presenter, deps) = Self.make()
        let now = deps.dateProvider.now()
        let circle = CircleID()
        for index in 0 ..< 5 {
            await presenter.post(Self.notice(.accountability, key: "c\(index)", circle: circle, now: now))
        }
        // One banner, counting all five; nothing stacked behind it.
        #expect(presenter.banner?.foldedCount == 5)
        #expect(presenter.waitingCount == 0)
        let stored = await deps.notificationBook.book(for: deps.currentUserID).items
        #expect(stored.count == 5, "everything still lands in the notification center")
    }

    @Test("Rapid events from many people never pile up: past the limit they become one digest")
    func backlogDigest() async {
        let (presenter, deps) = Self.make()
        let now = deps.dateProvider.now()
        for index in 0 ..< 10 {
            await presenter.post(Self.notice(key: "p\(index)", now: now))
        }
        #expect(presenter.banner?.dedupeKey == "p0")
        #expect(presenter.waitingCount == 9)
        // Walk the queue: three individual banners and then one digest.
        var seen: [String] = []
        while let banner = presenter.banner {
            seen.append(banner.dedupeKey)
            await presenter.dismiss(banner.id)
        }
        #expect(seen.count == 1 + InAppNotificationPresenter.maximumQueue)
        #expect(seen.last == "digest")
    }

    @Test("The same notification twice (push and server history, say) shows and stores once")
    func dedupe() async {
        let (presenter, deps) = Self.make()
        let now = deps.dateProvider.now()
        let first = Self.notice(key: "same", now: now)
        #expect(await presenter.post(first) == .deliver)
        #expect(await presenter.post(Self.notice(key: "same", now: now)) == .suppress(.duplicate))
        #expect(await deps.notificationBook.book(for: deps.currentUserID).items.count == 1)
    }

    @Test("A category switched off shows nothing and stores nothing")
    func categoryOff() async {
        let (presenter, deps) = Self.make()
        await deps.notificationBook.update(for: deps.currentUserID) { $0.preferences.social = false }
        #expect(await presenter.post(Self.notice(now: deps.dateProvider.now())) == .suppress(.categoryOff))
        #expect(presenter.banner == nil)
        #expect(await deps.notificationBook.book(for: deps.currentUserID).items.isEmpty)
    }

    @Test("During a focus session banners wait, and appear once it ends")
    func focusHold() async {
        final class Flag: @unchecked Sendable {
            var on = true
        }
        let flag = Flag()
        var deps = AppDependencies.preview
        deps.notificationBook = InMemoryNotificationBookStore()
        let presenter = InAppNotificationPresenter(dependencies: deps, isFocusing: { flag.on }, sleep: Self.sleep)
        let now = deps.dateProvider.now()
        #expect(await presenter.post(Self.notice(key: "held", now: now)) == .hold(until: nil))
        #expect(presenter.banner == nil)
        await presenter.releaseHeld()
        #expect(presenter.banner == nil, "still focusing")
        flag.on = false
        await presenter.releaseHeld()
        #expect(presenter.banner?.dedupeKey == "held")
        presenter.reset()
    }

    @Test("Tapping a banner marks it read and opens what it's about")
    func openMarksRead() async {
        let (presenter, deps) = Self.make()
        var opened: NotificationDestination?
        presenter.open = { opened = $0 }
        let notification = Self.notice(destination: .messages, now: deps.dateProvider.now())
        await presenter.post(notification)
        await presenter.openBanner()
        #expect(opened == .messages)
        #expect(presenter.banner == nil)
        let book = await deps.notificationBook.book(for: deps.currentUserID)
        #expect(book.items.first?.isRead == true)
        #expect(book.engagement.last?.response == .opened)
    }

    @Test("Accepting a friend request from the banner really accepts it")
    func acceptFriend() async throws {
        var deps = AppDependencies.preview
        let me = deps.currentUserID
        let alex = UserID()
        let friends = InMemoryFriendRepository(people: [
            FriendProfile(id: me, handle: "me", displayName: "Me"), FriendProfile(id: alex, handle: "alex", displayName: "Alex"),
        ])
        try await friends.apply(.request, to: me, viewer: alex)
        deps.friends = friends
        let (presenter, _) = Self.make(dependencies: deps)
        let request = Self.notice(key: "fr", actor: alex, now: deps.dateProvider.now())
        await presenter.post(request)
        await presenter.perform(.acceptFriend, on: request)
        let connections = try await friends.connections(viewer: me)
        #expect(connections.contains { $0.id == alex && $0.status == .friends })
        #expect(presenter.feedback?.text == "You're friends now.")
        #expect(presenter.banner == nil)
    }

    @Test("A failed action says so instead of pretending it worked")
    func failedAction() async {
        var deps = AppDependencies.preview
        deps.friends = InMemoryFriendRepository(people: [])
        let (presenter, _) = Self.make(dependencies: deps)
        let request = Self.notice(key: "fr", now: deps.dateProvider.now())
        await presenter.perform(.acceptFriend, on: request)
        #expect(presenter.feedback?.tone == .info)
    }

    @Test("Each account has its own history")
    func accountsAreSeparate() async {
        let book = InMemoryNotificationBookStore()
        var first = AppDependencies.preview
        first.notificationBook = book
        var second = first
        second.currentUserID = UserID()
        let now = first.dateProvider.now()
        await InAppNotificationPresenter(dependencies: first, isFocusing: { false }, sleep: Self.sleep)
            .post(Self.notice(key: "mine", now: now))
        #expect(await book.book(for: first.currentUserID).items.count == 1)
        #expect(await book.book(for: second.currentUserID).items.isEmpty)
    }

    @Test("Confirmations replace each other and are never stored")
    func confirmations() async {
        let (presenter, deps) = Self.make()
        presenter.confirm(MicroFeedback("Saved."))
        presenter.confirm(MicroFeedback("Logged."))
        #expect(presenter.feedback?.text == "Logged.")
        #expect(await deps.notificationBook.book(for: deps.currentUserID).items.isEmpty)
    }

    @Test("A link resolves to the person's own goal, and to nothing that isn't theirs")
    func routing() async throws {
        let deps = AppDependencies.preview
        let mine = try #require(await (try? deps.goals.goals(ownedBy: deps.currentUserID))?.first)
        #expect(await NotificationRoute.resolve(.goal(mine.id), dependencies: deps) == .sheet(.goal(mine)))
        #expect(await NotificationRoute.resolve(.goal(GoalID()), dependencies: deps) == .tab(.today))
        #expect(await NotificationRoute.resolve(.circle(CircleID()), dependencies: deps) == .tab(.circles))
        #expect(await NotificationRoute.resolve(.milo, dependencies: deps) == .tab(.milo))
        #expect(await NotificationRoute.resolve(.friends, dependencies: deps) == .sheet(.friends))
    }

    @Test("Goal reminders follow the settings: off clears them, gentle keeps one a day")
    func reminderPreferences() {
        let goal = GoalID()
        let base = Date(timeIntervalSince1970: 1_796_306_400)
        let plan = [
            PlannedReminder(id: "goal-reminder|\(goal)|2026-12-03|a", goalID: goal, fireDate: base, title: "t", body: "b"),
            PlannedReminder(id: "goal-reminder|\(goal)|2026-12-03|b", goalID: goal, fireDate: base + 3600, title: "t", body: "b"),
            PlannedReminder(id: "goal-reminder|\(goal)|2026-12-04|a", goalID: goal, fireDate: base + 86_400, title: "t", body: "b"),
        ]
        var prefs = NotificationPreferences()
        #expect(GoalReminderService.applying(prefs, to: plan).count == 3)
        prefs.reminderFrequency = .gentle
        #expect(GoalReminderService.applying(prefs, to: plan).map(\.id) == [plan[0].id, plan[2].id])
        prefs.goalReminders = false
        #expect(GoalReminderService.applying(prefs, to: plan).isEmpty)
    }

    @Test("Only genuinely big unlocks get the full-screen moment")
    func milestoneTier() {
        let major = AchievementCatalog.definitions.filter(\.isMajorMilestone).map(\.title)
        #expect(major.contains("Still Growing"))
        #expect(!major.contains("Day One"), "rare but one step: the ordinary card")
        #expect(AchievementCatalog.definitions.filter { $0.rule == .streak && $0.target < 30 }.allSatisfy { !$0.isMajorMilestone })
        #expect(major.count < AchievementCatalog.definitions.count / 3, "kept special")
    }

    // MARK: Outside the app

    /// Records sends; knows one friendship.
    final class FakeDirectMessages: DirectMessageRepository, @unchecked Sendable {
        let friend: UserID
        let conversationID = DirectConversationID()
        private(set) var sent: [(String, UserID)] = []

        init(friend: UserID) {
            self.friend = friend
        }

        func conversations(viewer _: UserID) async throws -> [DirectConversation] {
            []
        }

        func conversation(with other: UserID, viewer _: UserID) async throws -> DirectConversationID? {
            other == friend ? conversationID : nil
        }

        func messages(in _: DirectConversationID, viewer _: UserID) async throws -> [DirectMessage] {
            []
        }

        func send(_ body: String, id _: UUID, in _: DirectConversationID, viewer: UserID) async throws {
            sent.append((body, viewer))
        }
    }

    @Test("Reply from a message notification sends as the person signed in, to the friend it came from")
    func replyFromNotification() async {
        let friend = UserID()
        let fake = FakeDirectMessages(friend: friend)
        var deps = AppDependencies.preview
        deps.directMessages = fake
        let (presenter, _) = Self.make(dependencies: deps)
        var message = Self.notice(.directMessage, key: "dm", actor: friend, destination: .messages, now: deps.dateProvider.now())
        message.recipientID = deps.currentUserID
        #expect(await presenter.reply("  On my way  ", to: message))
        #expect(fake.sent.count == 1)
        #expect(fake.sent.first?.0 == "On my way")
        #expect(fake.sent.first?.1 == deps.currentUserID)
        #expect(await !presenter.reply("   ", to: message), "nothing to send")
        var notAFriend = message
        notAFriend.actorID = UserID()
        #expect(await !presenter.reply("hi", to: notAFriend), "only an existing conversation")
    }

    @Test("A push addressed to another account on this phone is never acted on, shown or stored")
    func otherAccount() async {
        let friend = UserID()
        let fake = FakeDirectMessages(friend: friend)
        var deps = AppDependencies.preview
        deps.directMessages = fake
        let (presenter, _) = Self.make(dependencies: deps)
        var message = Self.notice(.directMessage, key: "dm2", actor: friend, destination: .messages, now: deps.dateProvider.now())
        message.recipientID = UserID()
        #expect(await !presenter.reply("hi", to: message))
        #expect(fake.sent.isEmpty)

        var request = Self.notice(.friendRequest, key: "fr2", actor: friend, now: deps.dateProvider.now())
        request.recipientID = UserID()
        await presenter.perform(.acceptFriend, on: request)
        #expect(presenter.feedback?.text == "That was for another account on this phone.")

        let bridge = NotificationEventBridge()
        bridge.attach(presenter, userID: deps.currentUserID) { _ in }
        #expect(await bridge.presentInApp(request), "handled: the system shows nothing either")
        #expect(presenter.banner == nil)
        #expect(await deps.notificationBook.book(for: deps.currentUserID).items.isEmpty)
        bridge.detach(presenter)
    }

    @Test("Accept without a friends server opens Friends instead of doing nothing")
    func acceptOffline() async {
        var deps = AppDependencies.preview
        deps.friends = nil
        let (presenter, _) = Self.make(dependencies: deps)
        var opened: NotificationDestination?
        presenter.open = { opened = $0 }
        let request = Self.notice(.friendRequest, key: "fr3", actor: UserID(), now: deps.dateProvider.now())
        await presenter.perform(.acceptFriend, on: request)
        #expect(opened == .friends)
    }
}
