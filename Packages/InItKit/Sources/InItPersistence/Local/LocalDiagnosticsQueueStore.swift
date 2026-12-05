import Foundation
import InItCore

/// Diagnostics waiting to be sent (a crash report arrives at the next launch, often before sign-in). Holds no
/// personal data (see `DiagnosticReport`), so it isn't tied to an account; it is still cleared on account deletion.
public actor LocalDiagnosticsQueueStore: DiagnosticsQueueStoring, LocalDataWiping {
    public static let key = "diagnostics-queue"
    private let store: LocalStore

    public init(store: LocalStore) {
        self.store = store
    }

    public func load() async -> [DiagnosticReport] {
        await store.load([DiagnosticReport].self, key: Self.key) ?? []
    }

    public func save(_ reports: [DiagnosticReport]) async {
        if reports.isEmpty {
            await store.remove(key: Self.key)
        } else {
            await store.save(reports, key: Self.key)
        }
    }

    public func wipeLocalData(for userID: UserID) async {
        await store.remove(key: Self.key)
    }
}
