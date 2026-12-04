import Foundation
import InItConfiguration
import InItCore
import Supabase

/// Beta feedback and diagnostics on Supabase (migration 0043). Insert-only for the sender: nobody can read
/// anyone's reports through the API; the owner reads them in the Supabase dashboard.
public struct SupabaseBetaReporting: FeedbackSubmitting, DiagnosticsUploading {
    static let feedbackTable = "beta_feedback"
    static let diagnosticsTable = "beta_diagnostics"
    static let screenshotBucket = "beta-feedback"

    struct FeedbackRow: Encodable {
        let id: UUID
        let user_id: UUID
        let kind: String
        let message: String
        let app_version: String
        let build: String
        let os_version: String
        let device_model: String
        let screenshot_path: String?
    }

    struct DiagnosticRow: Encodable {
        let id: UUID
        let user_id: UUID
        let kind: String
        let area: String
        let detail: String
        let app_version: String
        let build: String
        let os_version: String
        let device_model: String
        let occurred_at: Date
    }

    private let client: SupabaseClient
    private let configuration: SupabaseConfiguration

    public init(client: SupabaseClient, configuration: SupabaseConfiguration) {
        self.client = client
        self.configuration = configuration
    }

    static func screenshotPath(user: UserID, report: UUID) -> String {
        "\(user.description.lowercased())/\(report.uuidString.lowercased()).jpg"
    }

    static func row(_ report: FeedbackReport, user: UserID, screenshotPath: String?) -> FeedbackRow {
        FeedbackRow(
            id: report.id, user_id: user.rawValue, kind: report.kind.rawValue, message: report.message,
            app_version: report.context.appVersion, build: report.context.build,
            os_version: report.context.osVersion, device_model: report.context.deviceModel,
            screenshot_path: screenshotPath
        )
    }

    static func row(_ report: DiagnosticReport, user: UserID) -> DiagnosticRow {
        DiagnosticRow(
            id: report.id, user_id: user.rawValue, kind: report.kind.rawValue, area: report.area, detail: report.detail,
            app_version: report.context.appVersion, build: report.context.build,
            os_version: report.context.osVersion, device_model: report.context.deviceModel,
            occurred_at: report.occurredAt
        )
    }

    public func submit(_ report: FeedbackReport, from user: UserID) async throws {
        let session: Session
        do {
            session = try await client.auth.session
        } catch {
            throw Self.isOffline(error) ? FeedbackError.offline : FeedbackError.notSignedIn
        }
        guard session.user.id == user.rawValue else { throw FeedbackError.notSignedIn }
        do {
            var path: String?
            if let screenshot = report.screenshot {
                let target = Self.screenshotPath(user: user, report: report.id)
                do {
                    _ = try await client.storage.from(Self.screenshotBucket).upload(
                        target, data: screenshot, options: FileOptions(contentType: "image/jpeg")
                    )
                } catch where Self.isDuplicate(error) {
                    // A retry of the same report: its picture is already there (uploads are insert-only).
                }
                path = target
            }
            do {
                // Plain insert: senders can't read the table, which ON CONFLICT needs. A retry of a report that did
                // arrive hits the primary key and counts as sent.
                try await database(session).from(Self.feedbackTable)
                    .insert(Self.row(report, user: user, screenshotPath: path), returning: .minimal)
                    .execute()
            } catch where Self.isDuplicate(error) {}
        } catch {
            throw Self.isOffline(error) ? FeedbackError.offline : FeedbackError.failed
        }
    }

    public func upload(_ reports: [DiagnosticReport], from user: UserID?) async throws {
        guard let user, !reports.isEmpty else { return }
        let session = try await client.auth.session
        guard session.user.id == user.rawValue else { throw RepositoryError.unauthorized }
        let api = database(session)
        for report in reports {
            do {
                try await api.from(Self.diagnosticsTable).insert(Self.row(report, user: user), returning: .minimal).execute()
            } catch where Self.isDuplicate(error) {
                // Sent before; the response was lost.
            }
        }
    }

    static func isDuplicate(_ error: any Error) -> Bool {
        let text = String(describing: error).lowercased()
        return text.contains("duplicate") || text.contains("already exists") || text.contains("23505") || text.contains("409")
    }

    static func isOffline(_ error: any Error) -> Bool {
        (error as? URLError).map { [.notConnectedToInternet, .networkConnectionLost, .timedOut, .cannotConnectToHost].contains($0.code) }
            ?? ((error as NSError).domain == NSURLErrorDomain)
    }

    private func database(_ session: Session) -> PostgrestClient {
        PostgrestClient(
            url: configuration.url.appending(path: "rest/v1"),
            headers: ["apikey": configuration.anonKey, "Authorization": "Bearer \(session.accessToken)"],
            logger: nil
        )
    }
}
