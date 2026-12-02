import Foundation

/// Break and end-of-session notifications for a focus session. The app asks for permission only when someone starts a session
/// and turns reminders on, never at launch.
public protocol FocusNotifying: Sendable {
    func schedule(_ notifications: [FocusNotification]) async
    func cancelAll() async
}

public struct FocusNotification: Sendable, Hashable {
    public enum Kind: String, Sendable { case breakStarts, focusResumes, sessionEnds }
    public let id: String
    public let kind: Kind
    public let at: Date
    public let title: String
    public let body: String

    public init(id: String, kind: Kind, at: Date, title: String, body: String) {
        self.id = id
        self.kind = kind
        self.at = at
        self.title = title
        self.body = body
    }
}
