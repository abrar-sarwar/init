import Foundation
import InItCore

/// In-memory shared goals, links and gardens for previews and tests. Nothing survives the process.
public actor InMemoryCollectiveRepository: CollectiveRepository {
    private var book: CollectiveBook

    public init(book: CollectiveBook = CollectiveBook()) {
        self.book = book
    }

    public func circleGoals(in circle: CircleID) async -> [CircleGoal] {
        book.goals.filter { $0.circleID == circle }
    }

    public func save(_ goal: CircleGoal) async {
        book.save(goal)
    }

    public func shares(in circle: CircleID) async -> [CommitmentShare] {
        book.shares.filter { $0.circleID == circle }
    }

    public func shares(ownedBy user: UserID) async -> [CommitmentShare] {
        book.shares.filter { $0.ownerID == user }
    }

    public func add(_ share: CommitmentShare) async {
        book.add(share)
    }

    public func endShare(goalID: GoalID, circleGoalID: CircleGoalID, at date: Date) async {
        book.endShare(goalID: goalID, circleGoalID: circleGoalID, at: date)
    }

    public func endShares(ownedBy user: UserID, in circle: CircleID, at date: Date) async {
        book.endShares(ownedBy: user, in: circle, at: date)
    }

    public func growth(for circle: CircleID) async -> CircleGrowth {
        book.growth[circle.description] ?? CircleGrowth()
    }

    public func saveGrowth(_ growth: CircleGrowth, for circle: CircleID) async {
        book.growth[circle.description] = growth
    }

    public func seenMilestones(in circle: CircleID, by user: UserID) async -> Int? {
        book.seenMilestones[CollectiveBook.seenKey(circle, user)]
    }

    public func setSeenMilestones(_ count: Int, in circle: CircleID, by user: UserID) async {
        book.seenMilestones[CollectiveBook.seenKey(circle, user)] = count
    }
}

/// In-memory meal records and targets for previews and tests.
public actor InMemoryNutritionRepository: NutritionRepository {
    private var book: NutritionBook

    public init(book: NutritionBook = NutritionBook()) {
        self.book = book
    }

    public func entries(for user: UserID, in interval: DateInterval) async -> [NutritionEntry] {
        book.entries(for: user, in: interval)
    }

    public func save(_ entry: NutritionEntry) async throws {
        try book.save(entry)
    }

    public func delete(id: UUID, owner: UserID) async throws {
        try book.delete(id: id, owner: owner)
    }

    public func target(for user: UserID) async -> NutritionTarget? {
        book.targets[user.description]
    }

    public func setTarget(_ target: NutritionTarget?, for user: UserID) async {
        book.targets[user.description] = target
    }

    public func importHealthRecords(_ entries: [NutritionEntry], for user: UserID) async -> Int {
        book.importHealthRecords(entries, for: user)
    }

    public func isInUse(by user: UserID) async -> Bool {
        book.isInUse(by: user)
    }

    public func settings(for user: UserID) async -> NutritionSettings {
        book.settings(for: user)
    }

    public func setSettings(_ settings: NutritionSettings, for user: UserID) async {
        book.setSettings(settings, for: user)
    }

    public func savedMeals(for user: UserID) async -> [SavedMeal] {
        book.savedMeals(for: user)
    }

    public func save(_ meal: SavedMeal) async {
        book.save(meal)
    }

    public func deleteSavedMeal(id: UUID, owner: UserID) async {
        book.deleteSavedMeal(id: id, owner: owner)
    }
}

/// In-memory dashboard arrangements for previews and tests.
public actor InMemoryDashboardStore: DashboardStoring {
    private var configurations: [UserID: DashboardConfiguration]

    public init(configurations: [UserID: DashboardConfiguration] = [:]) {
        self.configurations = configurations
    }

    public func configuration(for user: UserID) async -> DashboardConfiguration? {
        configurations[user]
    }

    public func save(_ configuration: DashboardConfiguration, for user: UserID) async {
        configurations[user] = configuration
    }
}
