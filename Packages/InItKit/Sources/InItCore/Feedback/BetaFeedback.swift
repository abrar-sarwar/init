import Foundation

/// What the app says about itself in a feedback or diagnostic report. Nothing personal: no account details, no
/// tokens, no goal content, no Health data. Shown to the person before they send feedback.
public struct DeviceContext: Sendable, Hashable, Codable {
    public let appVersion: String
    public let build: String
    public let osVersion: String
    public let deviceModel: String

    public init(appVersion: String, build: String, osVersion: String, deviceModel: String) {
        self.appVersion = appVersion
        self.build = build
        self.osVersion = osVersion
        self.deviceModel = deviceModel
    }

    /// "InIt 0.1.0 (12) · iOS 18.2 · iPhone15,3"
    public var summary: String {
        "InIt \(appVersion) (\(build)) · \(osVersion) · \(deviceModel)"
    }
}

public enum FeedbackKind: String, Sendable, Hashable, Codable, CaseIterable, Identifiable {
    case bug
    case idea
    case confusing
    case experience

    public var id: String {
        rawValue
    }

    public var title: String {
        switch self {
        case .bug: "Something's broken"
        case .idea: "An idea"
        case .confusing: "Something's confusing"
        case .experience: "How it's going"
        }
    }

    public var systemImage: String {
        switch self {
        case .bug: "ladybug"
        case .idea: "lightbulb"
        case .confusing: "questionmark.circle"
        case .experience: "bubble.left"
        }
    }
}

public struct FeedbackReport: Sendable, Hashable {
    public static let maximumLength = 4000

    /// Made on the device, so a retried send can't create a second report.
    public let id: UUID
    public let kind: FeedbackKind
    public let message: String
    public let context: DeviceContext
    /// A JPEG the person chose to attach, already downscaled.
    public let screenshot: Data?

    public init(id: UUID = UUID(), kind: FeedbackKind, message: String, context: DeviceContext, screenshot: Data? = nil) {
        self.id = id
        self.kind = kind
        self.message = message
        self.context = context
        self.screenshot = screenshot
    }
}

public enum FeedbackError: Error, Equatable, Sendable, LocalizedError {
    case empty
    case tooLong
    case notSignedIn
    case offline
    case failed

    public var errorDescription: String? {
        switch self {
        case .empty: "Write a few words first."
        case .tooLong: "That's a bit long. Keep it under \(FeedbackReport.maximumLength) characters."
        case .notSignedIn: "Sign in to send feedback."
        case .offline: "You're offline. Your note is still here; try again when you're connected."
        case .failed: "Couldn't send it. Your note is still here; try again."
        }
    }
}

public protocol FeedbackSubmitting: Sendable {
    func submit(_ report: FeedbackReport, from user: UserID) async throws
}

// MARK: - Diagnostics

public enum DiagnosticKind: String, Sendable, Hashable, Codable, CaseIterable {
    /// A crash report delivered by MetricKit (on the next launch after the crash).
    case crash
    case hang
    /// An error the app handled, recorded so the owner learns about it: a failed sync, a failed sign-in.
    case error
}

/// One diagnostic. `detail` is either MetricKit's own JSON (call stacks, no personal data) or a short
/// machine-written description. It never holds messages, emails, tokens or Health values.
public struct DiagnosticReport: Sendable, Hashable, Codable, Identifiable {
    public static let maximumDetailBytes = 200_000

    public let id: UUID
    public let kind: DiagnosticKind
    /// A short label: "goal-sync", "sign-in.google", "metrickit.crash".
    public let area: String
    public let detail: String
    public let context: DeviceContext
    public let occurredAt: Date

    public init(id: UUID = UUID(), kind: DiagnosticKind, area: String, detail: String, context: DeviceContext, occurredAt: Date) {
        self.id = id
        self.kind = kind
        self.area = String(area.prefix(64))
        self.detail = detail.utf8.count > Self.maximumDetailBytes ? String(
            decoding: Data(detail.utf8.prefix(Self.maximumDetailBytes)),
            as: UTF8.self
        ) : detail
        self.context = context
        self.occurredAt = occurredAt
    }
}

/// Where diagnostics are sent. Implementations must be best-effort and never throw into the caller's flow.
public protocol DiagnosticsUploading: Sendable {
    func upload(_ reports: [DiagnosticReport], from user: UserID?) async throws
}

/// Keeps diagnostics until they are sent (a crash report arrives at launch, often before sign-in or network).
public protocol DiagnosticsQueueStoring: Sendable {
    func load() async -> [DiagnosticReport]
    func save(_ reports: [DiagnosticReport]) async
}

public actor DiagnosticsReporter {
    /// Older reports are dropped beyond this, so a crash loop can't fill the phone.
    public static let maximumQueued = 50

    private let uploader: (any DiagnosticsUploading)?
    private let queue: any DiagnosticsQueueStoring
    public nonisolated let deviceContext: DeviceContext
    private let now: @Sendable () -> Date
    private var user: UserID?
    private var isSending = false

    public init(
        uploader: (any DiagnosticsUploading)?,
        queue: any DiagnosticsQueueStoring,
        context: DeviceContext,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.uploader = uploader
        self.queue = queue
        deviceContext = context
        self.now = now
    }

    public func setUser(_ user: UserID?) async {
        self.user = user
        await flush()
    }

    public func record(_ kind: DiagnosticKind, area: String, detail: String) async {
        await enqueue(DiagnosticReport(kind: kind, area: area, detail: detail, context: deviceContext, occurredAt: now()))
    }

    public func enqueue(_ report: DiagnosticReport) async {
        var pending = await queue.load()
        pending.append(report)
        if pending.count > Self.maximumQueued {
            pending.removeFirst(pending.count - Self.maximumQueued)
        }
        await queue.save(pending)
        await flush()
    }

    /// Sends what is queued. Diagnostics wait for a signed-in user: the server accepts them only from one.
    public func flush() async {
        guard let uploader, let user, !isSending else { return }
        let pending = await queue.load()
        guard !pending.isEmpty else { return }
        isSending = true
        defer { isSending = false }
        do {
            try await uploader.upload(pending, from: user)
            let sent = Set(pending.map(\.id))
            await queue.save(queue.load().filter { !sent.contains($0.id) })
        } catch {
            // Kept for the next launch or foreground.
        }
    }

    public func pendingCount() async -> Int {
        await queue.load().count
    }
}
