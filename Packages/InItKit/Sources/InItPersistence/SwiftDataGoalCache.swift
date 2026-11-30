// SwiftData-backed cache.
//
// SwiftData's `@Model` / `@ModelActor` macros require the macro plugin that ships with Xcode, so
// this file is compiled for iOS (the shipping platform) only. Plain `swift build` on macOS uses
// `InMemoryGoalCache`. The storage shape is intentionally simple: each goal is stored as encoded
// JSON alongside a few indexed columns, so the domain model can evolve without migrations.
#if os(iOS) && canImport(SwiftData)
    import Foundation
    import InItCore
    import SwiftData

    @Model
    public final class CachedGoalRecord {
        @Attribute(.unique) public var id: UUID
        public var ownerID: UUID
        public var payload: Data
        public var updatedAt: Date

        public init(id: UUID, ownerID: UUID, payload: Data, updatedAt: Date) {
            self.id = id
            self.ownerID = ownerID
            self.payload = payload
            self.updatedAt = updatedAt
        }
    }

    public enum PersistenceContainer {
        public static let schema = Schema([CachedGoalRecord.self])

        /// - Parameter inMemory: `true` for tests and previews.
        public static func make(inMemory: Bool = false) throws -> ModelContainer {
            let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: inMemory)
            return try ModelContainer(for: schema, configurations: [configuration])
        }
    }

    @ModelActor
    public actor SwiftDataGoalCache: GoalCache {
        public func cachedGoals(ownedBy userID: UserID) async throws -> [Goal] {
            let owner = userID.rawValue
            let descriptor = FetchDescriptor<CachedGoalRecord>(
                predicate: #Predicate { $0.ownerID == owner },
                sortBy: [SortDescriptor(\.updatedAt)]
            )
            let decoder = JSONDecoder()
            return try modelContext.fetch(descriptor).map { try decoder.decode(Goal.self, from: $0.payload) }
        }

        public func store(_ goals: [Goal]) async throws {
            let encoder = JSONEncoder()
            let now = Date()
            for goal in goals {
                let payload = try encoder.encode(goal)
                let id = goal.id.rawValue
                let existing = try modelContext.fetch(FetchDescriptor<CachedGoalRecord>(predicate: #Predicate { $0.id == id })).first
                if let existing {
                    existing.payload = payload
                    existing.updatedAt = now
                } else {
                    modelContext.insert(CachedGoalRecord(id: id, ownerID: goal.ownerID.rawValue, payload: payload, updatedAt: now))
                }
            }
            try modelContext.save()
        }

        public func removeAll() async throws {
            try modelContext.delete(model: CachedGoalRecord.self)
            try modelContext.save()
        }
    }
#endif
