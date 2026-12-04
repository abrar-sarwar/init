import Foundation
import InItCore
import Testing
@testable import InItSupabase

@Suite("Goal backup rows round-trip exactly and never carry Health readings")
struct GoalBackupEncodingTests {
    private let owner = UserID()
    private let now = Date(timeIntervalSince1970: 1_796_288_400.123456)

    private func goal() -> Goal {
        Goal(
            ownerID: owner, title: "Gym", category: .fitness,
            target: GoalTarget(metric: .count(unitLabel: "sessions"), value: 3, cadence: .weekly), createdAt: now
        )
    }

    @Test("goals and manual check-ins come back identical; tombstones come back as deletions")
    func roundTrip() throws {
        let g = goal()
        let manual = ProgressEntry(goalID: g.id, value: 1, recordedAt: now, source: .manual, note: "leg day \"healthKit\"")
        let gone = GoalID()
        let goneEntry = ProgressEntryID()
        let goalRows = try SupabaseGoalBackup.goalRows(owner: owner, goals: [g], deleted: [gone])
        let entryRows = try SupabaseGoalBackup.entryRows(owner: owner, entries: [manual], deleted: [goneEntry: g.id])
        let snapshot = SupabaseGoalBackup.snapshot(goalRows: goalRows, entryRows: entryRows, owner: owner)
        #expect(snapshot.goals == [g])
        #expect(snapshot.entries == [manual])
        #expect(snapshot.deletedGoalIDs == [gone])
        #expect(snapshot.deletedEntryIDs == [goneEntry])
    }

    @Test("a HealthKit reading is dropped before it becomes a row")
    func healthFiltered() throws {
        let g = goal()
        let health = ProgressEntry(goalID: g.id, value: 9000, recordedAt: now, source: .healthKit)
        let rows = try SupabaseGoalBackup.entryRows(owner: owner, entries: [health], deleted: [:])
        #expect(rows.isEmpty)
    }

    @Test("the encoded source is the shape the 0041 check constraint looks for")
    func sourceShape() throws {
        let g = goal()
        let health = ProgressEntry(goalID: g.id, value: 1, recordedAt: now, source: .healthKit)
        let json = try JSONSerialization.jsonObject(with: SupabaseGoalBackup.encoder().encode(health)) as? [String: Any]
        let source = try #require(json?["source"] as? [String: Any])
        #expect(source.keys.contains("healthKit"))
    }

    @Test("rows for another owner are ignored")
    func otherOwner() throws {
        let g = goal()
        let rows = try SupabaseGoalBackup.goalRows(owner: owner, goals: [g], deleted: [])
        #expect(SupabaseGoalBackup.snapshot(goalRows: rows, entryRows: [], owner: UserID()).goals.isEmpty)
    }
}
