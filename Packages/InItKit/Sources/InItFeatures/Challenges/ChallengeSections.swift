import InItCore
import InItDesignSystem
import Observation
import SwiftUI

/// A titled list of challenges that loads itself. Used on Today, Explore and circle screens; rows
/// push `ChallengeID`, which each of those navigation stacks knows how to open.
@MainActor
public struct ChallengeListSection: View {
    public enum Source: Sendable, Hashable {
        case joined
        case discoverable
        case circle(CircleID)
    }

    private let title: String
    private let subtitle: String?
    private let source: Source
    private let dependencies: AppDependencies
    private let emptyMessage: String?
    private let reloadToken: Int
    @State private var summaries: [ChallengeService.Summary]?
    @Environment(\.colors) private var colors

    public init(
        _ title: String,
        subtitle: String? = nil,
        source: Source,
        dependencies: AppDependencies,
        emptyMessage: String? = nil,
        reloadToken: Int = 0
    ) {
        self.title = title
        self.subtitle = subtitle
        self.source = source
        self.dependencies = dependencies
        self.emptyMessage = emptyMessage
        self.reloadToken = reloadToken
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            if let summaries, !summaries.isEmpty || emptyMessage != nil {
                SectionHeader(title, subtitle: subtitle)
                if summaries.isEmpty, let emptyMessage {
                    Text(emptyMessage).font(Typography.footnote).foregroundStyle(colors.textSecondary)
                }
                ForEach(summaries) { summary in
                    NavigationLink(value: summary.challenge.id) {
                        ChallengeCard(summary, now: dependencies.dateProvider.now())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("challenge.row.\(summary.challenge.title)")
                }
            }
        }
        .task(id: reloadToken) { await load() }
    }

    private func load() async {
        let now = dependencies.dateProvider.now()
        let challenges: [Challenge] = switch source {
        case .joined:
            await dependencies.challenges.challenges(joinedBy: dependencies.currentUserID).filter { !$0.hasEnded(now) }
        case .discoverable:
            // Sponsored campaigns have their own clearly labelled section.
            await dependencies.challenges.discoverableChallenges().filter { !$0.hasEnded(now) && $0.campaignID == nil }
        case let .circle(id):
            await dependencies.challenges.challenges(in: id)
        }
        summaries = await ChallengeService(dependencies: dependencies).summaries(challenges)
    }
}

// MARK: - Circle leaderboards

@MainActor
@Observable
public final class CircleLeaderboardViewModel {
    public enum Period: String, CaseIterable, Identifiable, Sendable {
        case week
        case month
        public var id: String {
            rawValue
        }

        public var title: String {
            self == .week ? "This week" : "This month"
        }
    }

    public struct Board: Sendable {
        public let rows: [LeaderboardSnapshot.Row]
        public let changes: [UserID: Int]
        public let history: [LeaderboardSnapshot]
    }

    public var period: Period = .week
    public private(set) var boards: [Period: Board] = [:]
    public private(set) var profiles: [UserID: UserProfile] = [:]
    public private(set) var isLoaded = false
    public let circle: InItCore.Circle
    private let dependencies: AppDependencies

    public init(circle: InItCore.Circle, dependencies: AppDependencies) {
        self.circle = circle
        self.dependencies = dependencies
    }

    public var board: Board? {
        boards[period]
    }

    public var isAvailable: Bool {
        LeaderboardEngine.isActive(for: circle)
    }

    public func isCurrentUser(_ id: UserID) -> Bool {
        id == dependencies.currentUserID
    }

    public var ownRow: LeaderboardSnapshot.Row? {
        board?.rows.first { $0.userID == dependencies.currentUserID }
    }

    public func load() async {
        defer { isLoaded = true }
        guard isAvailable, let manager = dependencies.circleManager,
              await manager.membership(of: dependencies.currentUserID, in: circle.id).isMember else { return }
        let calendar = dependencies.engine.calendar
        let now = dependencies.dateProvider.now()
        let ids = await manager.members(of: circle.id)
        profiles = await Dictionary(
            ((try? dependencies.profiles.profiles(for: ids)) ?? []).map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        // Someone blocked in either direction stays on the board as an unnamed member with the
        // default Milo: their score still counts, their name and look are not shown.
        for id in await dependencies.blocks.hidden(from: dependencies.currentUserID) where id != dependencies.currentUserID {
            profiles[id] = nil
        }
        var members: [(userID: UserID, goals: [Goal], entries: [ProgressEntry])] = []
        for id in ids {
            // Only what the member chose to share with this circle is ever counted.
            let goals = await ((try? dependencies.goals.goals(ownedBy: id)) ?? [])
                .filter { $0.visibility != .private && $0.sharedWith.contains(circle.id) }
            var entries: [ProgressEntry] = []
            for goal in goals {
                entries += await ((try? dependencies.goals.entries(for: goal.id)) ?? []).filter(\.isShareable)
            }
            members.append((id, goals, entries))
        }
        let engine = ChallengeEngine(calendar: calendar)
        for period in Period.allCases {
            let component: Calendar.Component = period == .week ? .weekOfYear : .month
            guard let current = calendar.dateInterval(of: component, for: now) else { continue }
            func scope(_ start: Date) -> LeaderboardScope {
                period == .week ? .circleWeek(circle.id, start: start) : .circleMonth(circle.id, start: start)
            }
            // The period that just ended is final; store it once so history survives goal changes.
            if let previous = calendar.dateInterval(of: component, for: current.start.addingTimeInterval(-1)) {
                let rows = engine.circleRanking(members: members, period: previous, now: now)
                if !rows.isEmpty {
                    await dependencies.challenges.save(LeaderboardSnapshot(
                        scope: scope(previous.start),
                        day: previous.start,
                        rows: rows,
                        isFinal: true
                    ))
                }
            }
            let rows = engine.circleRanking(members: members, period: current, now: now)
            let today = calendar.startOfDay(for: now)
            let snapshot = LeaderboardSnapshot(scope: scope(current.start), day: today, rows: rows, isFinal: false)
            let earlier = await dependencies.challenges.snapshots(for: scope(current.start)).last { $0.day < today }
            if !rows.isEmpty {
                await dependencies.challenges.save(snapshot)
            }
            var history: [LeaderboardSnapshot] = []
            var cursor = current.start
            for _ in 0 ..< 6 {
                guard let past = calendar.dateInterval(of: component, for: cursor.addingTimeInterval(-1)) else { break }
                if let final = await dependencies.challenges.snapshots(for: scope(past.start)).last(where: \.isFinal) {
                    history.append(final)
                }
                cursor = past.start
            }
            boards[period] = Board(rows: rows, changes: snapshot.changes(since: earlier), history: history)
        }
    }
}

/// Weekly and monthly circle rankings with past results. Opt-in per circle, never for sensitive circles.
@MainActor
public struct CircleLeaderboardView: View {
    @State private var viewModel: CircleLeaderboardViewModel
    @Environment(\.colors) private var colors
    @Environment(\.dismiss) private var dismiss

    public init(viewModel: CircleLeaderboardViewModel) {
        _viewModel = State(initialValue: viewModel)
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.lg) {
                    if !viewModel.isAvailable {
                        NoticeBanner(
                            "This circle doesn't rank its members. That's a choice its admins made, and it's never offered for sensitive goals.",
                            kind: .info
                        )
                    } else {
                        Picker("Period", selection: $viewModel.period) {
                            ForEach(CircleLeaderboardViewModel.Period.allCases) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .accessibilityIdentifier("leaderboard.period")
                        if let own = viewModel.ownRow {
                            Card(padding: Spacing.md, tinted: true) {
                                HStack {
                                    Text("You're #\(own.rank)").font(Typography.headline)
                                    Spacer()
                                    Text("\(Int((own.score * 100).rounded()))% of your commitments").font(Typography.footnote)
                                        .foregroundStyle(colors.textSecondary)
                                }
                            }
                            .accessibilityIdentifier("leaderboard.own")
                        }
                        if let board = viewModel.board {
                            if board.rows.isEmpty, viewModel.isLoaded {
                                EmptyState(
                                    .garden,
                                    title: "Nothing to rank yet",
                                    message: "Members appear once they share a goal with this circle and a commitment period has gone by."
                                )
                            }
                            ForEach(board.rows, id: \.userID) { row in
                                rowView(row, change: board.changes[row.userID])
                            }
                            if !board.history.isEmpty {
                                SectionHeader("Past results")
                                ForEach(board.history) { snapshot in
                                    Card(padding: Spacing.md) {
                                        VStack(alignment: .leading, spacing: Spacing.xs) {
                                            Text(viewModel.period == .week
                                                ? "Week of \(snapshot.day.formatted(date: .abbreviated, time: .omitted))"
                                                : snapshot.day.formatted(.dateTime.month(.wide).year()))
                                                .font(Typography.bodyEmphasis)
                                            ForEach(snapshot.rows.prefix(3), id: \.userID) { row in
                                                Text("\(row.rank). \(name(row.userID)) · \(Int((row.score * 100).rounded()))%")
                                                    .font(Typography.footnote).foregroundStyle(colors.textSecondary)
                                            }
                                        }
                                    }
                                }
                            }
                        }
                        Text(
                            "Scores are completed commitments divided by planned commitments, for goals shared with this circle. One rest day a week never counts against anyone, equal scores share a rank, and doing extra never scores above 100%."
                        )
                        .font(Typography.caption).foregroundStyle(colors.textTertiary)
                    }
                }
                .padding(.horizontal, Spacing.screenMargin)
                .padding(.vertical, Spacing.lg)
            }
            .background(colors.background)
            .navigationTitle("Leaderboard")
            .inlineTitle()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.accessibilityIdentifier("leaderboard.done") }
            }
        }
        .task { await viewModel.load() }
    }

    private func name(_ id: UserID) -> String {
        viewModel.isCurrentUser(id) ? "You" : (viewModel.profiles[id]?.displayName ?? "Member")
    }

    private func rowView(_ row: LeaderboardSnapshot.Row, change: Int?) -> some View {
        Card(padding: Spacing.md, tinted: viewModel.isCurrentUser(row.userID)) {
            HStack(spacing: Spacing.md) {
                Text("\(row.rank)").font(Typography.numeralSmall).foregroundStyle(colors.textSecondary).frame(width: 28)
                MemberMilo(profile: viewModel.profiles[row.userID], size: Size.miloRow, state: row.rank == 1 ? .proud : .happy)
                Text(name(row.userID)).font(Typography.body).lineLimit(1)
                Spacer(minLength: 0)
                if let change, change != 0 {
                    Image(systemName: change > 0 ? "arrow.up" : "arrow.down").font(Typography.label)
                        .foregroundStyle(change > 0 ? colors.success : colors.textTertiary)
                        .accessibilityLabel(change > 0 ? "Moved up \(change)" : "Moved down \(-change)")
                }
                Text("\(Int((row.score * 100).rounded()))%").font(Typography.bodyEmphasis).foregroundStyle(colors.accentStrong)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
