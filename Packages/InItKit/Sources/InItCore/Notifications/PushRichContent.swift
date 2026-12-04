import Foundation

/// What a push carries beyond its text, for the picture and the expanded view outside the app. Read from the same `init`
/// dictionary as `PushPayload` (a contract with `send-push`, docs/NOTIFICATIONS_BACKEND.md):
///
/// ```json
/// "init": {..., "to": "<recipient>", "actor_avatar": "https://...", "circle_image": "https://...",
///          "circle_art": {"kind": "emblem", "emblem": "...", "bg": "...", "fg": "...", "pattern": "...", "initials": "RC"},
///          "artwork": "first-light", "rarity": "epic", "progress": {"done": 3, "total": 5, "label": "this week"},
///          "milo": "cheering", "private": false}
/// ```
///
/// Every field is optional and checked: pictures only over HTTPS, progress only when it makes sense, and when `private` is
/// set (sensitive previews are off) nothing that names or shows a person is used.
public struct PushRichContent: Sendable, Hashable {
    public struct Progress: Sendable, Hashable {
        public let done: Int
        public let total: Int
        public let label: String

        public init?(done: Int, total: Int, label: String) {
            guard total > 0, total <= 10_000, done >= 0 else { return nil }
            self.done = min(done, total)
            self.total = total
            self.label = String(label.prefix(40))
        }

        public var fraction: Double {
            Double(done) / Double(total)
        }
    }

    /// Who the push was sent to. An action is only taken when this is the person signed in now.
    public var recipient: UserID?
    public var actorName: String?
    public var actorAvatar: URL?
    public var circleName: String?
    public var circleImage: URL?
    public var circleIdentity: CircleIdentity?
    public var achievementArtworkID: String?
    public var rarity: String?
    public var progress: Progress?
    public var miloMood: MiloMood?
    /// Sensitive previews are off: show no names, faces or private details, only InIt's own art.
    public var isPrivate: Bool

    public init(
        recipient: UserID? = nil, actorName: String? = nil, actorAvatar: URL? = nil, circleName: String? = nil,
        circleImage: URL? = nil, circleIdentity: CircleIdentity? = nil, achievementArtworkID: String? = nil,
        rarity: String? = nil, progress: Progress? = nil, miloMood: MiloMood? = nil, isPrivate: Bool = false
    ) {
        self.recipient = recipient
        self.actorName = actorName
        self.actorAvatar = actorAvatar
        self.circleName = circleName
        self.circleImage = circleImage
        self.circleIdentity = circleIdentity
        self.achievementArtworkID = achievementArtworkID
        self.rarity = rarity
        self.progress = progress
        self.miloMood = miloMood
        self.isPrivate = isPrivate
    }

    public init(userInfo: [AnyHashable: Any]) {
        let info = userInfo[PushPayload.key] as? [String: Any] ?? [:]
        let isPrivate = info["private"] as? Bool ?? false
        self.isPrivate = isPrivate
        recipient = (info["to"] as? String).flatMap(UUID.init(uuidString:)).map(UserID.init)
        achievementArtworkID = Self.token(info["artwork"])
        rarity = Self.token(info["rarity"])
        miloMood = (info["milo"] as? String).flatMap(MiloMood.init(rawValue:))
        if let raw = info["progress"] as? [String: Any], let done = raw["done"] as? Int, let total = raw["total"] as? Int {
            progress = Progress(done: done, total: total, label: raw["label"] as? String ?? "")
        }
        // Names and pictures of people and circles are left out entirely when previews are private.
        guard !isPrivate else { return }
        actorName = Self.text(info["actor_name"])
        circleName = Self.text(info["circle_name"])
        actorAvatar = Self.secureURL(info["actor_avatar"])
        circleImage = Self.secureURL(info["circle_image"])
        if let art = info["circle_art"] as? [String: Any] {
            let kind = (art["kind"] as? String).flatMap(CircleIdentityKind.init(rawValue:)) ?? .default
            circleIdentity = CircleIdentity(
                kind: kind == .image && circleImage == nil ? .default : kind,
                imageURL: kind == .image ? circleImage : nil,
                emblemID: Self.token(art["emblem"]),
                backgroundColorID: Self.token(art["bg"]),
                foregroundColorID: Self.token(art["fg"]),
                patternID: Self.token(art["pattern"]),
                initials: Self.text(art["initials"]).map { String($0.prefix(3)) }
            )
        }
    }

    /// The `init` keys for a notification the device schedules itself.
    public var userInfoFields: [String: Any] {
        var fields: [String: Any] = [:]
        if let recipient {
            fields["to"] = recipient.rawValue.uuidString.lowercased()
        }
        if let progress {
            fields["progress"] = ["done": progress.done, "total": progress.total, "label": progress.label]
        }
        if let miloMood {
            fields["milo"] = miloMood.rawValue
        }
        if let achievementArtworkID {
            fields["artwork"] = achievementArtworkID
        }
        if let rarity {
            fields["rarity"] = rarity
        }
        if isPrivate {
            fields["private"] = true
        }
        return fields
    }

    /// Only HTTPS, only a real host, nothing absurdly long. Anything else is ignored, never fetched.
    static func secureURL(_ value: Any?) -> URL? {
        guard let text = value as? String, text.count <= 2048, let url = URL(string: text),
              url.scheme?.lowercased() == "https", let host = url.host, !host.isEmpty, url.user == nil
        else { return nil }
        return url
    }

    static func text(_ value: Any?) -> String? {
        guard let text = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return String(text.prefix(80))
    }

    /// Identifiers from our own catalogues: short, plain characters.
    static func token(_ value: Any?) -> String? {
        guard let text = value as? String, (1 ... 64).contains(text.count),
              text.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") })
        else { return nil }
        return text
    }
}
