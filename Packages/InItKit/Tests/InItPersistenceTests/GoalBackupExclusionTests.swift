import Foundation
import InItCore
import InItPersistence
import Testing

@Suite("Health entries are kept out of backups")
struct GoalBackupExclusionTests {
    private let owner = UserID()
    private let now = Date(timeIntervalSince1970: 1_796_288_400)

    private func goal() -> Goal {
        Goal(
            ownerID: owner, title: "Steps", category: .fitness,
            target: GoalTarget(metric: .count(unitLabel: "steps"), value: 100, cadence: .daily), createdAt: now
        )
    }

    private func isExcluded(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup) ?? false
    }

    @Test("HealthKit entries live in an excluded file and the goals file holds none")
    func split() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "goal-backup-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let repo = LocalGoalRepository(store: LocalStore(directory: folder))
        let goal = goal()
        try await repo.save(goal)
        let manual = ProgressEntry(goalID: goal.id, value: 5, recordedAt: now, source: .manual)
        let health = ProgressEntry(goalID: goal.id, value: 900, recordedAt: now, source: .healthKit)
        try await repo.record(manual)
        try await repo.record(health)

        let goalsFile = folder.appending(path: "goals.json")
        let healthFile = folder.appending(path: "\(LocalGoalRepository.healthKey).json")
        #expect(isExcluded(healthFile))
        let goalsText = try String(contentsOf: goalsFile, encoding: .utf8)
        #expect(!goalsText.contains(health.id.description) && goalsText.contains(manual.id.description))

        // A new repository over the same folder sees both.
        let again = LocalGoalRepository(store: LocalStore(directory: folder))
        #expect(try await again.entries(for: goal.id).count == 2)
    }

    @Test("An older goals file that holds HealthKit entries is migrated on first read")
    func migration() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "goal-migrate-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let goal = goal()
        let health = ProgressEntry(goalID: goal.id, value: 900, recordedAt: now, source: .healthKit)
        struct Old: Codable {
            var goals: [Goal]
            var entries: [ProgressEntry]
        }
        let seedStore = LocalStore(directory: folder)
        await seedStore.save(Old(goals: [goal], entries: [health]), key: "goals")

        let repo = LocalGoalRepository(store: LocalStore(directory: folder))
        #expect(try await repo.entries(for: goal.id).map(\.id) == [health.id], "nothing is lost")
        let goalsText = try String(contentsOf: folder.appending(path: "goals.json"), encoding: .utf8)
        #expect(!goalsText.contains(health.id.description), "the backed-up file no longer holds it")
        #expect(isExcluded(folder.appending(path: "\(LocalGoalRepository.healthKey).json")))
    }
}
