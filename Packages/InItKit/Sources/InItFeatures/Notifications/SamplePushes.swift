#if DEBUG && canImport(UIKit)
    import Foundation
    import InItCore
    import InItNotificationUI
    import OSLog
    import UserNotifications

    /// Debug only, clearly labelled samples: the same payloads `send-push` builds, run through the same enrichment as the
    /// notification service extension (`NotificationEnricher`), then scheduled as local notifications a few seconds
    /// ahead, so the lock screen, banners, pictures and expanded views can be checked on a simulator, where simulated
    /// pushes skip service extensions. The names and photos are made up; nothing is sent to anyone.
    enum SamplePushes {
        static let logger = Logger(subsystem: "com.initapp.ios", category: "sample-push")
        struct Sample {
            let name: String
            let category: PushPayload.Category
            let kind: NotificationKind
            let title: String
            let body: String
            let fields: [String: Any]
        }

        /// The development fixtures' Maya and Morning Runners, so actions land on something real in the local backend.
        static let maya = "00000000-0000-4000-8000-000000000002"
        static let circle = "20000000-0000-4000-8000-000000000001"
        /// A stock photo service, standing in for a profile picture.
        static let samplePhoto = "https://picsum.photos/id/1027/300/300"

        static var all: [Sample] {
            [
                Sample(
                    name: "friend-photo", category: .friendRequest, kind: .friendRequest,
                    title: "Maya sent you a friend request.", body: "Accept to see each other's progress.",
                    fields: ["actor_id": maya, "actor_name": "Maya Chen", "actor_avatar": samplePhoto, "link": "initapp://friends"]
                ),
                // An unreachable picture: the initials must appear instead, without delay or error.
                Sample(
                    name: "friend-offline", category: .friendRequest, kind: .friendRequest,
                    title: "Jordan sent you a friend request.", body: "Say yes and you'll see each other's progress.",
                    fields: [
                        "actor_id": maya, "actor_name": "Jordan Lee", "actor_avatar": "https://127.0.0.1:9/unreachable.png",
                        "link": "initapp://friends",
                    ]
                ),
                Sample(
                    name: "invite", category: .circleInvite, kind: .circleInvitation,
                    title: "You're invited to Morning reading.", body: "Same goal. Different people.",
                    fields: [
                        "actor_id": maya, "actor_name": "Maya Chen", "circle_id": circle, "circle_name": "Book Club",
                        "circle_art": ["kind": "emblem", "emblem": "book", "bg": "forest", "fg": "cream"],
                        "link": "initapp://circle/\(circle)",
                    ]
                ),
                Sample(
                    name: "progress", category: .progress, kind: .milestone,
                    title: "Run club is halfway there.", body: "Your people are making progress.",
                    fields: [
                        "circle_id": circle, "circle_name": "Run club",
                        "circle_art": ["kind": "initials", "initials": "RC", "bg": "forest", "fg": "pea"],
                        "progress": ["done": 50, "total": 100, "label": "of the goal"], "link": "initapp://circle/\(circle)",
                    ]
                ),
                Sample(
                    name: "achievement", category: .achievement, kind: .achievement,
                    title: "Seven days of showing up.", body: "That's another one done.",
                    fields: ["artwork": "first-light", "rarity": "epic", "link": "initapp://achievements"]
                ),
                Sample(
                    name: "reminder", category: .reminder, kind: .goalReminder,
                    title: "Morning run", body: "One more session this week.",
                    fields: ["milo": "happy", "progress": ["done": 2, "total": 3, "label": "this week"], "link": "initapp://today"]
                ),
                Sample(
                    name: "message", category: .message, kind: .directMessage,
                    title: "Maya sent you a message.", body: "Tap to read it.",
                    fields: ["actor_id": maya, "actor_name": "Maya Chen", "actor_avatar": samplePhoto, "link": "initapp://messages"]
                ),
                // Addressed to a different account than the one signed in: its actions must be refused.
                Sample(
                    name: "other-account", category: .friendRequest, kind: .friendRequest,
                    title: "Sam sent you a friend request.", body: "Accept to see each other's progress.",
                    fields: [
                        "actor_id": maya,
                        "actor_name": "Sam Ortiz",
                        "link": "initapp://friends",
                        "to": "99999999-9999-4999-8999-999999999999"
                    ]
                ),
                // Diagnostic: a picture on a category without the content extension.
                Sample(
                    name: "plain", category: .general, kind: .friendAccepted,
                    title: "Maya accepted your friend request.", body: "You can see each other's progress now.",
                    fields: ["actor_id": maya, "actor_name": "Maya Chen", "actor_avatar": samplePhoto, "link": "initapp://friends"]
                ),
                // Previews private: generic words, InIt's art, no name or face.
                Sample(
                    name: "message-private", category: .message, kind: .directMessage,
                    title: "New message", body: "Open InIt to read it.",
                    fields: ["actor_id": maya, "private": true, "link": "initapp://messages"]
                ),
            ]
        }

        /// Clears what's delivered, then schedules the named samples (all when empty), `delay` seconds ahead and a few seconds apart.
        static func schedule(_ names: [String] = [], recipient: UserID, delay: TimeInterval = 8, spacing: TimeInterval = 6) async {
            let chosen = names.isEmpty ? all : all.filter { names.contains($0.name) }
            // Debug only: everything delivered is cleared, so the lock screen shows only this run.
            let center = UNUserNotificationCenter.current()
            center.removeAllDeliveredNotifications()
            for (index, sample) in chosen.enumerated() {
                let content = UNMutableNotificationContent()
                content.title = sample.title
                content.body = sample.body
                content.sound = .default
                content.categoryIdentifier = sample.category.rawValue
                content.threadIdentifier = "sample|\(sample.name)"
                var info = sample.fields
                info["v"] = PushPayload.version
                info["id"] = UUID().uuidString.lowercased()
                info["kind"] = sample.kind.rawValue
                info["dedupe"] = "sample|\(sample.name)|\(UUID().uuidString)"
                if info["to"] == nil {
                    info["to"] = recipient.rawValue.uuidString.lowercased()
                }
                content.userInfo = [PushPayload.key: info]
                let enriched = await NotificationEnricher.enrich(content)
                let request = UNNotificationRequest(
                    identifier: "sample|\(sample.name)|\(UUID().uuidString)", content: enriched,
                    trigger: UNTimeIntervalNotificationTrigger(timeInterval: delay + spacing * Double(index), repeats: false)
                )
                do {
                    try await UNUserNotificationCenter.current().add(request)
                    logger.info("Sample \(sample.name, privacy: .public) scheduled with \(enriched.attachments.count) pictures")
                } catch {
                    logger.error("Sample \(sample.name, privacy: .public) not scheduled: \(error.localizedDescription, privacy: .public)")
                }
            }
        }

        /// `--ui-test-sample-pushes=friend-photo,invite` (or `all`).
        static var requested: [String]? {
            ProcessInfo.processInfo.arguments.first { $0.hasPrefix("--ui-test-sample-pushes=") }
                .map { String($0.dropFirst("--ui-test-sample-pushes=".count)) }
                .map { $0 == "all" ? [] : $0.split(separator: ",").map(String.init) }
        }
    }
#endif
