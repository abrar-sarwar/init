import Foundation
import InItCore
import Testing
@testable import InItSupabase

@Suite("Beta report rows")
struct BetaReportingRowTests {
    @Test("a screenshot lives under the sender's own lower-case folder, as 0043's storage policy requires")
    func screenshotPath() {
        let user = UserID()
        let report = UUID()
        let path = SupabaseBetaReporting.screenshotPath(user: user, report: report)
        #expect(path.hasPrefix(user.rawValue.uuidString.lowercased() + "/"))
        #expect(path == path.lowercased())
        #expect(path.hasSuffix(".jpg"))
    }

    @Test("feedback rows carry the device details and nothing else about the person")
    func feedbackRow() throws {
        let user = UserID()
        let context = DeviceContext(appVersion: "0.1.0", build: "7", osVersion: "iOS 18.2", deviceModel: "iPhone15,3")
        let row = SupabaseBetaReporting.row(FeedbackReport(kind: .bug, message: "hi", context: context), user: user, screenshotPath: nil)
        let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(row)) as? [String: Any]
        #expect(Set(json?.keys ?? [:].keys) == [
            "id", "user_id", "kind", "message", "app_version", "build", "os_version", "device_model", "screenshot_path",
        ] || Set(json?.keys ?? [:].keys) == ["id", "user_id", "kind", "message", "app_version", "build", "os_version", "device_model"])
        #expect(json?["kind"] as? String == "bug")
    }
}
