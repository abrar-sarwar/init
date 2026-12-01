import Foundation
import Testing
@testable import InItCore
@testable import InItSupabase

/// The app and the migration have to agree on function and parameter names; a mismatch is a PGRST202 on a
/// real device. These read 0016 and compare, and check that every optional parameter is sent as null.
@Suite("Group commitment RPC contract")
struct GroupCommitmentRPCTests {
    private static func migration() throws -> String {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 5 {
            url.deleteLastPathComponent()
        }
        return try String(contentsOf: url.appending(path: "supabase/migrations/0016_group_commitments.sql"), encoding: .utf8)
    }

    /// The parameter names of `create function public.<name>(...)`.
    private static func parameters(of name: String, in sql: String) throws -> Set<String> {
        let regex = try Regex("create (?:or replace )?function public\\.\(name)\\(([^)]*)\\)").dotMatchesNewlines()
        let match = try #require(sql.firstMatch(of: regex), "function \(name) not found")
        let list = try #require(match.output[1].substring).split(separator: ",")
        return Set(list.compactMap { $0.split(whereSeparator: \.isWhitespace).first.map(String.init) })
    }

    private func keys(_ params: [String: RPCValue]) -> Set<String> {
        Set(params.keys)
    }

    private func commitment() throws -> GroupCommitment {
        try GroupCommitment(
            circleID: CircleID(), creatorID: UserID(), title: "Steps", mode: .together,
            metric: CommitmentMetric(source: .healthSteps, category: .fitness, unitLabel: "steps"), sharedTarget: 100,
            startDay: LocalDay(year: 2026, month: 12, day: 1), endDay: LocalDay(year: 2026, month: 12, day: 14)
        )
    }

    @Test("Create sends exactly the parameters the function declares, empty ones as null")
    func create() throws {
        let sql = try Self.migration()
        let settings = ParticipationSettings(timeZoneID: "UTC")
        let body = try SupabaseGroupCommitmentRepository.createParameters(commitment(), settings: settings)
        #expect(try keys(body) == (Self.parameters(of: "create_group_commitment", in: sql)))
        #expect(body["member_target"] == .null)
        #expect(body["metric_source"] == .string("healthkit.steps"))
        #expect(body["first_day"] == .string("2026-12-01"))
        let withoutCircle = try GroupCommitment(
            circleID: nil, creatorID: UserID(), title: "Read", mode: .sideBySide, metric: CommitmentMetric(category: .reading),
            startDay: LocalDay(year: 2026, month: 12, day: 1), endDay: LocalDay(year: 2026, month: 12, day: 3)
        )
        let bare = SupabaseGroupCommitmentRepository.createParameters(withoutCircle, settings: settings)
        #expect(bare["commitment_circle"] == .null && bare["metric_source"] == .null)
        // And it really encodes as JSON null, not a missing key.
        let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(bare)) as? [String: Any]
        #expect(json?["commitment_circle"] is NSNull)
        #expect(json?.count == bare.count)
    }

    @Test("Settings and activity parameters match their functions")
    func others() throws {
        let sql = try Self.migration()
        let id = GroupCommitmentID()
        let settings = SupabaseGroupCommitmentRepository.settingsParameters(id, ParticipationSettings(timeZoneID: "UTC"), hideName: nil)
        #expect(try keys(settings) == (Self.parameters(of: "update_commitment_settings", in: sql)))
        #expect(settings["hide_name"] == .null && settings["member_target"] == .null)
        let event = CircleActivityEvent.memberJoined(circleID: CircleID(), member: UserID(), at: Date())
        let publish = SupabaseCircleActivityRepository.publishParameters(event)
        #expect(try keys(publish) == (Self.parameters(of: "publish_circle_activity", in: sql)))
        #expect(publish["event_commitment"] == .null && publish["event_title"] == .null && publish["event_milestone"] == .null)
        #expect(publish["event_kind"] == .string("member_joined"))
    }

    @Test("Every RPC the repositories call exists in the migration")
    func functionsExist() throws {
        let sql = try Self.migration()
        for name in [
            "create_group_commitment", "invite_to_commitment", "join_group_commitment", "update_commitment_settings",
            "set_commitment_paused",
            "leave_group_challenge", "remove_commitment_member", "end_group_commitment", "set_commitment_rest_day",
            "record_commitment_contribution", "list_group_commitments", "list_commitment_participants", "list_commitment_contributions",
            "commitment_total", "publish_circle_activity", "list_circle_activity", "react_to_event", "send_encouragement",
            "list_encouragements",
            "get_circle_preferences", "set_circle_preferences", "mark_circle_read", "circle_unread_counts",
        ] {
            _ = try Self.parameters(of: name, in: sql)
        }
        let record = try Self.parameters(of: "record_commitment_contribution", in: sql)
        #expect(record == ["challenge_ref", "for_day", "day_value", "day_completed"])
    }

    @Test("Enumerations convert to and from the server's snake case")
    func naming() {
        for kind in CircleActivityKind.allCases {
            #expect(SupabaseCircleActivityRepository.kind(SupabaseCircleActivityRepository.kindName(kind)) == kind)
        }
        #expect(SupabaseCircleActivityRepository.kindName(.memberCompletedCommitment) == "member_completed_commitment")
        #expect(SupabaseRPC.camel("lets_do_it_together") == "letsDoItTogether")
        for preset in EncouragementPreset.allCases {
            #expect(EncouragementPreset(rawValue: SupabaseRPC.camel(SupabaseRPC.snake(preset.rawValue))) == preset)
        }
    }

    @Test("Rows from the server become commitments, and rows that break the rules are dropped")
    func rows() throws {
        func row(mode: String, source: String?, tags: [String]) -> Data {
            Data("""
            {"id":"\(UUID().uuidString)","creatorID":"\(UUID().uuidString)","circleID":null,"title":"T","mode":"\(mode)",
            "metricSource":\(source.map { "\"\($0)\"" } ?? "null"),"sensitiveTags":[\(tags.map { "\"\($0)\"" }.joined(separator: ","))],"categories":["fitness"],
            "sharedTarget":0,"targetPeriod":"overall","dailyTarget":1,"restDaysPerWeek":1,"startDay":"2026-12-01","endDay":"2026-12-09",
            "completedAt":null,"endedAt":null,"createdAt":"2026-12-01T00:00:00Z","myState":"joined"}
            """.utf8)
        }
        let decoder = SupabaseRPC.decoder()
        let ok = try decoder.decode(
            SupabaseGroupCommitmentRepository.CommitmentRow.self,
            from: row(mode: "sideBySide", source: nil, tags: [])
        )
        #expect(SupabaseGroupCommitmentRepository.commitment(from: ok)?.mode == .sideBySide)
        // A ranked commitment on sleep can't exist; if a server ever sent one, the app refuses to build it.
        let bad = try decoder.decode(
            SupabaseGroupCommitmentRepository.CommitmentRow.self,
            from: row(mode: "competitive", source: "healthkit.sleep", tags: ["sleep"])
        )
        #expect(SupabaseGroupCommitmentRepository.commitment(from: bad) == nil)
        let tagged = try decoder.decode(
            SupabaseGroupCommitmentRepository.CommitmentRow.self,
            from: row(mode: "competitive", source: "healthkit.steps", tags: ["weight_loss"])
        )
        #expect(SupabaseGroupCommitmentRepository.commitment(from: tagged) == nil)
    }
}
