import Foundation
import Testing
@testable import InItCore

/// What may travel from a member's device to the server for an automatic group contribution: one day, one
/// number (or a tick), one flag. Nothing that identifies a reading, a device or a moment.
@Suite("Group contribution privacy")
struct GroupContributionPrivacyTests {
    typealias K = ContributionTestKit

    private var packageRoot: URL {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 3 {
            url.deleteLastPathComponent()
        }
        return url
    }

    private func sources(_ folder: String) throws -> [(name: String, text: String)] {
        let directory = packageRoot.appendingPathComponent("Sources/\(folder)")
        let urls = try #require(FileManager.default.enumerator(at: directory, includingPropertiesForKeys: nil))
        return try urls.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
            .map { try ($0.lastPathComponent, String(contentsOf: $0, encoding: .utf8)) }
    }

    @Test("The server function takes exactly a commitment, a day, a number and a flag")
    func rpcSignature() throws {
        let migrations = packageRoot.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("supabase/migrations")
        let names = try FileManager.default.contentsOfDirectory(atPath: migrations.path).filter { $0.hasSuffix(".sql") }.sorted()
        // The latest migration that defines the function is the one in force.
        var signature: String?
        for name in names {
            let sql = try String(contentsOf: migrations.appendingPathComponent(name), encoding: .utf8)
            let regex = try Regex("create (?:or replace )?function public\\.record_commitment_contribution\\(([^)]*)\\)")
            if let match = sql.firstMatch(of: regex), let text = match.output[1].substring {
                signature = text.split(separator: ",").map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
                    .joined(separator: ",")
            }
        }
        #expect(signature == "challenge_ref uuid,for_day date,day_value numeric,day_completed boolean")
    }

    @Test("Every contribution field is a day, a number or a flag; the outbox adds only retry bookkeeping")
    func fieldTypes() {
        func fields(_ value: some Any) -> [String: String] {
            Dictionary(Mirror(reflecting: value).children.compactMap { child in
                child.label.map { ($0, String(describing: type(of: child.value))) }
            }, uniquingKeysWith: { first, _ in first })
        }
        #expect(fields(PlannedContributionDay(day: K.day(2026, 12, 1), value: 1, completed: true))
            == ["day": "LocalDay", "value": "Double", "completed": "Bool"])
        #expect(fields(AcknowledgedContributionDay(value: 1, completed: true)) == ["value": "Double", "completed": "Bool"])
        #expect(fields(GroupContributionOutbox.Entry()) == [
            "acknowledged": "Dictionary<String, AcknowledgedContributionDay>", "suspendedFingerprint": "Optional<String>",
            "failureCount": "Int", "retryAfter": "Optional<Date>",
        ])
        // The only fields the repository turns into the request: no source, no event, no instant.
        let contribution = CommitmentContribution(
            commitmentID: GroupCommitmentID(), userID: K.user, day: K.day(2026, 12, 1), value: 1, completed: true, recordedAt: K.now
        )
        #expect(Set(fields(contribution).keys) == ["commitmentID", "userID", "day", "value", "completed", "recordedAt"])
    }

    @Test("A planned day encodes to a day, a number and a flag, and nothing else")
    func planJSON() throws {
        let data = try JSONEncoder().encode(PlannedContributionDay(day: K.day(2026, 12, 1), value: 42.5, completed: true))
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(Set(object.keys) == ["day", "value", "completed"])
        #expect(object["day"] as? String == "2026-12-01")
    }

    @Test("A distinctive reading leaves no id, key, source name or time of day in anything that could be sent")
    func noLeak() throws {
        let c = try K.commitment(source: .healthWorkouts, unit: "workouts", daily: 1)
        let secretID = UUID()
        let owner = UserID()
        let workoutAt = K.instant(2026, 12, 1, 7, 43)
        var event = K.workout("SECRET-WORKOUT-ID-9f3a", at: workoutAt)
        event = TrackingEvent(
            id: secretID, sourceID: event.sourceID, dedupKey: event.dedupKey, measurement: 1, unit: .count, timestamp: workoutAt,
            periodStart: workoutAt.addingTimeInterval(-1800), periodEnd: workoutAt, evidence: .deviceCorroborated, healthOwnerID: owner
        )
        let plan = GroupContributionPlanner.plan(K.input(c, source: .healthWorkouts, events: [event]))
        #expect(plan.days.count == 1)
        let contributions = plan.days.map { $0.contribution(commitmentID: c.id, userID: K.user, recordedAt: K.now) }
        let encoder = JSONEncoder()
        var outbox = GroupContributionOutbox()
        var entry = GroupContributionOutbox.Entry()
        for day in plan.days {
            entry.acknowledged[day.day.key] = AcknowledgedContributionDay(value: day.value, completed: day.completed)
        }
        outbox.setEntry(entry, for: c.id)
        let text = try [
            String(decoding: encoder.encode(plan.days), as: UTF8.self),
            String(decoding: encoder.encode(outbox), as: UTF8.self),
            contributions.map(\.idempotencyKey).joined(separator: ","),
        ].joined()
        for forbidden in [
            secretID.uuidString, owner.description, "SECRET-WORKOUT-ID-9f3a", "healthkit", "workouts", "07:43", "T07",
            String(Int(workoutAt.timeIntervalSince1970)),
        ] {
            #expect(!text.contains(forbidden), "\(forbidden) leaked")
        }
    }

    @Test("Nothing in the Supabase layer mentions the planner, links, outbox or readings")
    func supabaseLayerIsBlind() throws {
        let files = try sources("InItSupabase")
        #expect(!files.isEmpty)
        let forbidden = [
            "TrackingEvent", "TrackingStore", "TrackingBatch", "HealthKit", "GroupContributionPlanner", "GroupContributionOutbox",
            "GroupCommitmentTrackingLink", "ContributionZoneEra", "PlannedContributionDay", "AcknowledgedContributionDay",
            "healthOwnerID", "dedupKey", "dedupIdentity",
        ]
        for file in files {
            for word in forbidden {
                #expect(!file.text.contains(word), "\(file.name) mentions \(word)")
            }
        }
    }

    @Test("The planning code in InItCore imports Foundation only and never mentions Health or the network")
    func coreIsPure() throws {
        let files = try sources("InItCore/GroupCommitments").filter { $0.name.hasPrefix("GroupContribution") }
        #expect(files.count >= 2)
        for file in files {
            let imports = file.text.split(separator: "\n").filter { $0.hasPrefix("import ") }
            #expect(imports == ["import Foundation"], "\(file.name) imports \(imports)")
            for word in ["HKSample", "HKQuantity", "Supabase", "URLSession"] {
                #expect(!file.text.contains(word), "\(file.name) mentions \(word)")
            }
        }
    }
}
