import Foundation
import InItCore
import InItFixtures
import Testing
@testable import InItFeatures

@MainActor
@Suite("Settings › Support: Help and Report a problem")
struct SupportRowsTests {
    private func model(url: URL?, email: String?) -> SettingsViewModel {
        var deps = AppDependencies.preview
        deps.buildInfo = BuildInfo(
            environmentName: "development", isDevelopment: true, version: "1.2.3", build: "45",
            backendDescription: "Offline fixtures", supportURL: url, supportEmail: email
        )
        return SettingsViewModel(dependencies: deps, hasSession: true)
    }

    private func rows(_ model: SettingsViewModel) -> [SettingsViewModel.Row] {
        model.sections.flatMap(\.rows)
    }

    @Test("Both rows are hidden while the owner has not set a help page or an address")
    func hiddenWhenUnset() {
        let rows = rows(model(url: nil, email: nil))
        #expect(!rows.contains(.help) && !rows.contains(.reportProblem))
        #expect(rows.contains(.replayTour) && rows.contains(.version), "the rest of Support is still there")
    }

    @Test("Each row is shown when its own value is set")
    func shownWhenSet() throws {
        let help = try #require(URL(string: "https://help.example.com"))
        #expect(rows(model(url: help, email: nil)).contains(.help))
        #expect(!rows(model(url: help, email: nil)).contains(.reportProblem))
        let both = rows(model(url: help, email: "support@example.com"))
        #expect(both.contains(.help) && both.contains(.reportProblem))
        let supportRows = model(url: help, email: "support@example.com").sections.first { $0.section == .support }?.rows
        #expect(supportRows == [.help, .reportProblem, .replayTour, .version])
    }

    @Test("The report carries only the version, build, iOS version and device model")
    func reportBody() throws {
        let report = ProblemReport(appVersion: "1.2.3", build: "45", systemVersion: "26.1.0", deviceModel: "iPhone17,3")
        let fields = report.body.split(separator: "\n").filter { $0.contains(": ") }.map { String($0.split(separator: ":")[0]) }
        #expect(fields == ["App version", "Build", "iOS version", "Device model"])
        #expect(report.body.contains("App version: 1.2.3") && report.body.contains("Build: 45"))
        #expect(report.body.contains("iOS version: 26.1.0") && report.body.contains("Device model: iPhone17,3"))
        #expect(ProblemReport.subject == "InIt problem report")

        // Built from the running app: nothing about the person, even with a signed-in profile around.
        let model = model(url: nil, email: "support@example.com")
        let live = model.problemReport
        #expect(live.appVersion == "1.2.3" && live.build == "45")
        #expect(!live.deviceModel.isEmpty && !live.systemVersion.isEmpty)
        let me = DevelopmentFixtures.currentUserID
        for personal in [me.description, me.rawValue.uuidString, "@", "Health", "log"] {
            #expect(!live.body.contains(personal), "\(personal) must not appear in the report")
        }

        let mailto = try #require(live.mailtoURL(to: "support@example.com"))
        let components = try #require(URLComponents(url: mailto, resolvingAgainstBaseURL: false))
        #expect(components.scheme == "mailto" && components.path == "support@example.com")
        #expect(components.queryItems?.first { $0.name == "subject" }?.value == ProblemReport.subject)
        #expect(components.queryItems?.first { $0.name == "body" }?.value == live.body)
    }
}
