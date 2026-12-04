import Foundation
import InItCore
import Observation

/// Send feedback: what kind, a note, an optional screenshot. The device details that go with it are shown first.
@MainActor
@Observable
public final class FeedbackViewModel {
    public enum Phase: Equatable, Sendable {
        case editing
        case sending
        case sent
    }

    public var kind: FeedbackKind = .bug
    public var message = ""
    public private(set) var screenshot: Data?
    public private(set) var phase: Phase = .editing
    public private(set) var errorMessage: String?

    public let context: DeviceContext
    private let service: (any FeedbackSubmitting)?
    private let user: UserID?
    /// One id per note, so pressing Send again after a lost response doesn't file it twice.
    private var reportID = UUID()

    public init(service: (any FeedbackSubmitting)?, user: UserID?, context: DeviceContext) {
        self.service = service
        self.user = user
        self.context = context
    }

    public var isAvailable: Bool {
        service != nil && user != nil
    }

    public var trimmedMessage: String {
        message.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public var canSend: Bool {
        isAvailable && phase == .editing && !trimmedMessage.isEmpty && trimmedMessage.count <= FeedbackReport.maximumLength
    }

    public func attach(_ jpeg: Data?) {
        screenshot = jpeg
        reportID = UUID()
    }

    public func send() async {
        guard phase == .editing else { return }
        guard let service, let user else {
            errorMessage = FeedbackError.notSignedIn.errorDescription
            return
        }
        guard !trimmedMessage.isEmpty else {
            errorMessage = FeedbackError.empty.errorDescription
            return
        }
        guard trimmedMessage.count <= FeedbackReport.maximumLength else {
            errorMessage = FeedbackError.tooLong.errorDescription
            return
        }
        phase = .sending
        errorMessage = nil
        do {
            try await service.submit(
                FeedbackReport(id: reportID, kind: kind, message: trimmedMessage, context: context, screenshot: screenshot),
                from: user
            )
            phase = .sent
        } catch {
            phase = .editing
            errorMessage = (error as? FeedbackError ?? .failed).errorDescription
        }
    }

    /// Start a new note after one was sent.
    public func reset() {
        message = ""
        screenshot = nil
        errorMessage = nil
        reportID = UUID()
        phase = .editing
    }
}
