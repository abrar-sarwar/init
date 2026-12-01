import Foundation
import InItCore
import InItDesignSystem
import InItFixtures
import Observation
#if canImport(UIKit)
    import UIKit
#endif

/// What the Wrapped screens need beyond the repositories: the person's preferences and the
/// "your week is ready" scheduler. Preferences are device-local by design (ADR 0019).
public struct WrappedServices: Sendable {
    public var preferences: any WrappedPreferencesStoring
    /// `nil` where local notifications can't be delivered.
    public var readyScheduler: (any WrappedReadyScheduling)?

    public init(
        preferences: any WrappedPreferencesStoring = InMemoryWrappedPreferencesStore(),
        readyScheduler: (any WrappedReadyScheduling)? = nil
    ) {
        self.preferences = preferences
        self.readyScheduler = readyScheduler
    }
}

/// Reads what a Wrapped is counted from, once, and turns it into reports as the period changes.
/// Also owns the share flow: which stats are selected, and the gate that keeps the card from being
/// rendered before the person has seen it.
@MainActor
@Observable
public final class WrappedViewModel {
    public enum Subject: Hashable, Identifiable, Sendable {
        case personal
        case circle(CircleID, name: String)

        public var id: String {
            switch self {
            case .personal: "me"
            case let .circle(id, _): id.description
            }
        }

        public var title: String {
            switch self {
            case .personal: "Me"
            case let .circle(_, name): name
            }
        }
    }

    /// Everything read from the device and the repositories. Held so changing the period rebuilds
    /// reports without reading again.
    struct Source {
        struct Member {
            let id: UserID
            let isHidden: Bool
            let shares: Bool
            let completions: [Date]
        }

        struct Circle {
            let id: CircleID
            let name: String
            let podStyleID: String?
            let themeID: String?
            let members: [Member]
            let commitments: [GroupCommitment]
            let activity: [CircleActivityEvent]
        }

        var personal = WrappedInput()
        var circles: [Circle] = []
    }

    public private(set) var loadState: LoadState<Bool> = .idle
    public private(set) var subjects: [Subject] = [.personal]
    public private(set) var subject: Subject = .personal
    public private(set) var kind: WrappedPeriodKind = .week
    /// 0 is the period in progress, -1 the one before it.
    public private(set) var offset = -1
    public private(set) var report: WrappedReport?
    public private(set) var circleReport: CircleWrappedReport?
    public private(set) var appearance: MiloAppearance = .default
    public private(set) var preferences: WrappedPreferences = .standard
    public private(set) var selection = ShareSelection(stats: [])
    public private(set) var gate = ShareGate()
    /// Set when the person has just switched a notification on and the system said no.
    public private(set) var notificationsDenied = false

    private var source = Source()
    private var kindWasChosen = false
    private let dependencies: AppDependencies

    /// - Parameter kind: the period to open on. `nil` opens on the one the person looked at last.
    public init(dependencies: AppDependencies, subject: Subject = .personal, kind: WrappedPeriodKind? = nil) {
        self.dependencies = dependencies
        self.subject = subject
        if let kind {
            self.kind = kind
            kindWasChosen = true
        }
    }

    private var calendar: Calendar {
        dependencies.engine.calendar
    }

    private var now: Date {
        dependencies.dateProvider.now()
    }

    public var period: WrappedPeriod? {
        WrappedPeriod.relative(offset, kind: kind, to: now, calendar: calendar)
    }

    public var miloStyle: MiloStyle {
        MiloStyle(appearance)
    }

    /// The stats on screen: the person's, or the circle's.
    public var stats: [WrappedStat] {
        switch subject {
        case .personal: report?.stats ?? []
        case .circle: circleReport?.stats ?? []
        }
    }

    public var isQuiet: Bool {
        switch subject {
        case .personal: report?.isQuiet ?? true
        case .circle: circleReport?.isQuiet ?? true
        }
    }

    // MARK: Choosing what to look at

    public func setKind(_ newKind: WrappedPeriodKind, persist: Bool = true) {
        guard newKind != kind else { return }
        kind = newKind
        rebuild()
        if persist {
            preferences.lastPeriodKind = newKind
            savePreferencesInBackground()
        }
    }

    public func setOffset(_ newOffset: Int) {
        guard newOffset != offset else { return }
        offset = newOffset
        rebuild()
    }

    public func setSubject(_ newSubject: Subject) {
        guard newSubject != subject else { return }
        subject = newSubject
        rebuild()
    }

    // MARK: Loading

    public func load() async {
        loadState = .loading
        let me = dependencies.currentUserID
        preferences = await dependencies.wrapped.preferences.preferences(for: me)
        if !kindWasChosen {
            kindWasChosen = true
            kind = preferences.lastPeriodKind
        }
        let goals: [Goal]
        do {
            goals = try await dependencies.goals.goals(ownedBy: me)
        } catch {
            loadState = .failed(message: "Couldn't read your commitments. Try again in a moment.")
            return
        }
        var entries: [GoalID: [ProgressEntry]] = [:]
        for goal in goals {
            entries[goal.id] = await (try? dependencies.goals.entries(for: goal.id)) ?? []
        }
        if let profile = try? await dependencies.profiles.profile(for: me) {
            appearance = dependencies.cosmetics.portable(profile.miloAppearance)
        }
        let ledger = await dependencies.achievementLedger.ledger(for: me)
        let rewards = await dependencies.rewards.account(for: me)
        let groupCommitments = await (try? dependencies.groupCommitments.commitments(viewer: me, circleID: nil)) ?? []
        var meals: [Date] = []
        if await dependencies.nutrition.isInUse(by: me) {
            let window = DateInterval(start: now.addingTimeInterval(-400 * 86_400), end: now)
            meals = await dependencies.nutrition.entries(for: me, in: window).map(\.consumedAt)
        }
        var next = Source()
        next.personal = WrappedInput(
            goals: goals, entries: entries, events: ledger.events, unlocks: ledger.unlockList,
            rewardMilestones: rewards.milestones, outfitsEarned: rewards.entitlements,
            groupCommitments: groupCommitments, mealsLogged: meals
        )
        let circles = await (try? dependencies.circles.circles(containing: me)) ?? []
        for circle in circles {
            await next.circles.append(circleSource(circle, commitments: groupCommitments))
        }
        source = next
        subjects = [.personal] + circles.map { .circle($0.id, name: $0.name) }
        subject = subjects.first { $0.id == subject.id } ?? .personal
        rebuild()
        loadState = .loaded(true)
    }

    /// A circle's side of the numbers: when members met commitments they chose to share with it
    /// (never Health-fed or personal-only ones), with blocked people marked so they are left out.
    private func circleSource(_ circle: InItCore.Circle, commitments: [GroupCommitment]) async -> Source.Circle {
        let hidden = await dependencies.blocks.hidden(from: dependencies.currentUserID)
        let ids = await dependencies.circleManager?.members(of: circle.id) ?? []
        var members: [Source.Member] = []
        for id in ids {
            let shared = await ((try? dependencies.goals.goals(ownedBy: id)) ?? [])
                .filter { CollectivePolicy.showsTitle(of: $0, in: circle.id) && SharingPolicy.mayContribute($0, to: .sharedTotal) }
            var dates: [Date] = []
            for goal in shared {
                let entries = await ((try? dependencies.goals.entries(for: goal.id)) ?? []).filter(\.isShareable)
                dates += dependencies.engine.commitments.completions(for: goal, entries: entries, asOf: now).map(\.completedAt)
            }
            members.append(Source.Member(id: id, isHidden: hidden.contains(id), shares: !shared.isEmpty, completions: dates))
        }
        let feed = await (try? dependencies.circleActivity.feed(circleID: circle.id, viewer: dependencies.currentUserID, limit: 500)) ?? []
        return Source.Circle(
            id: circle.id, name: circle.name, podStyleID: circle.podStyleID, themeID: circle.themeID, members: members,
            commitments: commitments.filter { $0.circleID == circle.id }, activity: feed.map(\.event)
        )
    }

    // MARK: Building

    private func rebuild() {
        guard let period else { return }
        gate.reset()
        let builder = WrappedBuilder(engine: dependencies.engine)
        report = builder.report(for: period, input: source.personal, now: now)
        if case let .circle(id, _) = subject, let circle = source.circles.first(where: { $0.id == id }) {
            let members = circle.members.map {
                CircleWrappedMember(
                    userID: $0.id, isHidden: $0.isHidden, sharesWithCircle: $0.shares,
                    completions: $0.completions.filter(period.contains).count
                )
            }
            let input = CircleWrappedInput(
                circleName: circle.name, members: members, groupCommitments: circle.commitments, activity: circle.activity
            )
            circleReport = CircleWrappedBuilder.report(for: period, input: input, calendar: calendar, now: now)
        } else {
            circleReport = nil
        }
        selection = ShareSelection(stats: stats, preferences: preferences)
    }

    // MARK: Sharing

    public func setIncluded(_ id: String, _ included: Bool) {
        selection.set(id, included: included)
    }

    /// The preview is on screen. Only after this can a card be rendered.
    public func previewShown() {
        gate.markPreviewShown()
    }

    /// What the card says: exactly the stats the person has left on, and nothing else.
    public var cardContent: WrappedCardContent? {
        let chosen = selection.included(from: stats)
        var cardStats: [WrappedCardContent.Stat] = []
        var badges: [WrappedCardContent.Badge] = []
        for stat in chosen {
            if stat.namesCommitments {
                cardStats += stat.items.map { WrappedCardContent.Stat(
                    id: $0.id,
                    value: $0.title,
                    label: "most consistent",
                    symbolName: stat.symbolName
                ) }
            } else {
                cardStats.append(WrappedCardContent.Stat(id: stat.id, value: stat.value, label: stat.label, symbolName: stat.symbolName))
            }
            badges += stat.items.compactMap { item in
                guard let artwork = item.artworkID, let rarity = item.rarity else { return nil }
                return WrappedCardContent.Badge(
                    id: item.id, title: item.title, artworkID: artwork, rarity: BadgeRarity(rawValue: rarity.rawValue) ?? .common
                )
            }
        }
        let isQuiet = cardStats.isEmpty && badges.isEmpty
        switch subject {
        case .personal:
            guard let report else { return nil }
            return WrappedCardContent(
                layout: layout, periodLabel: report.periodLabel,
                headline: isQuiet && !report.isQuiet ? "Here's my \(kind.rawValue)." : report.headline,
                subhead: report.subhead, stats: cardStats, badges: badges, style: miloStyle, isQuiet: isQuiet
            )
        case let .circle(id, _):
            guard let circleReport, let circle = source.circles.first(where: { $0.id == id }) else { return nil }
            let known = circle.members.filter { !$0.isHidden }.count
            return WrappedCardContent(
                layout: .circle, periodLabel: circleReport.periodLabel, headline: circleReport.headline, subhead: circleReport.subhead,
                stats: cardStats, badges: badges, style: miloStyle, pod: PodStyle.resolve(id: circle.podStyleID, themeID: circle.themeID),
                others: max(
                    0,
                    known - 1
                ), isQuiet: isQuiet
            )
        }
    }

    private var layout: WrappedCardContent.Layout {
        switch kind {
        case .week: .weekly
        case .month: .monthly
        case .year: .yearly
        }
    }

    #if canImport(UIKit)
        /// The card as an image. `nil` until the preview has been shown: nothing is rendered, and so
        /// nothing can be shared, before the person has seen what it will say.
        public func exportImage(shape: ShareCardShape, palette: Palette) -> UIImage? {
            guard gate.canExport, let content = cardContent else { return nil }
            return WrappedShareCard.render(content: content, shape: shape, palette: palette)
        }
    #endif

    // MARK: Preferences

    public func setCategory(_ category: WrappedCategory, enabled: Bool) {
        if enabled {
            preferences.enabledCategories.insert(category)
        } else {
            preferences.enabledCategories.remove(category)
        }
        savePreferencesInBackground()
    }

    public func setIncludesNames(_ on: Bool) {
        preferences.includesCommitmentNames = on
        savePreferencesInBackground()
    }

    public func setReadyNotification(_ kind: WrappedPeriodKind, enabled: Bool) async {
        notificationsDenied = false
        switch kind {
        case .week: preferences.weeklyReadyNotification = enabled
        case .month: preferences.monthlyReadyNotification = enabled
        case .year: return
        }
        if enabled, let scheduler = dependencies.wrapped.readyScheduler {
            // Asked for only now, because the person just switched this on.
            if await scheduler.authorization() == .notDetermined {
                _ = await scheduler.requestAuthorization()
            }
            if await scheduler.authorization() == .denied {
                notificationsDenied = true
            }
        }
        await dependencies.wrapped.preferences.save(preferences, for: dependencies.currentUserID)
        await dependencies.wrapped.readyScheduler?.apply(
            WrappedReadyPlanner.requests(for: preferences, calendar: calendar), for: dependencies.currentUserID
        )
    }

    /// Re-applies the saved schedule, e.g. after sign-in, so the notifications match the preferences.
    public func restoreReadyNotifications() async {
        let me = dependencies.currentUserID
        let saved = await dependencies.wrapped.preferences.preferences(for: me)
        await dependencies.wrapped.readyScheduler?.apply(WrappedReadyPlanner.requests(for: saved, calendar: calendar), for: me)
    }

    private func savePreferencesInBackground() {
        let value = preferences, user = dependencies.currentUserID, store = dependencies.wrapped.preferences
        Task { await store.save(value, for: user) }
        selection = ShareSelection(stats: stats, preferences: value)
    }
}
