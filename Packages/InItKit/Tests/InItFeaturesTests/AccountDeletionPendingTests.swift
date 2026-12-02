import Foundation
import InItCore
import InItFeatures
import InItFixtures
import Testing

private actor Calls {
    private(set) var events: [String] = []
    func add(_ event: String) {
        events.append(event)
    }
}

/// Auth whose deletion answer and whose session after it are scripted, to try each ordering.
private final class ScriptedAuth: AuthRepository, @unchecked Sendable {
    enum Answer {
        case deleted
        case error(AccountDeletionError)
    }

    private let lock = NSLock()
    private var state: AuthState
    private let answer: Answer
    private let calls: Calls
    private let marker: InMemoryAccountDeletionMarker
    let session: AuthSession

    init(session: AuthSession, answer: Answer, calls: Calls, marker: InMemoryAccountDeletionMarker) {
        self.session = session
        self.answer = answer
        self.calls = calls
        self.marker = marker
        state = .signedIn(session)
    }

    func set(_ new: AuthState) {
        lock.withLock { state = new }
    }

    func currentState() async -> AuthState {
        lock.withLock { state }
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

    func signOut() async throws {
        set(.signedOut)
    }

    func deleteAccount() async throws {
        // The mark must already be there when the server is asked.
        await calls.add(marker.pending().contains(session.userID) ? "marked-before-server" : "NOT-marked-before-server")
        switch answer {
        case .deleted:
            set(.signedOut)
        case let .error(error):
            throw error
        }
    }
}

private struct RecordingWiper: LocalDataWiping {
    let calls: Calls
    func wipeLocalData(for userID: UserID) async {
        await calls.add("wipe-\(userID.description)")
    }
}

@Suite("A deletion the server finished but the app didn't hear about")
@MainActor
struct AccountDeletionPendingTests {
    private let user = UserID(UUID(uuidString: "11111111-2222-4333-8444-5555555555A1")!)
    private let other = UserID(UUID(uuidString: "11111111-2222-4333-8444-5555555555A2")!)

    private struct Rig {
        let controller: SessionController
        let auth: ScriptedAuth
        let calls: Calls
        let marker: InMemoryAccountDeletionMarker
    }

    private func rig(_ answer: ScriptedAuth.Answer, pending: [UserID] = [], startSignedIn: Bool = true) async -> Rig {
        let calls = Calls()
        let marker = InMemoryAccountDeletionMarker(pending: pending)
        let session = AuthSession(userID: user, email: "a@example.com", expiresAt: nil)
        let auth = ScriptedAuth(session: session, answer: answer, calls: calls, marker: marker)
        if !startSignedIn {
            auth.set(.signedOut)
        }
        var deps = AppDependencies.preview
        deps.auth = auth
        deps.deletionMarker = marker
        deps.dataWipers = LocalDataWipers(health: [], account: [RecordingWiper(calls: calls)])
        let controller = SessionController(dependencies: deps)
        await controller.refresh()
        return Rig(controller: controller, auth: auth, calls: calls, marker: marker)
    }

    @Test("A confirmed deletion marks before asking the server, wipes, then clears the mark")
    func confirmed() async {
        let r = await rig(.deleted)
        #expect(await r.controller.deleteAccount() == .deleted)
        let events = await r.calls.events
        #expect(events == ["marked-before-server", "wipe-\(user.description)"])
        #expect(await r.marker.pending().isEmpty)
        #expect(r.controller.phase == .signedOut)
    }

    @Test("'Signed out' after the request was sent counts as probably deleted: wipe, deleted screen, with a note")
    func probablyDeleted() async {
        let r = await rig(.error(.probablyDeleted))
        let outcome = await r.controller.deleteAccount()
        guard case let .deletedUnconfirmed(note) = outcome else {
            Issue.record("expected a deletion with a note, got \(outcome)")
            return
        }
        #expect(!note.isEmpty && r.controller.errorMessage == note)
        #expect(await r.calls.events == ["marked-before-server", "wipe-\(user.description)"])
        #expect(await r.marker.pending().isEmpty)
        #expect(r.controller.phase == .signedOut)
    }

    @Test("A refusal wipes nothing and clears the mark; the account and its data are as they were")
    func refused() async {
        let r = await rig(.error(.failed))
        guard case .failed = await r.controller.deleteAccount() else {
            Issue.record("expected a failure")
            return
        }
        #expect(await r.calls.events == ["marked-before-server"])
        #expect(await r.marker.pending().isEmpty)
        #expect(r.controller.phase.session?.userID == user)
    }

    @Test("Offline could hide a deletion: the mark stays; the next launch with no session finishes the wipe once")
    func offlineThenLaunchSignedOut() async {
        let r = await rig(.error(.offline))
        guard case .failed = await r.controller.deleteAccount() else {
            Issue.record("expected a failure")
            return
        }
        #expect(await r.marker.pending() == [user])
        #expect(await r.calls.events == ["marked-before-server"], "nothing wiped while the account may still exist")
        // The app is relaunched and there is no session for that account any more.
        r.auth.set(.signedOut)
        await r.controller.refresh()
        #expect(await r.calls.events == ["marked-before-server", "wipe-\(user.description)"])
        #expect(await r.marker.pending().isEmpty)
        await r.controller.refresh()
        #expect(await r.calls.events.count == 2, "the wipe runs once")
    }

    @Test("Offline then a launch where the same account is still signed in: nothing is wiped, the mark goes")
    func offlineThenLaunchSignedIn() async {
        let r = await rig(.error(.offline))
        _ = await r.controller.deleteAccount()
        await r.controller.refresh()
        #expect(await r.calls.events == ["marked-before-server"])
        #expect(await r.marker.pending().isEmpty)
        #expect(r.controller.phase.session?.userID == user)
    }

    @Test("A mark left by an earlier launch is settled even when another account is signed in now")
    func leftoverMarkWithAnotherAccount() async {
        let r = await rig(.deleted, pending: [other])
        #expect(await r.calls.events == ["wipe-\(other.description)"])
        #expect(await r.marker.pending().isEmpty)
        #expect(r.controller.phase.session?.userID == user, "the signed-in account is untouched")
    }

    @Test("Signing out after a failed deletion keeps the account: no wipe is owed at the next launch")
    func signOutClearsTheMark() async {
        let r = await rig(.error(.offline))
        _ = await r.controller.deleteAccount()
        await r.controller.signOut()
        #expect(await r.marker.pending().isEmpty)
        await r.controller.refresh()
        #expect(await r.calls.events == ["marked-before-server"])
    }
}
