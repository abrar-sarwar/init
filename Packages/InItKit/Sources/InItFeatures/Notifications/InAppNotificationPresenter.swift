import Foundation
import InItCore
import Observation
import OSLog

/// A Level 1 pop-up: the app confirming something the person just did.
public struct MicroFeedback: Identifiable, Sendable, Hashable {
    public enum Tone: Sendable, Hashable {
        case done
        case saved
        case info
    }

    public let id = UUID()
    public let text: String
    public let symbolName: String
    public let tone: Tone

    public init(_ text: String, symbolName: String = "checkmark", tone: Tone = .done) {
        self.text = text
        self.symbolName = symbolName
        self.tone = tone
    }
}

/// The one place in-app notifications are presented, whatever screen or tab is showing.
///
/// - Every notification passes `NotificationPolicy` (switches, dedupe, cooldown, focus hold, advice) and goes into the
///   account's history, unless it was a duplicate.
/// - One banner at a time, with a short gap between two, so they never overlap. A burst from the same person or circle
///   is folded into the banner already waiting or showing ("+2"), and a long backlog becomes one "more updates" banner
///   that opens the notification center.
/// - A banner stays a few seconds, longer under VoiceOver, and doesn't time out while it's being touched.
/// - While a focus session runs, banners wait (focus's own and confirmations excepted) and appear when it ends.
///
/// Only the overlay observes this object; the screens underneath never re-render because a banner changed.
@MainActor
@Observable
public final class InAppNotificationPresenter {
    public private(set) var banner: InItNotification?
    public private(set) var feedback: MicroFeedback?
    /// Waiting behind the current banner. Shown as a small count on it.
    public private(set) var waitingCount = 0

    @ObservationIgnored private var queue: [InItNotification] = []
    @ObservationIgnored private var held: [InItNotification] = []
    @ObservationIgnored private var bannerTask: Task<Void, Never>?
    @ObservationIgnored private var feedbackTask: Task<Void, Never>?
    @ObservationIgnored private var heldRetry: Task<Void, Never>?
    @ObservationIgnored private var isPaused = false
    /// True between one banner leaving and the next arriving.
    @ObservationIgnored private var inGap = false
    @ObservationIgnored private let dependencies: AppDependencies
    @ObservationIgnored private let isFocusing: @MainActor () async -> Bool
    @ObservationIgnored private let sleep: @Sendable (Duration) async throws -> Void
    @ObservationIgnored private let logger = Logger(subsystem: "com.initapp.ios", category: "notifications")
    /// Where a tapped notification goes. Set by the shell.
    @ObservationIgnored public var open: @MainActor (NotificationDestination) -> Void = { _ in }
    /// Longer banners for people using VoiceOver. Set by the overlay from the environment.
    @ObservationIgnored public var voiceOverRunning = false
    /// Debug demo only: keeps each item up long enough to be captured on a slow machine.
    @ObservationIgnored var holdScale = 1

    /// Most banners queued; past it the rest become one "more updates" banner.
    public nonisolated static let maximumQueue = 3
    /// Pause between one banner leaving and the next arriving, so two never overlap.
    public nonisolated static let gap: Duration = .milliseconds(450)

    public init(
        dependencies: AppDependencies,
        isFocusing: (@MainActor () async -> Bool)? = nil,
        sleep: (@Sendable (Duration) async throws -> Void)? = nil
    ) {
        self.dependencies = dependencies
        self.isFocusing = isFocusing ?? { await FocusActivity.isSessionRunning(dependencies: dependencies) }
        self.sleep = sleep ?? { try await Task.sleep(for: $0) }
    }

    public nonisolated static func displayDuration(for level: PresentationLevel, voiceOver: Bool) -> Duration {
        let base: Duration = switch level {
        case .micro: .milliseconds(1600)
        case .social: .milliseconds(4200)
        case .achievement, .milestone: .milliseconds(5500)
        }
        return voiceOver ? base * 2 : base
    }

    // MARK: Posting

    /// Level 1: confirms an ordinary action. A new one replaces the one showing. Never stored.
    public func confirm(_ feedback: MicroFeedback) {
        self.feedback = feedback
        feedbackTask?.cancel()
        let duration = Self.displayDuration(for: .micro, voiceOver: voiceOverRunning) * holdScale
        feedbackTask = Task { [weak self, sleep] in
            try? await sleep(duration)
            guard !Task.isCancelled else { return }
            self?.feedback = nil
        }
    }

    /// Posts a Level 2 or 3 notification. Returns what the policy decided, for tests and logs.
    @discardableResult
    public func post(_ notification: InItNotification) async -> DeliveryDecision {
        if notification.kind == .confirmation {
            confirm(MicroFeedback(notification.title))
            return .deliver
        }
        let user = dependencies.currentUserID
        let now = dependencies.dateProvider.now()
        let book = await dependencies.notificationBook.book(for: user)
        let signals = NotificationSignals.from(book: book, activityTimes: [], calendar: .current)
        let advice = await dependencies.notificationIntelligence.advise(notification, signals: signals, now: now, calendar: .current)
        let focusing = await isFocusing()
        let decision = NotificationPolicy.decide(
            notification, channel: .inApp, preferences: book.preferences, deliveries: book.deliveries, now: now,
            context: DeliveryContext(isFocusing: focusing), advice: advice
        )
        let storable = decision != .suppress(.duplicate) && decision != .suppress(.categoryOff)
        if storable {
            await dependencies.notificationBook.update(for: user) { $0.record(notification) }
            NotificationCenter.default.post(name: .inItNotificationsChanged, object: nil)
        }
        switch decision {
        case .deliver:
            await dependencies.notificationBook.update(for: user) {
                $0.logDelivery(DeliveryRecord(notification, channel: .inApp, at: now))
            }
            enqueue(notification)
        case .hold:
            if !held.contains(where: { $0.dedupeKey == notification.dedupeKey }) {
                held.append(notification)
            }
            scheduleHeldRetry()
        case .suppress(.cooldown) where isShowingOrQueued(notification.groupKey):
            // Same person or circle again within moments: the banner already up (or waiting) counts it, no new one.
            enqueue(notification)
        case let .suppress(reason):
            logger.debug("Notification not shown: \(reason.rawValue, privacy: .public)")
        }
        return decision
    }

    private func isShowingOrQueued(_ groupKey: String) -> Bool {
        banner?.groupKey == groupKey || queue.contains { $0.groupKey == groupKey }
    }

    private func enqueue(_ notification: InItNotification) {
        if var showing = banner, showing.groupKey == notification.groupKey {
            showing.foldedCount += 1
            showing.title = notification.title
            showing.body = notification.body
            banner = showing
            return
        }
        if let index = queue.firstIndex(where: { $0.groupKey == notification.groupKey }) {
            let folded = queue[index].foldedCount + 1
            queue[index] = notification
            queue[index].foldedCount = folded
        } else if queue.count >= Self.maximumQueue {
            foldIntoDigest(notification)
        } else {
            queue.append(notification)
        }
        waitingCount = queue.reduce(0) { $0 + $1.foldedCount }
        showNextIfIdle()
    }

    /// Past the queue limit, everything else is one banner that opens the notification center.
    private func foldIntoDigest(_ notification: InItNotification) {
        let digestKey = "digest"
        if let index = queue.firstIndex(where: { $0.dedupeKey == digestKey }) {
            queue[index].foldedCount += notification.foldedCount
            queue[index].title = "\(queue[index].foldedCount) more updates"
            return
        }
        queue.removeLast()
        queue.append(InItNotification(
            id: "digest", kind: .accountability, title: "2 more updates", body: "They're waiting in your notifications.",
            artwork: .milo(.happy), destination: .notifications, createdAt: dependencies.dateProvider.now(), dedupeKey: digestKey,
            foldedCount: 2
        ))
    }

    private func showNextIfIdle() {
        guard banner == nil, !inGap, !queue.isEmpty else { return }
        let next = queue.removeFirst()
        waitingCount = queue.reduce(0) { $0 + $1.foldedCount }
        banner = next
        scheduleAutoDismiss(for: next)
    }

    private func scheduleAutoDismiss(for notification: InItNotification) {
        bannerTask?.cancel()
        guard !isPaused else { return }
        let duration = Self.displayDuration(for: notification.level, voiceOver: voiceOverRunning) * holdScale
        bannerTask = Task { [weak self, sleep] in
            try? await sleep(duration)
            guard !Task.isCancelled else { return }
            await self?.dismiss(notification.id, response: .ignored)
        }
    }

    // MARK: Interaction

    /// A finger is on the banner: it doesn't time out until it's let go.
    public func pause() {
        isPaused = true
        bannerTask?.cancel()
    }

    public func resume() {
        isPaused = false
        if let banner {
            scheduleAutoDismiss(for: banner)
        }
    }

    /// The banner leaves (swiped away, or timed out), and after a short gap the next one arrives.
    public func dismiss(_ id: String, response: NotificationResponse = .dismissed) async {
        guard let shown = banner, shown.id == id else { return }
        bannerTask?.cancel()
        isPaused = false
        banner = nil
        let user = dependencies.currentUserID
        let now = dependencies.dateProvider.now()
        await dependencies.notificationBook.update(for: user) {
            $0.logResponse(EngagementRecord(kind: shown.kind, response: response, at: now))
        }
        await pauseBetweenBanners()
    }

    private func pauseBetweenBanners() async {
        inGap = true
        try? await sleep(Self.gap)
        inGap = false
        showNextIfIdle()
    }

    /// The banner was tapped: it's read, and the person is taken to it.
    public func openBanner() async {
        guard let shown = banner else { return }
        let user = dependencies.currentUserID
        let now = dependencies.dateProvider.now()
        await dependencies.notificationBook.update(for: user) {
            $0.markRead([shown.id], at: now)
            $0.logResponse(EngagementRecord(kind: shown.kind, response: .opened, at: now))
        }
        try? await dependencies.notificationRemote?.markRead([shown.id], viewer: user)
        NotificationCenter.default.post(name: .inItNotificationsChanged, object: nil)
        if let destination = shown.destination {
            open(destination)
        }
        bannerTask?.cancel()
        isPaused = false
        banner = nil
        await pauseBetweenBanners()
    }

    /// An inline action on a banner or in the notification center.
    public func perform(_ action: NotificationAction, on notification: InItNotification) async {
        let viewer = dependencies.currentUserID
        logger.info("Action \(action.rawValue, privacy: .public) on \(notification.kind.rawValue, privacy: .public)")
        guard isForCurrentAccount(notification) else {
            logger.info("Action refused: notification is for another account")
            confirm(MicroFeedback("That was for another account on this phone.", symbolName: "person.crop.circle", tone: .info))
            return
        }
        do {
            switch action {
            case .acceptFriend, .declineFriend:
                // Without friends on a server (offline development), the request is answered on the Friends screen.
                guard let friends = dependencies.friends, let person = notification.actorID else {
                    open(.friends)
                    return
                }
                try await friends.apply(action == .acceptFriend ? .accept : .decline, to: person, viewer: viewer)
                confirm(MicroFeedback(action == .acceptFriend ? "You're friends now." : "Request declined.", symbolName: "person.2"))
            case .cheer:
                // Only when there's someone to cheer in a circle; otherwise the notification just opens.
                guard let person = notification.actorID, let circle = notification.circleID else {
                    if let destination = notification.destination {
                        open(destination)
                    }
                    return
                }
                try await dependencies.circleActivity.encourage(
                    .proudOfYou, to: person, in: circle, commitmentID: nil, viewer: viewer
                )
                confirm(MicroFeedback("Cheer sent.", symbolName: "hands.clap"))
            case .joinCircle, .view:
                // Joining always goes through the join screen, so what's shared is chosen there, never assumed.
                if let destination = notification.destination {
                    open(destination)
                }
            case .reply, .later:
                // Outside the app only: replies arrive with their text (`reply`), "later" is handled by the system side.
                return
            }
            let now = dependencies.dateProvider.now()
            await dependencies.notificationBook.update(for: viewer) {
                $0.markRead([notification.id], at: now)
                $0.logResponse(EngagementRecord(kind: notification.kind, response: .opened, at: now))
            }
            NotificationCenter.default.post(name: .inItNotificationsChanged, object: nil)
            if banner?.id == notification.id {
                await dismiss(notification.id, response: .opened)
            }
        } catch {
            logger.error("Action \(action.rawValue, privacy: .public) failed")
            confirm(MicroFeedback("That didn't go through. Try again in a moment.", symbolName: "arrow.clockwise", tone: .info))
        }
    }

    /// A push addressed to someone else (the phone switched accounts after it was sent) is never acted on.
    func isForCurrentAccount(_ notification: InItNotification) -> Bool {
        notification.recipientID.map { $0 == dependencies.currentUserID } ?? true
    }

    /// Sends a reply typed under a message notification, as the person signed in: to the friend it came from, or to the
    /// circle's chat (the server checks membership). Anything addressed to another account is refused. `true` once sent.
    public func reply(_ text: String, to notification: InItNotification) async -> Bool {
        let body = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(DirectMessage.maxLength))
        guard !body.isEmpty, isForCurrentAccount(notification) else { return false }
        let viewer = dependencies.currentUserID
        do {
            switch notification.kind {
            case .directMessage:
                guard let friend = notification.actorID, let messages = dependencies.directMessages,
                      let conversation = try await messages.conversation(with: friend, viewer: viewer)
                else { return false }
                try await messages.send(body, id: UUID(), in: conversation, viewer: viewer)
            case .circleMessage:
                guard let circle = notification.circleID, let messages = dependencies.messages else { return false }
                try await messages.send(CircleMessage(circleID: circle, authorID: viewer, text: body, kind: .message))
            default:
                return false
            }
        } catch {
            return false
        }
        let now = dependencies.dateProvider.now()
        await dependencies.notificationBook.update(for: viewer) {
            $0.markRead([notification.id], at: now)
            $0.logResponse(EngagementRecord(kind: notification.kind, response: .opened, at: now))
        }
        NotificationCenter.default.post(name: .inItNotificationsChanged, object: nil)
        return true
    }

    // MARK: Held while focusing

    /// Shows what waited for a focus session, once it has ended.
    public func releaseHeld() async {
        guard !held.isEmpty, await !isFocusing() else { return }
        let waiting = held
        held = []
        for notification in waiting {
            enqueue(notification)
        }
    }

    private func scheduleHeldRetry() {
        guard heldRetry == nil else { return }
        heldRetry = Task { [weak self, sleep] in
            while !Task.isCancelled {
                try? await sleep(.seconds(20))
                guard let self else { return }
                await releaseHeld()
                if held.isEmpty {
                    heldRetry = nil
                    return
                }
            }
        }
    }

    /// Everything stops: the account changed or the shell went away.
    public func reset() {
        bannerTask?.cancel()
        feedbackTask?.cancel()
        heldRetry?.cancel()
        heldRetry = nil
        queue = []
        held = []
        banner = nil
        feedback = nil
        waitingCount = 0
    }

    var heldCount: Int {
        held.count
    }
}

public extension Notification.Name {
    /// The notification history changed (something arrived, something was read).
    static let inItNotificationsChanged = Notification.Name("InIt.notificationsChanged")
}
