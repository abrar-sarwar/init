import Foundation
import InItCore
import Testing
@testable import InItFeatures

private actor ScriptedFeedback: FeedbackSubmitting {
    var received: [FeedbackReport] = []
    var result: Result<Void, FeedbackError> = .success(())

    func script(_ result: Result<Void, FeedbackError>) {
        self.result = result
    }

    func submit(_ report: FeedbackReport, from user: UserID) async throws {
        received.append(report)
        try result.get()
    }
}

private actor MemoryQueue: DiagnosticsQueueStoring {
    var reports: [DiagnosticReport] = []
    func load() async -> [DiagnosticReport] {
        reports
    }

    func save(_ reports: [DiagnosticReport]) async {
        self.reports = reports
    }
}

private actor ScriptedUploader: DiagnosticsUploading {
    var uploaded: [DiagnosticReport] = []
    var failing = false
    func setFailing(_ value: Bool) {
        failing = value
    }

    func upload(_ reports: [DiagnosticReport], from user: UserID?) async throws {
        if failing {
            throw URLError(.notConnectedToInternet)
        }
        uploaded += reports
    }
}

@MainActor
@Suite("Beta feedback and diagnostics")
struct BetaFeedbackTests {
    let context = DeviceContext(appVersion: "0.1.0", build: "7", osVersion: "iOS 18.2", deviceModel: "iPhone15,3")

    @Test("feedback is sent with the device details shown to the person, then confirmed")
    func sends() async {
        let service = ScriptedFeedback()
        let model = FeedbackViewModel(service: service, user: UserID(), context: context)
        model.kind = .confusing
        model.message = "  The weekly ring confused me  "
        await model.send()
        #expect(model.phase == .sent)
        let sent = await service.received
        #expect(sent.count == 1)
        #expect(sent[0].message == "The weekly ring confused me")
        #expect(sent[0].kind == .confusing)
        #expect(sent[0].context == context)
    }

    @Test("an empty note can't be sent; a failure keeps the note and retries with the same id")
    func failureKeepsNote() async {
        let service = ScriptedFeedback()
        let model = FeedbackViewModel(service: service, user: UserID(), context: context)
        model.message = "   "
        #expect(!model.canSend)
        model.message = "Crashed when I opened circles"
        await service.script(.failure(.offline))
        await model.send()
        #expect(model.phase == .editing)
        #expect(model.message == "Crashed when I opened circles")
        #expect(model.errorMessage == FeedbackError.offline.errorDescription)
        await service.script(.success(()))
        await model.send()
        let ids = await service.received.map(\.id)
        #expect(ids.count == 2 && ids[0] == ids[1], "a retry must not file a second report")
    }

    @Test("without a signed-in user or service, feedback isn't offered")
    func unavailable() {
        #expect(!FeedbackViewModel(service: nil, user: UserID(), context: context).isAvailable)
        #expect(!FeedbackViewModel(service: ScriptedFeedback(), user: nil, context: context).isAvailable)
    }

    @Test("diagnostics wait on the device until someone is signed in, survive a failed upload, then go")
    func diagnosticsQueue() async {
        let queue = MemoryQueue()
        let uploader = ScriptedUploader()
        let reporter = DiagnosticsReporter(uploader: uploader, queue: queue, context: context)
        await reporter.record(.crash, area: "metrickit.crash", detail: "{}")
        #expect(await reporter.pendingCount() == 1, "no user yet")
        await uploader.setFailing(true)
        await reporter.setUser(UserID())
        #expect(await reporter.pendingCount() == 1, "kept after a failed upload")
        await uploader.setFailing(false)
        await reporter.flush()
        #expect(await reporter.pendingCount() == 0)
        #expect(await uploader.uploaded.map(\.area) == ["metrickit.crash"])
    }

    @Test("a crash loop can't fill the phone: only the newest reports are kept")
    func capped() async {
        let reporter = DiagnosticsReporter(uploader: nil, queue: MemoryQueue(), context: context)
        for index in 0 ..< DiagnosticsReporter.maximumQueued + 10 {
            await reporter.record(.error, area: "test", detail: "\(index)")
        }
        #expect(await reporter.pendingCount() == DiagnosticsReporter.maximumQueued)
    }

    @Test("an error is reported as its type and case, never its message")
    func labels() {
        let label = SessionController.label(AuthError.unavailable(reason: "friend@example.com was rejected"))
        #expect(!label.contains("example.com"))
        #expect(label.contains("unavailable"))
    }
}
