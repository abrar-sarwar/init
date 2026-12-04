import Foundation
import InItConfiguration
import InItCore
import InItFeatures
import InItFixtures
import InItSupabase
import Supabase
import Testing

/// The app's own AI client code (`SupabaseAIGateway`, `SupabaseAISettingsStore`, `GatewayMiloProvider`,
/// `MiloViewModel`) against a LOCAL Supabase stack running the `ai-gateway` Edge Function, which calls the configured
/// provider. Synthetic account only. Skipped unless both variables are set, and refused for anything not on this Mac:
///   INIT_E2E_URL=http://127.0.0.1:56321 INIT_E2E_ANON_KEY=<local anon key> swift test --filter LiveAIGatewayE2E
/// See docs/ai/e2e-verification.md.
private var liveE2EConfiguration: SupabaseConfiguration? {
    let env = ProcessInfo.processInfo.environment
    guard let raw = env["INIT_E2E_URL"], let key = env["INIT_E2E_ANON_KEY"], let url = URL(string: raw),
          url.host() == "127.0.0.1" || url.host() == "localhost" else { return nil }
    return SupabaseConfiguration(url: url, anonKey: key)
}

@Suite("Live AI gateway end to end (local stack)", .enabled(if: liveE2EConfiguration != nil))
@MainActor
struct LiveAIGatewayE2ETests {
    static var configuration: SupabaseConfiguration? {
        liveE2EConfiguration
    }

    @Test("Consent, a live grounded reply, a confirmed action and an on-device summary")
    func conversation() async throws {
        let configuration = try #require(Self.configuration)
        let client = SupabaseClientFactory.makeClient(configuration)
        let session = try await client.auth.signUp(
            email: "e2e.\(UUID().uuidString.prefix(8))@example.com",
            password: "synthetic-\(UUID().uuidString)"
        )
        let user = try #require(session.session?.user.id)
        var deps = AppDependencies.preview
        deps.currentUserID = UserID(user)
        let now = DevelopmentFixtures.referenceDate
        deps.ai = AIServices(
            gateway: SupabaseAIGateway(client: client),
            settings: SupabaseAISettingsStore(client: client, configuration: configuration),
            memories: SupabaseMiloMemoryRepository(client: client, configuration: configuration),
            label: "InIt AI",
            isMock: false,
            preferences: InMemoryMiloPreferenceStore(),
            now: { now }
        )
        let gym = Goal(
            ownerID: deps.currentUserID, title: "Gym", category: .fitness,
            target: GoalTarget(metric: .count(unitLabel: "workouts"), value: 5, cadence: .weekly),
            createdAt: now.addingTimeInterval(-30 * 86_400)
        )
        try await deps.goals.save(gym)
        let usage: () async -> Int = {
            await ((try? client.from("ai_usage_events").select("task").execute().value) as [[String: String]]?)?.count ?? -1
        }

        let viewModel = MiloViewModel(dependencies: deps)
        await viewModel.load()
        // Without consent the backend refuses and Milo answers from built-in rules.
        await viewModel.send("how is my week looking")
        #expect(viewModel.messages.last?.source != .live)
        #expect(await usage() == 0)

        #expect(await viewModel.updateAISettings(AISettings(externalProcessing: true, memoryEnabled: false)))
        await viewModel.send("Five days a week at the gym is too much for me")
        let reply = try #require(viewModel.messages.last)
        print("E2E live reply: \(reply.text) | source: \(String(describing: reply.source)) | action: \(String(describing: reply.action))")
        #expect(reply.source == .live)
        #expect(await usage() == 1)
        guard case let .adjustGoal(_, _, from, to, _) = try #require(reply.action) else {
            Issue.record("no adjust card")
            return
        }
        #expect(from.value == 5 && to.value == 3)
        #expect(try await deps.goals.goals(ownedBy: deps.currentUserID).first { $0.id == gym.id }?.target.value == 5)
        await viewModel.confirm(reply)
        #expect(try await deps.goals.goals(ownedBy: deps.currentUserID).first { $0.id == gym.id }?.target.value == 3)

        // Answered on the device: no new usage event.
        await viewModel.send("What did I accomplish this week?")
        #expect(await usage() == 1)
        guard case .weeklySummary = viewModel.messages.last?.action else {
            Issue.record("no summary card")
            return
        }
    }
}
