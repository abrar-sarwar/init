import Foundation

// The reward catalog (ADR 0018): every cosmetic Milo or a profile can earn, where it comes from, how
// rare it is and what to say about it before it is owned.
//
// It is the single list the grant service, the wardrobe and the server seed read. The drawable items
// themselves still live in `CosmeticCatalog` (so existing outfits, selections and persisted looks keep
// working unchanged); `RewardCatalog.standard` is built from it plus authored copy, and tests pin the
// two together: every earnable cosmetic has a definition, every achievement `rewardID` resolves, and
// every wardrobe reward resolves to a layer the design system can draw.
//
// There is deliberately no purchase source. Rewards come from achievements, consistency, growth
// milestones, seasons and campaigns, never from money and never from time spent in the app.

public enum RewardSource: Sendable, Hashable {
    case achievement(AchievementID)
    /// A circle achievement (ADR 0023) the person took part in. The server checks it with `claim_circle_member_reward`
    /// (a current member with at least three kept days in a qualifying commitment); `claim_reward` never grants it.
    case circleAchievement(AchievementID)
    case consistency(CostumeTrackID)
    /// Milo reached this growth stage (`MiloGrowthStage.number`).
    case milestone(stage: Int)
    case seasonal(name: String)
    /// A featured challenge or campaign.
    case campaign(String)

    /// Stable text used in grant keys and on the server: `achievement:locked-in`, `track:gym`, `growth:4`.
    public var key: String {
        switch self {
        case let .achievement(id), let .circleAchievement(id): "achievement:\(id.rawValue)"
        case let .consistency(track): "track:\(track.rawValue)"
        case let .milestone(stage): "growth:\(stage)"
        case let .seasonal(name): "season:\(name.lowercased().split(separator: " ").first.map(String.init) ?? name.lowercased())"
        case let .campaign(name): "campaign:\(Self.slug(name))"
        }
    }

    /// `achievement`, `track`, `growth`, `season` or `campaign`.
    public var kind: String {
        String(key.split(separator: ":", maxSplits: 1).first ?? "")
    }

    /// The part after the kind: an achievement id, a track id, a stage number, a season, a campaign slug.
    public var reference: String {
        String(key.split(separator: ":", maxSplits: 1).last ?? "")
    }

    static func slug(_ text: String) -> String {
        let words = text.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).prefix(5)
        return words.joined(separator: "-")
    }

    /// Whether the server can validate this source against its own tables (`user_achievements`). The
    /// others (consistency days, growth) are derived from data that stays on the device.
    public var isServerValidatable: Bool {
        switch self {
        case .achievement, .circleAchievement: true
        default: false
        }
    }
}

/// Where a reward is worn or shown.
public enum RewardKind: Sendable, Hashable {
    /// Something Milo wears or stands in front of (hats, shoes, accessories, faces, backdrops, outfits,
    /// seasonal decorations; a decoration is also what a circle's pod can wear).
    case wardrobe(CosmeticSlot)
    case profileFrame
    case profileBanner

    public var slotName: String {
        switch self {
        case let .wardrobe(slot): slot.rawValue
        case .profileFrame: "profileframe"
        case .profileBanner: "profilebanner"
        }
    }

    public var title: String {
        switch self {
        case let .wardrobe(slot): slot.title
        case .profileFrame: "Profile frames"
        case .profileBanner: "Profile banners"
        }
    }
}

public struct RewardDefinition: Identifiable, Sendable, Hashable {
    /// `"<slot>:<item id>"`, the same text as `CosmeticRef.description` and `AchievementDefinition.rewardID`.
    public let id: String
    public let kind: RewardKind
    public let itemID: String
    public let name: String
    public let rarity: AchievementRarity
    public let source: RewardSource
    /// One warm sentence shown with the preview. Never a comparison, never a pressure.
    public let previewCopy: String
    /// What it takes, in words. Shown on a locked item.
    public let requirement: String

    /// The wardrobe reference, when this is something Milo wears.
    public var ref: CosmeticRef? {
        if case let .wardrobe(slot) = kind {
            return CosmeticRef(slot, itemID)
        }
        return nil
    }

    public func grantKey() -> String {
        RewardCatalog.grantKey(rewardID: id, source: source)
    }

    /// Whether other people can see this when it is worn on a profile: only what the server verified (an achievement it
    /// checked itself, or a circle achievement the person took part in). Growth and consistency are worked out on the
    /// device, which the server cannot check, so those stay private to the owner.
    public var isShownToOthers: Bool {
        switch kind {
        case .profileFrame, .profileBanner: source.isServerValidatable
        case .wardrobe: false
        }
    }

    /// The short honest line shown on a profile frame or banner: who sees it. `nil` for wardrobe items.
    public var audienceLabel: String? {
        switch kind {
        case .profileFrame, .profileBanner: isShownToOthers ? "Others can see this one" : "Only you see this one"
        case .wardrobe: nil
        }
    }
}

public struct RewardCatalog: Sendable {
    public let definitions: [RewardDefinition]

    public init(definitions: [RewardDefinition]) {
        self.definitions = definitions
    }

    public static func grantKey(rewardID: String, source: RewardSource) -> String {
        "grant:\(rewardID):\(source.key)"
    }

    public func definition(_ rewardID: String) -> RewardDefinition? {
        definitions.first { $0.id == rewardID }
    }

    public func definition(for ref: CosmeticRef) -> RewardDefinition? {
        definition(ref.description)
    }

    public func rewards(for kind: RewardKind) -> [RewardDefinition] {
        definitions.filter { $0.kind == kind }
    }

    public func rewards(forAchievement id: AchievementID) -> [RewardDefinition] {
        definitions.filter { $0.source == .achievement(id) }
    }

    public func rewards(forCircleAchievement id: AchievementID) -> [RewardDefinition] {
        definitions.filter { $0.source == .circleAchievement(id) }
    }

    public func rewards(forTrack track: CostumeTrackID) -> [RewardDefinition] {
        definitions.filter { $0.source == .consistency(track) }
    }

    /// Every reward given at `stage` exactly.
    public func rewards(forGrowthStage stage: Int) -> [RewardDefinition] {
        definitions.filter { $0.source == .milestone(stage: stage) }
    }

    /// Rewards of the profile kinds, which live in the inventory rather than in Milo's look.
    public var profileRewards: [RewardDefinition] {
        definitions.filter { $0.kind == .profileFrame || $0.kind == .profileBanner }
    }
}

// MARK: Standard catalog

public extension RewardCatalog {
    /// Authored copy per reward id. Every earnable item must have an entry (a test enforces it).
    static let previewCopy: [String: String] = [
        // Existing rewards
        "hat:crown": "For the first time you showed up. Wear it whenever.",
        "hat:party": "Quiet focus deserves a little fanfare.",
        "outfit:astronaut": "Seven days of progress, ready for lift-off.",
        "accessory:sunglasses": "Cool enough for any circle.",
        "outfit:cowboy": "Saddle up. Your first challenge awaits.",
        "accessory:medal": "For moving the whole pod forward.",
        "background:night": "A quiet sky for someone who finishes things.",
        "background:stage": "A spotlight from a featured challenge.",
        // Consistency outfits (thirty days on a goal in the area)
        "outfit:gym": "Thirty days of showing up at the gym.",
        "outfit:scholar": "Thirty days of study, in the proper outfit.",
        "outfit:programmer": "Thirty days of code, hoodie included.",
        "outfit:sleepy": "Thirty days of good rest. Pyjamas earned.",
        "outfit:explorer": "Thirty days out in the world.",
        "outfit:chef": "Thirty days in the kitchen.",
        "outfit:musician": "Thirty days of practice, ready to play.",
        "outfit:runner": "Thirty days of miles, with a bib.",
        "outfit:bookworm": "Thirty days of pages, cardigan and all.",
        "outfit:photographer": "Thirty days behind the lens.",
        "outfit:artist": "Thirty days of making things.",
        "outfit:linguist": "Thirty days of another language.",
        "outfit:founder": "Thirty days of building something of your own.",
        // New achievement rewards
        "hat:laurel": "A hundred completions, worn like an old champion.",
        "hat:canopy": "A year of showing up, growing right out of Milo's head.",
        "hat:gradcap": "A hundred hours of focus, formally recognised.",
        "hat:frostcap": "Green in the cold. Frost on top.",
        "hat:tulip": "A tulip that came up when you did.",
        "hat:acorn": "A little cap for a good harvest.",
        "accessory:ember": "A small flame for thirty days in a row.",
        "accessory:podpin": "A pod pin for finishing together.",
        "accessory:sweatband": "Fifty days of work, with the headband to prove it.",
        "accessory:charm": "A charm from Milo, to you.",
        "accessory:lei": "Long summer days, one flower at a time.",
        "shoes:hikers": "Built for a hundred kilometres and then some.",
        "shoes:trailblazers": "Quick shoes for a lot of steps.",
        "background:summit": "The view from a thousand flights up.",
        "background:firstlight": "The light you were here for, right at the start.",
        "background:garden": "A full garden for a full year.",
        "decoration:fireflies": "Little lights for a circle you were there for from day one.",
        "expression:proud": "Milo's proud face, for seven scheduled days in a row.",
        "expression:waving": "A friendly hello, for coming back.",
        // Growth rewards
        "expression:relaxed": "A calm, easy look from a growing friend.",
        "decoration:lanterns": "Warm lanterns for a Milo who has grown into a sapling.",
        "profileframe:leaf": "A leafy ring around your picture.",
        "profileframe:bloom": "A ring of blossoms for a blooming Milo.",
        "profilebanner:meadow": "A soft meadow behind your name.",
        "profilebanner:grove": "A whole grove behind your name.",
        // Verified by the server, so other people can see them
        "profileframe:finisher": "A laurel ring for seeing a challenge through with others.",
        "profilebanner:podpower": "A burst of pods behind your name, for finishing together.",
        "profileframe:steadymonth": "A ring of linked leaves, for a month your circle kept steady.",
        "profilebanner:steadyweek": "A row of pods behind your name, for a steady week together.",
        // Seasonal decorations
        "outfit:winter": "Cosy for the cold months.",
        "decoration:blossoms": "Spring petals drifting by.",
        "decoration:sunshine": "Summer light and sparkles.",
        "decoration:leaves": "Autumn leaves, falling gently.",
        "decoration:snow": "Soft snowfall for winter.",
    ]

    /// Profile frames and banners, which are not part of Milo's look.
    private static let profileItems: [RewardDefinition] = [
        RewardDefinition(
            id: "profileframe:leaf", kind: .profileFrame, itemID: "leaf", name: "Leaf frame", rarity: .uncommon,
            source: .milestone(stage: 3), previewCopy: previewCopy["profileframe:leaf"] ?? "",
            requirement: "Help Milo grow to Seedling."
        ),
        RewardDefinition(
            id: "profileframe:bloom", kind: .profileFrame, itemID: "bloom", name: "Bloom frame", rarity: .epic,
            source: .milestone(stage: 5), previewCopy: previewCopy["profileframe:bloom"] ?? "",
            requirement: "Help Milo grow to Blooming."
        ),
        RewardDefinition(
            id: "profilebanner:meadow", kind: .profileBanner, itemID: "meadow", name: "Meadow banner", rarity: .rare,
            source: .milestone(stage: 4), previewCopy: previewCopy["profilebanner:meadow"] ?? "",
            requirement: "Help Milo grow to Sapling."
        ),
        RewardDefinition(
            id: "profilebanner:grove", kind: .profileBanner, itemID: "grove", name: "Grove banner", rarity: .legendary,
            source: .milestone(stage: 6), previewCopy: previewCopy["profilebanner:grove"] ?? "",
            requirement: "Help Milo grow to Grove."
        ),
        // Server-verified: other people can see these (migration 0027).
        RewardDefinition(
            id: "profileframe:finisher", kind: .profileFrame, itemID: "finisher", name: "Finisher frame", rarity: .uncommon,
            source: .achievement(.challengeFinisher), previewCopy: previewCopy["profileframe:finisher"] ?? "",
            requirement: "Finisher: see a challenge through to the end, with at least one other person contributing."
        ),
        RewardDefinition(
            id: "profilebanner:podpower", kind: .profileBanner, itemID: "podpower", name: "Pod Power banner", rarity: .rare,
            source: .achievement(.podPower), previewCopy: previewCopy["profilebanner:podpower"] ?? "",
            requirement: "Pod Power: complete a collective challenge with your circle, with at least two people contributing."
        ),
        RewardDefinition(
            id: "profileframe:steadymonth", kind: .profileFrame, itemID: "steadymonth", name: "Steady month frame",
            rarity: .rare, source: .circleAchievement(AchievementID("circle-steady-month")),
            previewCopy: previewCopy["profileframe:steadymonth"] ?? "",
            requirement: "Your circle keeps a steady rhythm for thirty days, and you keep a shared commitment on at least three of them."
        ),
        RewardDefinition(
            id: "profilebanner:steadyweek", kind: .profileBanner, itemID: "steadyweek", name: "Steady week banner",
            rarity: .uncommon, source: .circleAchievement(AchievementID("circle-steady-week")),
            previewCopy: previewCopy["profilebanner:steadyweek"] ?? "",
            requirement: "Your circle keeps a steady rhythm for seven days, and you keep a shared commitment on at least three of them."
        ),
    ]

    /// Wardrobe slots whose items are free, local rewards that never reach the server: Milo's First Leaf
    /// (given by finishing onboarding, see `FirstLeaf`) is granted and equipped on the device, so it has no
    /// reward definition, no server seed row and no claim. It is still in `CosmeticCatalog`, so the wardrobe
    /// lists it, `sanitized` keeps it only while owned, and a look wearing it is shareable (it is not health data).
    static let localOnlySlots: Set<CosmeticSlot> = [.headLeaf]

    /// Every earnable cosmetic in `cosmetics`, plus the profile items.
    static func build(from cosmetics: CosmeticCatalog, tracks: CostumeTrackCatalog = .standard) -> RewardCatalog {
        var result: [RewardDefinition] = []
        for item in cosmetics.items where !item.isDefault && !localOnlySlots.contains(item.slot) {
            let source: RewardSource
            let rarity: AchievementRarity
            switch item.unlock {
            case .free:
                continue
            case let .achievement(id):
                source = .achievement(id)
                rarity = AchievementCatalog.definition(id)?.rarity ?? .common
            case let .consistency(track):
                source = .consistency(track)
                rarity = .uncommon
            case let .growth(stage):
                source = .milestone(stage: stage)
                rarity = stage >= 5 ? .epic : (stage >= 4 ? .rare : .uncommon)
            case let .seasonal(_, name):
                source = .seasonal(name: name)
                rarity = .uncommon
            case let .reward(description):
                source = .campaign(description)
                rarity = .rare
            }
            let id = item.ref.description
            let requirement: String = switch source {
            case let .circleAchievement(achievement):
                CircleAchievementCatalog.definition(achievement).map { "\($0.title): \($0.detail)" } ?? "Earned with your circle."
            case let .achievement(achievement):
                AchievementCatalog.copy(for: achievement).map { "\($0.title): \($0.detail)" } ?? "Earned through an achievement."
            case let .consistency(track):
                tracks.track(track)?.requirement ?? "Build \(ConsistencyEngine.requiredDays) days of consistency."
            case let .milestone(stage):
                "Help Milo grow to \(MiloGrowthStage.stage(number: stage)?.name ?? "stage \(stage)")."
            case let .seasonal(name):
                "Comes back in \(name)."
            case let .campaign(text):
                text
            }
            result.append(RewardDefinition(
                id: id, kind: .wardrobe(item.slot), itemID: item.id, name: item.name, rarity: rarity, source: source,
                previewCopy: previewCopy[id] ?? "", requirement: requirement
            ))
        }
        return RewardCatalog(definitions: result + profileItems)
    }

    static let standard = RewardCatalog.build(from: .standard)
}
