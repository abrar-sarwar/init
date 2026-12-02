import Foundation
import InItCore
import Testing

/// Contract between the app and migration 0020 (privacy review batch 2).
@Suite("Supabase 0020 contract")
struct PrivacyBatchTwoContractTests {
    /// Packages/InItKit/Tests/InItCoreTests/<this file> → repository root.
    private static var root: URL {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 5 {
            url.deleteLastPathComponent()
        }
        return url
    }

    private static func read(_ path: String) throws -> String {
        try String(contentsOf: root.appending(path: path), encoding: .utf8)
    }

    /// Source classes as the server holds them after 0016 and 0020 (the later row wins).
    private static func seededClasses() throws -> [String: String] {
        let regex = try Regex(#"\(\s*'([a-z0-9.\-]+)',\s*'(personal_only|collective_only|competitive_eligible)'\)"#)
        var seeded: [String: String] = [:]
        for file in ["0016_group_commitments.sql", "0020_achievement_visibility.sql"] {
            let sql = try read("supabase/migrations/" + file)
            for match in sql.matches(of: regex) {
                if let source = match.output[1].substring, let sharing = match.output[2].substring {
                    seeded[String(source)] = String(sharing)
                }
            }
        }
        return seeded
    }

    @Test("Every source the app knows has the server class the app gives it, rings, insights and workout kinds included")
    func sourceClasses() throws {
        let seeded = try Self.seededClasses()
        var known: [TrackingSourceID] = [
            .healthSteps, .healthWorkouts, .healthWorkoutMinutes, .healthDistance, .healthSleep, .healthActiveEnergy,
            .healthExerciseMinutes, .healthFlightsClimbed, .healthStandHours, .healthCyclingDistance, .healthSwimmingDistance,
            .healthMindfulMinutes, .gymAttendance, .focusTimer,
            .healthRingMove, .healthRingExercise, .healthRingStand, .healthRingsClosed,
            .insightRestingHeartRate, .insightHeartRateVariability, .insightCardioFitness,
        ]
        known += WorkoutCategory.allCases.map { TrackingSourceID.healthWorkouts(of: $0) }
        #expect(Set(seeded.keys) == Set(known.map(\.rawValue)), "no source is missing from the server table and none is extra")
        for source in known {
            let expected: String = switch TrackingRegistry.sharing(of: source) {
            case .personalOnly: "personal_only"
            case .collectiveOnly: "collective_only"
            case .competitiveEligible: "competitive_eligible"
            }
            #expect(
                seeded[source.rawValue] == expected,
                "\(source.rawValue): server \(seeded[source.rawValue] ?? "missing"), app \(expected)"
            )
        }
    }

    @Test("The visibility function is bound to the caller, closed to public and anon, and never creates a row")
    func visibilityFunction() throws {
        let sql = try Self.read("supabase/migrations/0020_achievement_visibility.sql")
        #expect(sql.contains("create function public.set_achievement_visibility(achievement_id text, visibility text)"))
        #expect(sql.contains("security definer set search_path = ''"))
        #expect(sql.contains("u.user_id = me"))
        #expect(sql.contains("revoke execute on function public.set_achievement_visibility(text, text) from public, anon;"))
        #expect(sql.contains("grant execute on function public.set_achievement_visibility(text, text) to authenticated;"))
        #expect(!sql.contains("insert into public.user_achievements"))
    }

    @Test("An achievement event needs a held, shared, non-health unlock; ranking is refused for body wording; the SQL test covers each")
    func publishAndRanking() throws {
        let sql = try Self.read("supabase/migrations/0020_achievement_visibility.sql")
        #expect(sql.contains("u.visibility <> 'private' and not d.health_derived"))
        #expect(sql.contains("looks_body_related"))
        #expect(sql.contains("title_value := left(unlocked_title, 80)"))
        let tests = try Self.read("supabase/tests/privacy_review_batch2.sql")
        for finding in ["H1", "M8", "M9", "L5"] {
            #expect(tests.contains("'\(finding) "), "the SQL test checks \(finding)")
        }
    }
}
