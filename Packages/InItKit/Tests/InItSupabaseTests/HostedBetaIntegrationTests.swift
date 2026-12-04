import Foundation
import InItConfiguration
import InItCore
import InItPersistence
import Supabase
import Testing
@testable import InItSupabase

/// The app's own goal sync and beta-report code against the HOSTED project. Off unless `INIT_HOSTED_URL` and
/// `INIT_HOSTED_KEY` (publishable/anon key only) are set; `scripts/hosted-beta-check.sh` sets them from the gitignored
/// xcconfig. Uses a throwaway account it deletes at the end. Never runs in a normal `swift test`.
private let hostedConfiguration: SupabaseConfiguration? = {
    let env = ProcessInfo.processInfo.environment
    guard let raw = env["INIT_HOSTED_URL"], let url = URL(string: raw), raw.hasPrefix("https://"),
          raw.contains(".supabase.co"), let key = env["INIT_HOSTED_KEY"], !key.hasPrefix("sb_secret_") else { return nil }
    return SupabaseConfiguration(url: url, anonKey: key, syncsGoals: true, collectsBetaReports: true)
}()

@Suite("Hosted friends-beta integration", .enabled(if: hostedConfiguration != nil), .serialized)
struct HostedBetaIntegrationTests {
    private final class MemoryAuthStorage: AuthLocalStorage, @unchecked Sendable {
        private let lock = NSLock()
        private var values: [String: Data] = [:]
        func store(key: String, value: Data) throws {
            lock.withLock { values[key] = value }
        }

        func retrieve(key: String) throws -> Data? {
            lock.withLock { values[key] }
        }

        func remove(key: String) throws {
            _ = lock.withLock { values.removeValue(forKey: key) }
        }
    }

    /// One "installation": its own Supabase client (own session storage) and its own files on disk.
    private struct Install {
        let client: SupabaseClient
        let repository: LocalGoalRepository
        let engine: GoalSyncEngine
        let store: LocalStore
    }

    private struct FlakyRemote: GoalRemoteBackup {
        let real: SupabaseGoalBackup
        let offline: OfflineSwitch
        func fetch(owner: UserID) async throws -> GoalBackupSnapshot {
            if offline.isOn {
                throw URLError(.notConnectedToInternet)
            }
            return try await real.fetch(owner: owner)
        }

        func push(
            owner: UserID, goals: [Goal], deletedGoalIDs: [GoalID], entries: [ProgressEntry],
            deletedEntries: [ProgressEntryID: GoalID]
        ) async throws {
            if offline.isOn {
                throw URLError(.notConnectedToInternet)
            }
            try await real.push(
                owner: owner,
                goals: goals,
                deletedGoalIDs: deletedGoalIDs,
                entries: entries,
                deletedEntries: deletedEntries
            )
        }
    }

    private final class OfflineSwitch: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        var isOn: Bool {
            get { lock.withLock { value } }
            set { lock.withLock { value = newValue } }
        }
    }

    private static func client(_ configuration: SupabaseConfiguration) -> SupabaseClient {
        SupabaseClient(
            supabaseURL: configuration.url,
            supabaseKey: configuration.anonKey,
            options: SupabaseClientOptions(auth: .init(storage: MemoryAuthStorage(), autoRefreshToken: false))
        )
    }

    private static func install(
        _ configuration: SupabaseConfiguration, email: String, password: String, offline: OfflineSwitch = OfflineSwitch()
    ) async throws -> (Install, UserID) {
        let client = client(configuration)
        let session = try await client.auth.signIn(email: email, password: password)
        let owner = UserID(session.user.id)
        let store = LocalStore(directory: FileManager.default.temporaryDirectory.appending(path: "hosted-\(UUID().uuidString)"))
        let relay = GoalChangeRelay()
        let repository = LocalGoalRepository(store: store, changeObserver: { await relay.forward($0) })
        let remote = FlakyRemote(real: SupabaseGoalBackup(client: client, configuration: configuration), offline: offline)
        let engine = GoalSyncEngine(remote: remote, local: repository, outboxStore: LocalGoalSyncOutboxStore(store: store))
        relay.connect(engine)
        return (Install(client: client, repository: repository, engine: engine, store: store), owner)
    }

    private static func serverRows(_ client: SupabaseClient, table: String) async throws -> Int {
        struct Row: Decodable {}
        let rows: [Row] = try await client.from(table).select("owner_id").execute().value
        return rows.count
    }

    @Test("goal sync, reinstall, offline, conflicts, Health privacy, feedback and diagnostics on the hosted backend")
    func hostedBeta() async throws {
        let configuration = try #require(hostedConfiguration)
        let email = "beta-check-swift-\(UUID().uuidString.prefix(8).lowercased())@example.com"
        let password = "Beta-check-" + UUID().uuidString.prefix(12)
        let signup = Self.client(configuration)
        _ = try await signup.auth.signUp(email: email, password: password)

        let offlineA = OfflineSwitch()
        var (phoneA, owner) = try await Self.install(configuration, email: email, password: password, offline: offlineA)
        defer {
            let client = phoneA.client
            Task { _ = try? await client.rpc("delete_my_account").execute() }
        }
        await phoneA.engine.activate(for: owner)

        // 1. A goal and check-ins made on phone A, including one Health reading that must stay on the phone.
        let created = Date()
        let goal = Goal(
            ownerID: owner, title: "Read", category: .reading,
            target: GoalTarget(metric: .count(unitLabel: "pages"), value: 20, cadence: .daily), createdAt: created
        )
        try await phoneA.repository.save(goal)
        let manual = ProgressEntry(goalID: goal.id, value: 12, recordedAt: created, source: .manual)
        let health = ProgressEntry(goalID: goal.id, value: 8000, recordedAt: created, source: .healthKit)
        try await phoneA.repository.record(manual)
        try await phoneA.repository.record(health)
        #expect(await phoneA.engine.pendingChanges == 0, "everything reached the server")
        #expect(try await Self.serverRows(phoneA.client, table: "personal_goal_documents") == 1)
        #expect(try await Self.serverRows(phoneA.client, table: "personal_progress_documents") == 1, "the Health reading was not sent")

        // 2. Reinstall / new phone: same account, empty disk. The goal and the manual check-in come back.
        var (phoneB, _) = try await Self.install(configuration, email: email, password: password)
        await phoneB.engine.activate(for: owner)
        #expect(try await phoneB.repository.goals(ownedBy: owner).map(\.title) == ["Read"])
        #expect(try await phoneB.repository.entries(for: goal.id).map(\.id) == [manual.id])

        // 3. Offline check-ins on phone A wait in the outbox and go when the connection is back; nothing is duplicated.
        offlineA.isOn = true
        let offlineEntry = ProgressEntry(goalID: goal.id, value: 3, recordedAt: Date(), source: .manual)
        try await phoneA.repository.record(offlineEntry)
        #expect(await phoneA.engine.pendingChanges == 1)
        offlineA.isOn = false
        await phoneA.engine.sync(force: true)
        await phoneA.engine.sync(force: true)
        #expect(await phoneA.engine.pendingChanges == 0)
        #expect(try await Self.serverRows(phoneA.client, table: "personal_progress_documents") == 2)

        // 4. An edit on B reaches A; a delete on A reaches B (tombstone).
        var renamed = try await phoneB.repository.goal(id: goal.id)
        renamed.title = "Read every day"
        try await phoneB.repository.save(renamed)
        (phoneA, _) = try await Self.install(configuration, email: email, password: password) // relaunch with a fresh pull
        await phoneA.engine.activate(for: owner)
        #expect(try await phoneA.repository.goal(id: goal.id).title == "Read every day")
        #expect(try await Set(phoneA.repository.entries(for: goal.id).map(\.id)) == [manual.id, offlineEntry.id])

        await phoneA.repository.delete(goalID: goal.id)
        (phoneB, _) = try await Self.install(configuration, email: email, password: password)
        await phoneB.engine.activate(for: owner)
        #expect(try await phoneB.repository.goals(ownedBy: owner).isEmpty, "the delete reached the other phone")

        // 5. Another account sees none of it.
        let strangerEmail = "beta-check-swift-\(UUID().uuidString.prefix(8).lowercased())@example.com"
        _ = try await signup.auth.signUp(email: strangerEmail, password: password)
        let stranger = Self.client(configuration)
        _ = try await stranger.auth.signIn(email: strangerEmail, password: password)
        #expect(try await Self.serverRows(stranger, table: "personal_goal_documents") == 0)
        #expect(try await Self.serverRows(stranger, table: "personal_progress_documents") == 0)
        _ = try? await stranger.rpc("delete_my_account").execute()

        // 6. Feedback with a screenshot, sent twice (a lost response): both succeed, the server keeps one.
        let reporting = SupabaseBetaReporting(client: phoneA.client, configuration: configuration)
        let context = DeviceContext(appVersion: "0.1.0", build: "hosted-check", osVersion: "test", deviceModel: "test")
        let jpeg = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0xFF, 0xD9])
        let report = FeedbackReport(kind: .bug, message: "Hosted integration check: synthetic, ignore", context: context, screenshot: jpeg)
        try await reporting.submit(report, from: owner)
        try await reporting.submit(report, from: owner)

        // 7. Diagnostics through the reporter: queued, sent, a resend of the same report is harmless.
        final class Queue: DiagnosticsQueueStoring, @unchecked Sendable {
            private let lock = NSLock()
            private var reports: [DiagnosticReport] = []
            func load() async -> [DiagnosticReport] {
                lock.withLock { reports }
            }

            func save(_ reports: [DiagnosticReport]) async {
                lock.withLock { self.reports = reports }
            }
        }
        let reporter = DiagnosticsReporter(uploader: reporting, queue: Queue(), context: context)
        await reporter.record(.error, area: "hosted-check", detail: "synthetic")
        await reporter.setUser(owner)
        #expect(await reporter.pendingCount() == 0, "the diagnostic was delivered")
        let diagnostic = DiagnosticReport(kind: .error, area: "hosted-check", detail: "resend", context: context, occurredAt: Date())
        try await reporting.upload([diagnostic], from: owner)
        try await reporting.upload([diagnostic], from: owner)

        // 8. Account deletion with the app's own code path.
        let auth = SupabaseAuthRepository(client: phoneA.client, configuration: configuration)
        try await auth.deleteAccount()
        await #expect(throws: (any Error).self) { _ = try await phoneB.client.auth.signIn(email: email, password: password) }
    }
}
