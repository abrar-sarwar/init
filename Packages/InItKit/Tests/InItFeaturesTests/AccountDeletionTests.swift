import Foundation
import InItCore
import InItFeatures
import InItFixtures
import Testing

/// Records what happened, in order, across the fakes below.
private actor EventLog {
    private(set) var events: [String] = []
    func add(_ event: String) {
        events.append(event)
    }
}

/// Lets a test hold the server call open to try a second tap.
private actor Gate {
    private var continuation: CheckedContinuation<Void, Never>?
    private var isOpen = false
    func wait() async {
        if isOpen {
            return
        }
        await withCheckedContinuation { continuation = $0 }
    }

    func open() {
        isOpen = true
        continuation?.resume()
        continuation = nil
    }
}

private struct FakeAuth: AuthRepository {
    let session: AuthSession
    let log: EventLog
    var failure: (any Error)?
    var gate: Gate?

    func currentState() async -> AuthState {
        .signedIn(session)
    }

    func signUp(email _: String, password _: String) async throws -> AuthSession {
        session
    }

    func signIn(email _: String, password _: String) async throws -> AuthSession {
        session
    }

    func signIn(with _: FederatedCredential) async throws -> AuthSession {
        session
    }

    func signOut() async throws {}

    func deleteAccount() async throws {
        await log.add("server-delete-called")
        if let gate {
            await gate.wait()
        }
        if let failure {
            await log.add("server-delete-failed")
            throw failure
        }
        await log.add("server-delete-succeeded")
    }
}

private final class FakeWiper: LocalDataWiping, @unchecked Sendable {
    let name: String
    let log: EventLog
    init(_ name: String, log: EventLog) {
        self.name = name
        self.log = log
    }

    func wipeLocalData(for userID: UserID) async {
        await log.add("wipe-\(name)-\(userID.description)")
    }
}

private final class FakeProvider: FederatedSignInProviding, @unchecked Sendable {
    let provider: IdentityProvider = .google
    let isConfigured = true
    let log: EventLog
    init(log: EventLog) {
        self.log = log
    }

    func signIn() async throws -> FederatedCredential {
        throw AuthError.cancelled
    }

    func signOut() {
        let log = log
        Task { await log.add("provider-signout") }
    }
}

@Suite("Account deletion")
@MainActor
struct AccountDeletionTests {
    private let userID = UserID(UUID(uuidString: "11111111-2222-4333-8444-555555555555")!)

    private func makeSession(failure: (any Error)? = nil, gate: Gate? = nil, log: EventLog) async -> SessionController {
        var deps = AppDependencies.preview
        let session = AuthSession(userID: userID, email: "a@example.com", expiresAt: nil)
        deps.auth = FakeAuth(session: session, log: log, failure: failure, gate: gate)
        deps.dataWipers = LocalDataWipers(
            health: [FakeWiper("health", log: log)],
            account: [FakeWiper("account", log: log)]
        )
        deps.identityProviders = [FakeProvider(log: log)]
        let controller = SessionController(dependencies: deps)
        await controller.refresh()
        return controller
    }

    // MARK: Session order

    @Test("Server delete first; only after it succeeds is the device wiped; then the welcome screen")
    func successOrder() async {
        let log = EventLog()
        let controller = await makeSession(log: log)
        #expect(controller.phase.session?.userID == userID)

        let outcome = await controller.deleteAccount()
        try? await Task.sleep(for: .milliseconds(50)) // the provider sign-out logs from a detached task

        #expect(outcome == .deleted)
        #expect(controller.phase == .signedOut)
        #expect(controller.profile == nil)
        let events = await log.events
        #expect(events.first == "server-delete-called")
        let serverDone = events.firstIndex(of: "server-delete-succeeded")
        let healthWipe = events.firstIndex(of: "wipe-health-\(userID.description)")
        let accountWipe = events.firstIndex(of: "wipe-account-\(userID.description)")
        #expect(serverDone != nil && healthWipe != nil && accountWipe != nil)
        if let serverDone, let healthWipe, let accountWipe {
            #expect(serverDone < healthWipe)
            #expect(serverDone < accountWipe)
        }
        #expect(events.contains("provider-signout"))
    }

    @Test("Offline: nothing local is wiped, the person is still signed in, the message is kind and says nothing was deleted")
    func offlineKeepsEverything() async {
        let log = EventLog()
        let controller = await makeSession(failure: AccountDeletionError.offline, log: log)

        let outcome = await controller.deleteAccount()
        try? await Task.sleep(for: .milliseconds(50))

        guard case let .failed(message) = outcome else {
            Issue.record("expected a failure, got \(outcome)")
            return
        }
        #expect(message == AccountDeletionError.offline.errorDescription)
        #expect(message.contains("offline"))
        #expect(message.contains("nothing was deleted"))
        #expect(controller.phase.session?.userID == userID)
        let events = await log.events
        #expect(events == ["server-delete-called", "server-delete-failed"], "no wipe, no provider sign-out: \(events)")
    }

    @Test("A server error keeps everything too, and an unknown error gets the same plain wording")
    func serverErrorKeepsEverything() async {
        let failures: [any Error] = [AccountDeletionError.failed, AccountDeletionError.notSignedIn, URLError(.badServerResponse)]
        for failure in failures {
            let log = EventLog()
            let controller = await makeSession(failure: failure, log: log)
            let outcome = await controller.deleteAccount()
            guard case let .failed(message) = outcome else {
                Issue.record("expected a failure for \(failure)")
                continue
            }
            #expect(!message.isEmpty)
            #expect(controller.phase.session != nil)
            #expect(await !log.events.contains { $0.hasPrefix("wipe-") })
        }
        let log = EventLog()
        let controller = await makeSession(failure: URLError(.cannotConnectToHost), log: log)
        guard case let .failed(message) = await controller.deleteAccount() else {
            Issue.record("expected failure")
            return
        }
        #expect(message == AccountDeletionError.failed.errorDescription, "a stray error never leaks its own text")
    }

    @Test("A failure can be retried and then succeeds")
    func retryAfterFailure() async {
        let log = EventLog()
        var deps = AppDependencies.preview
        let session = AuthSession(userID: userID, email: nil, expiresAt: nil)
        deps.auth = FakeAuth(session: session, log: log, failure: AccountDeletionError.offline)
        deps.dataWipers = LocalDataWipers(account: [FakeWiper("account", log: log)])
        let controller = SessionController(dependencies: deps)
        await controller.refresh()
        #expect(await controller.deleteAccount() != .deleted)
        deps.auth = FakeAuth(session: session, log: log)
        let second = SessionController(dependencies: deps)
        await second.refresh()
        #expect(await second.deleteAccount() == .deleted)
        let events = await log.events
        #expect(events.filter { $0.hasPrefix("wipe-") }.count == 1, "only the successful attempt wiped")
    }

    @Test("A second tap while the first is running does not call the server twice")
    func doubleTap() async {
        let log = EventLog()
        let gate = Gate()
        let controller = await makeSession(gate: gate, log: log)
        let first = Task { await controller.deleteAccount() }
        while await !log.events.contains("server-delete-called") {
            await Task.yield()
        }
        let second = await controller.deleteAccount()
        #expect(second == .ignored)
        await gate.open()
        #expect(await first.value == .deleted)
        let calls = await log.events.filter { $0 == "server-delete-called" }
        #expect(calls.count == 1)
        #expect(await log.events.filter { $0 == "wipe-account-\(userID.description)" }.count == 1)
    }

    // MARK: Sheet state machine

    @Test("The button is armed only by DELETE (any case) or the username")
    func arming() {
        let model = AccountDeletionViewModel(handle: "Jordan.Lee") { .deleted }
        #expect(!model.canConfirm)
        for typed in ["", "   ", "delet", "yes", "jordan", "deleted"] {
            model.typed = typed
            #expect(!model.canConfirm, "\(typed)")
        }
        for typed in ["DELETE", "delete", " Delete ", "jordan.lee", "@Jordan.Lee"] {
            model.typed = typed
            #expect(model.canConfirm, "\(typed)")
        }
        let anonymous = AccountDeletionViewModel(handle: nil) { .deleted }
        anonymous.typed = "@"
        #expect(!anonymous.canConfirm)
        anonymous.typed = "DELETE"
        #expect(anonymous.canConfirm)
    }

    @Test("confirming -> deleting -> deleted, and an unarmed confirm does nothing")
    func successPath() async {
        let log = EventLog()
        let model = AccountDeletionViewModel(handle: "jo") {
            await log.add("perform")
            return .deleted
        }
        await model.confirm()
        #expect(model.phase == .confirming)
        #expect(await log.events.isEmpty)
        model.typed = "DELETE"
        await model.confirm()
        #expect(model.phase == .deleted)
        #expect(!model.canConfirm)
        await model.confirm()
        #expect(await log.events == ["perform"])
    }

    @Test("A failure shows its message, keeps the typed text, and can be retried")
    func failureThenRetry() async {
        let outcomes = OutcomeQueue([.failed("You're offline, so nothing was deleted."), .deleted])
        let model = AccountDeletionViewModel(handle: nil) { await outcomes.next() }
        model.typed = "DELETE"
        await model.confirm()
        #expect(model.phase == .failed("You're offline, so nothing was deleted."))
        #expect(model.errorMessage == "You're offline, so nothing was deleted.")
        #expect(model.typed == "DELETE")
        #expect(model.canConfirm)
        await model.confirm()
        #expect(model.phase == .deleted)
        #expect(model.errorMessage == nil)
    }

    @Test("While deleting, the button is disarmed and a second confirm is ignored")
    func deletingDisarms() async {
        let gate = Gate()
        let log = EventLog()
        let model = AccountDeletionViewModel(handle: nil) {
            await log.add("perform")
            await gate.wait()
            return .deleted
        }
        model.typed = "DELETE"
        let first = Task { await model.confirm() }
        while await !log.events.contains("perform") {
            await Task.yield()
        }
        #expect(model.phase == .deleting)
        #expect(model.isDeleting)
        #expect(!model.canConfirm)
        await model.confirm()
        await gate.open()
        await first.value
        #expect(await log.events == ["perform"])
        #expect(model.phase == .deleted)
    }

    @Test("An ignored request returns to confirming without a message")
    func ignored() async {
        let model = AccountDeletionViewModel(handle: nil) { .ignored }
        model.typed = "DELETE"
        await model.confirm()
        #expect(model.phase == .confirming)
    }

    // MARK: Copy

    @Test("The confirmation says what goes, what others see, that it is final, and covers Apple and Google")
    func copy() {
        let deleted = AccountDeletionCopy.deletedForGood.joined(separator: " ").lowercased()
        for word in [
            "profile",
            "goals",
            "check-ins",
            "achievements",
            "rewards",
            "friends",
            "circle",
            "health and location",
            "this device"
        ] {
            #expect(deleted.contains(word), "deleted list should mention \(word)")
        }
        let others = AccountDeletionCopy.whatOthersSee.joined(separator: " ").lowercased()
        for phrase in ["messages they sent you", "without your name", "circles you own"] {
            #expect(others.contains(phrase), "others list should mention \(phrase)")
        }
        #expect(AccountDeletionCopy.cannotBeUndone.contains("can't be undone"))
        #expect(AccountDeletionCopy.federated.contains("Apple or Google"))
        #expect(AccountDeletionCopy.federated.contains("Sign in with Apple"))
        #expect(AccountDeletionCopy.prompt(handle: "jo") == "Type DELETE or @jo to confirm")
        #expect(AccountDeletionCopy.prompt(handle: nil) == "Type DELETE to confirm")
    }

    @Test("Every deletion error explains that nothing was deleted or what to do")
    func errorCopy() {
        #expect(AccountDeletionError.offline.errorDescription?.contains("nothing was deleted") == true)
        #expect(AccountDeletionError.failed.errorDescription?.contains("nothing was deleted") == true)
        #expect(AccountDeletionError.notSignedIn.errorDescription?.contains("Sign in again") == true)
    }
}

private actor OutcomeQueue {
    private var items: [AccountDeletionOutcome]
    init(_ items: [AccountDeletionOutcome]) {
        self.items = items
    }

    func next() -> AccountDeletionOutcome {
        items.isEmpty ? .ignored : items.removeFirst()
    }
}
