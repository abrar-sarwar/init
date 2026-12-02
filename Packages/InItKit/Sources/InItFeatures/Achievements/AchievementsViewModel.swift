import Foundation
import InItCore
import InItDesignSystem
import Observation

extension AchievementRarity {
    var badge: BadgeRarity {
        switch self {
        case .common: .common
        case .uncommon: .uncommon
        case .rare: .rare
        case .epic: .epic
        case .legendary: .legendary
        }
    }
}

extension AchievementVisibility {
    var title: String {
        switch self {
        case .privateOnly: "Only me"
        case .friends: "Friends"
        case .circles: "My circles"
        }
    }
}

/// A circle's own milestone (as opposed to a person's achievement inside a circle). The gallery has a
/// section ready for them; nothing produces them yet, so it shows a labelled placeholder until
/// circle achievements are defined with the circle work.
public struct CircleAchievementEntry: Identifiable, Sendable, Hashable {
    public let id: String
    public let circleName: String
    public let title: String
    public let artworkID: String
    public let rarity: AchievementRarity
    public let earnedAt: Date?
    public let progress: Int
    public let target: Int

    public init(
        id: String,
        circleName: String,
        title: String,
        artworkID: String,
        rarity: AchievementRarity,
        earnedAt: Date?,
        progress: Int,
        target: Int
    ) {
        self.id = id
        self.circleName = circleName
        self.title = title
        self.artworkID = artworkID
        self.rarity = rarity
        self.earnedAt = earnedAt
        self.progress = progress
        self.target = target
    }
}

@MainActor
@Observable
public final class AchievementsViewModel {
    public struct Row: Identifiable, Sendable, Hashable {
        public let definition: AchievementDefinition
        public let unlock: AchievementUnlock?
        public let progress: Int
        public let rewards: [String]
        public let isFeatured: Bool

        public var id: AchievementID {
            definition.id
        }

        public var isEarned: Bool {
            unlock != nil
        }

        /// 0...1, capped. Health-derived achievements show it too: it is computed here and goes nowhere.
        public var fraction: Double {
            min(1, Double(progress) / Double(max(definition.target, 1)))
        }

        public var badgeState: BadgeState {
            isEarned ? .earned : .locked(progress: fraction)
        }

        /// "37 of 100 hours": the count in the unit a person thinks in (hours, km), not the one it is stored in.
        public var progressText: String {
            let current = min(progress, definition.target)
            func scaled(_ value: Int, by divisor: Double) -> String {
                (Double(value) / divisor).formatted(.number.precision(.fractionLength(0 ... 1)))
            }
            switch definition.rule {
            case .sum(.focusMinutes):
                return "\(scaled(current, by: 60)) of \(scaled(definition.target, by: 60)) hours"
            case .sum(.distanceMeters):
                return "\(scaled(current, by: 1000)) of \(scaled(definition.target, by: 1000)) km"
            default:
                return "\(current.formatted()) of \(definition.target.formatted())"
            }
        }
    }

    public enum Filter: Hashable, Sendable, Identifiable {
        case all
        case category(AchievementCategory)

        public var id: String {
            switch self {
            case .all: "all"
            case let .category(category): category.rawValue
            }
        }

        public var title: String {
            switch self {
            case .all: "All"
            case let .category(category): category.title
            }
        }
    }

    public private(set) var rows: [Row] = []
    public private(set) var isLoaded = false
    public var filter: Filter = .all
    public private(set) var circleAchievements: [CircleAchievementEntry] = []
    private let dependencies: AppDependencies

    public init(dependencies: AppDependencies, circleAchievements: [CircleAchievementEntry] = []) {
        self.dependencies = dependencies
        self.circleAchievements = circleAchievements
    }

    public var earnedCount: Int {
        rows.filter(\.isEarned).count
    }

    public var totalCount: Int {
        rows.count
    }

    /// 0...1 for the collection ring.
    public var completion: Double {
        rows.isEmpty ? 0 : Double(earnedCount) / Double(rows.count)
    }

    public var recent: [Row] {
        rows.filter(\.isEarned).sorted { ($0.unlock?.unlockedAt ?? .distantPast) > ($1.unlock?.unlockedAt ?? .distantPast) }.prefix(8)
            .map(\.self)
    }

    public var featured: [Row] {
        rows.filter(\.isFeatured)
    }

    public var filters: [Filter] {
        [.all] + AchievementCategory.allCases.filter { category in rows.contains { $0.definition.category == category } }
            .map(Filter.category)
    }

    /// Rows for the current filter: earned first (newest first), then locked by how close they are.
    public var visibleRows: [Row] {
        let matching = rows.filter {
            switch filter {
            case .all: true
            case let .category(category): $0.definition.category == category
            }
        }
        let earned = matching.filter(\.isEarned)
            .sorted { ($0.unlock?.unlockedAt ?? .distantPast) > ($1.unlock?.unlockedAt ?? .distantPast) }
        let locked = matching.filter { !$0.isEarned }
            .sorted { $0.fraction != $1.fraction ? $0.fraction > $1.fraction : $0.definition.id.rawValue < $1.definition.id.rawValue }
        return earned + locked
    }

    public func load() async {
        // Pick up anything earned since the last visit; this only publishes events, it decides nothing here.
        await AchievementCenter(dependencies: dependencies).refresh()
        await reload()
        await AchievementEventPublisher(dependencies: dependencies).reconcile()
        await reload()
    }

    private func reload() async {
        let userID = dependencies.currentUserID
        let ledger = await dependencies.achievementLedger.ledger(for: userID)
        // The repository also holds achievements recorded by the original stats rules.
        let earned = await dependencies.achievements.earned(for: userID)
        let legacy = Dictionary(earned.map { ($0.achievementID, $0.earnedAt) }, uniquingKeysWith: min)
        let featured = Set(ledger.showcase)
        rows = AchievementCatalog.definitions.map { definition in
            var unlock = ledger.unlock(definition.id)
            if unlock == nil, let date = legacy[definition.id] {
                unlock = AchievementUnlock(
                    achievementID: definition.id, unlockedAt: date, definitionVersion: definition.version,
                    visibility: definition.defaultVisibility
                )
            }
            return Row(
                definition: definition,
                unlock: unlock,
                progress: unlock != nil ? max(ledger.progress(for: definition.id), definition.target) : ledger.progress(for: definition.id),
                rewards: dependencies.cosmetics.items.filter { $0.unlock == .achievement(definition.id) }.map(\.name),
                isFeatured: featured.contains(definition.id.rawValue)
            )
        }
        isLoaded = true
    }

    // MARK: Choices

    public func setVisibility(_ visibility: AchievementVisibility, for row: Row) async {
        let now = dependencies.dateProvider.now()
        let definition = row.definition
        await dependencies.achievementLedger.update(for: dependencies.currentUserID) { ledger in
            ledger.setVisibility(visibility, for: definition.id, definition: definition, now: now)
            return []
        }
        await reload()
        await AchievementEventPublisher(dependencies: dependencies).syncPending()
        // A piece of Milo earned from this achievement is shown to others only while it is shared: saving the
        // profile again publishes or withdraws it.
        if let profile = try? await dependencies.profiles.profile(for: dependencies.currentUserID), profile.miloAppearance != nil {
            try? await dependencies.profiles.update(profile)
        }
    }

    public func toggleFeatured(_ row: Row) async {
        guard row.isEarned else { return }
        var ids = featured.map(\.id)
        if let index = ids.firstIndex(of: row.id) {
            ids.remove(at: index)
        } else {
            ids.append(row.id)
        }
        let chosen = Array(ids.suffix(AchievementLedger.maximumShowcase))
        await dependencies.achievementLedger.update(for: dependencies.currentUserID) { ledger in
            ledger.setShowcase(chosen)
            return []
        }
        await reload()
    }

    /// What a share sheet says. Titles and descriptions only: never a count, a place or a health value.
    public func shareText(for row: Row) -> String {
        "I earned \u{201C}\(row.definition.title)\u{201D} in InIt. \(row.definition.detail)"
    }
}
