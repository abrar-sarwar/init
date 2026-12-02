import Foundation

/// The parts of Milo a user can change.
public enum CosmeticSlot: String, Sendable, Codable, CaseIterable, Identifiable {
    case bodyColor
    case outfit
    case hat
    case accessory
    case expression
    case shoes
    case background
    case decoration
    /// Milo's signature leaf. New accounts start without it and earn it ("The First Leaf").
    case headLeaf

    public var id: String {
        rawValue
    }

    public var title: String {
        switch self {
        case .outfit: "Outfits"
        case .bodyColor: "Colour"
        case .hat: "Hats"
        case .accessory: "Accessories"
        case .expression: "Face"
        case .shoes: "Shoes"
        case .background: "Backdrop"
        case .decoration: "Seasonal"
        case .headLeaf: "Leaf"
        }
    }

    public var symbolName: String {
        switch self {
        case .outfit: "tshirt"
        case .bodyColor: "paintpalette"
        case .hat: "graduationcap"
        case .accessory: "eyeglasses"
        case .expression: "face.smiling"
        case .shoes: "shoe"
        case .background: "photo"
        case .decoration: "snowflake"
        case .headLeaf: "leaf"
        }
    }

    /// The id that means "nothing chosen" for this slot.
    public var defaultID: String {
        switch self {
        case .bodyColor: "matcha"
        case .outfit: "classic"
        case .expression: "auto"
        case .hat, .accessory, .shoes, .background, .decoration, .headLeaf: "none"
        }
    }
}

/// Where on Milo an item sits. Two equipped items that share a region don't fit together.
public enum CosmeticRegion: String, Sendable, Codable, CaseIterable {
    case head
    case face
    case neck
    case torso
    case hand
    case feet
}

/// Slot + id, the unit of ownership.
public struct CosmeticRef: Hashable, Sendable, Codable, CustomStringConvertible {
    public let slot: CosmeticSlot
    public let id: String

    public init(_ slot: CosmeticSlot, _ id: String) {
        self.slot = slot
        self.id = id
    }

    public var description: String {
        "\(slot.rawValue):\(id)"
    }
}

/// How an item becomes the user's. There is deliberately no "purchase" case: every cosmetic is free.
public enum CosmeticUnlock: Sendable, Hashable {
    /// Owned by everyone from the start.
    case free
    case achievement(AchievementID)
    /// Earned with thirty days of consistency on goals in a costume track. Making a goal does not
    /// unlock it; keeping one does. Once issued it is in `owned` and stays there.
    case consistency(CostumeTrackID)
    /// Can be picked up during these calendar months (1...12); once picked up it stays.
    case seasonal(months: [Int], seasonName: String)
    /// Handed out by a challenge or campaign reward.
    case reward(description: String)
    /// Given when Milo grows to this stage (`MiloGrowthStage.number`). Growth comes from real,
    /// distinct completed periods, challenges and social milestones; it never decays.
    case growth(stage: Int)
}

public struct CosmeticItem: Identifiable, Sendable, Hashable {
    public let slot: CosmeticSlot
    public let id: String
    public let name: String
    public let unlock: CosmeticUnlock
    public let regions: Set<CosmeticRegion>

    public init(_ slot: CosmeticSlot, _ id: String, _ name: String, unlock: CosmeticUnlock = .free, regions: Set<CosmeticRegion> = []) {
        self.slot = slot
        self.id = id
        self.name = name
        self.unlock = unlock
        self.regions = regions
    }

    public var ref: CosmeticRef {
        CosmeticRef(slot, id)
    }

    public var isDefault: Bool {
        id == slot.defaultID
    }
}

public enum CosmeticState: Sendable, Hashable {
    case owned
    /// Not owned yet, but can be picked up right now (for example an in-season item).
    case available(note: String)
    case locked(requirement: String)

    public var isSelectable: Bool {
        switch self {
        case .owned, .available: true
        case .locked: false
        }
    }
}

/// Everything Milo can wear. Twelve named outfits plus the pieces that mix with them.
public struct CosmeticCatalog: Sendable {
    public let items: [CosmeticItem]

    public init(items: [CosmeticItem]) {
        self.items = items
    }

    public func items(in slot: CosmeticSlot) -> [CosmeticItem] {
        items.filter { $0.slot == slot }
    }

    public func item(_ slot: CosmeticSlot, _ id: String) -> CosmeticItem? {
        items.first { $0.slot == slot && $0.id == id }
    }

    // MARK: Ownership

    public func state(
        of item: CosmeticItem,
        owned: Set<CosmeticRef>,
        earned: Set<AchievementID>,
        now: Date,
        calendar: Calendar
    ) -> CosmeticState {
        if item.isDefault || owned.contains(item.ref) {
            return .owned
        }
        switch item.unlock {
        case .free:
            return .owned
        case let .achievement(id):
            if earned.contains(id) {
                return .owned
            }
            let achievement = AchievementCatalog.achievement(id)
            return .locked(requirement: achievement.map { "\($0.title): \($0.detail)" } ?? "Earned through an achievement.")
        case let .seasonal(months, seasonName):
            return months.contains(calendar.component(.month, from: now))
                ? .available(note: "In season now. Wear it once and it's yours to keep.")
                : .locked(requirement: "Comes back in \(seasonName).")
        case let .reward(description):
            return .locked(requirement: description)
        case let .growth(stage):
            let name = MiloGrowthStage.stage(number: stage)?.name ?? "stage \(stage)"
            return .locked(requirement: "Help Milo grow to \(name).")
        case let .consistency(track):
            // Ownership is recorded when the outfit is issued, so reaching here means not yet.
            return .locked(
                requirement: CostumeTrackCatalog.standard.track(track)?.requirement
                    ?? "Build \(ConsistencyEngine.requiredDays) days of consistency to unlock this outfit."
            )
        }
    }

    /// The outfit a costume track earns.
    public func item(for track: CostumeTrackID) -> CosmeticItem? {
        items.first { $0.unlock == .consistency(track) }
    }

    /// Outfits that are earned through consistency rather than owned from the start.
    public var earnedOutfits: [CosmeticItem] {
        items.filter {
            if case .consistency = $0.unlock {
                return true
            }
            return false
        }
    }

    /// Cosmetics an achievement hands out.
    public func rewards(for achievement: AchievementID) -> Set<CosmeticRef> {
        Set(items.filter { $0.unlock == .achievement(achievement) }.map(\.ref))
    }

    // MARK: Fit

    /// Slots whose current choice shares a region with `item` and therefore has to come off.
    public func conflicts(of item: CosmeticItem, in appearance: MiloAppearance) -> [CosmeticItem] {
        guard !item.regions.isEmpty else { return [] }
        return CosmeticSlot.allCases.compactMap { slot in
            guard slot != item.slot, let other = self.item(slot, appearance[slot]), !other.isDefault else { return nil }
            return other.regions.isDisjoint(with: item.regions) ? nil : other
        }
    }

    /// Puts `item` on and takes off whatever doesn't fit with it. Returns what was removed.
    @discardableResult
    public func equip(_ item: CosmeticItem, on appearance: inout MiloAppearance) -> [CosmeticItem] {
        let removed = conflicts(of: item, in: appearance)
        for other in removed {
            appearance[other.slot] = other.slot.defaultID
        }
        appearance[item.slot] = item.id
        return removed
    }

    /// Drops anything unknown, not selectable, or clashing, so a stale or tampered appearance still renders.
    public func sanitized(
        _ appearance: MiloAppearance,
        owned: Set<CosmeticRef>,
        earned: Set<AchievementID>,
        now: Date,
        calendar: Calendar
    ) -> MiloAppearance {
        var result = MiloAppearance()
        // Outfit first so it wins a clash with a smaller piece.
        for slot in CosmeticSlot.allCases {
            guard let item = item(slot, appearance[slot]), !item.isDefault else { continue }
            let state = state(of: item, owned: owned, earned: earned, now: now, calendar: calendar)
            guard state == .owned, conflicts(of: item, in: result).isEmpty else { continue }
            result[slot] = item.id
        }
        return result
    }
}

public extension CosmeticCatalog {
    /// The twelve named outfits, in the order they're shown.
    static let namedOutfitIDs = [
        "classic", "gym", "scholar", "programmer", "sleepy", "explorer", "chef", "gamer", "cowboy", "winter", "astronaut", "musician",
    ]

    static let standard = CosmeticCatalog(items: [
        // Outfits. The ones tied to an area of life are earned with thirty days of consistency there.
        CosmeticItem(.outfit, "classic", "Default Milo"),
        CosmeticItem(.outfit, "gym", "Gym Milo", unlock: .consistency(.gym), regions: [.head, .torso]),
        CosmeticItem(.outfit, "scholar", "Scholar Milo", unlock: .consistency(.scholar), regions: [.head, .face]),
        CosmeticItem(.outfit, "programmer", "Developer Milo", unlock: .consistency(.developer), regions: [.torso]),
        CosmeticItem(.outfit, "sleepy", "Sleepy Milo", unlock: .consistency(.rested), regions: [.head, .torso]),
        CosmeticItem(.outfit, "explorer", "Explorer Milo", unlock: .consistency(.explorer), regions: [.head, .torso]),
        CosmeticItem(.outfit, "chef", "Chef Milo", unlock: .consistency(.chef), regions: [.head, .torso]),
        CosmeticItem(.outfit, "gamer", "Gamer Milo", regions: [.head, .torso]),
        CosmeticItem(.outfit, "cowboy", "Cowboy Milo", unlock: .achievement(.firstChallenge), regions: [.head, .neck]),
        CosmeticItem(
            .outfit, "winter", "Winter Milo",
            unlock: .seasonal(months: [12, 1, 2], seasonName: "winter (December to February)"),
            regions: [.head, .neck]
        ),
        CosmeticItem(.outfit, "astronaut", "Astronaut Milo", unlock: .achievement(.sevenDays), regions: [.head, .neck, .torso]),
        CosmeticItem(.outfit, "musician", "Musician Milo", unlock: .consistency(.musician), regions: [.head, .hand]),
        CosmeticItem(.outfit, "cozy", "Cozy Milo", regions: [.neck]),
        CosmeticItem(.outfit, "runner", "Runner Milo", unlock: .consistency(.runner), regions: [.head, .torso]),
        CosmeticItem(.outfit, "bookworm", "Bookworm Milo", unlock: .consistency(.bookworm), regions: [.face, .hand]),
        CosmeticItem(.outfit, "photographer", "Photographer Milo", unlock: .consistency(.photographer), regions: [.neck, .torso]),
        CosmeticItem(.outfit, "artist", "Artist Milo", unlock: .consistency(.artist), regions: [.head, .hand]),
        CosmeticItem(.outfit, "linguist", "Language Explorer Milo", unlock: .consistency(.linguist), regions: [.neck, .torso]),
        CosmeticItem(.outfit, "founder", "Founder Milo", unlock: .consistency(.founder), regions: [.neck, .torso]),

        // Colours
        CosmeticItem(.bodyColor, "matcha", "Pea green"),
        CosmeticItem(.bodyColor, "peach", "Peach"),
        CosmeticItem(.bodyColor, "lilac", "Lilac"),
        CosmeticItem(.bodyColor, "sky", "Sky"),
        CosmeticItem(.bodyColor, "butter", "Butter"),
        CosmeticItem(.bodyColor, "berry", "Berry"),
        CosmeticItem(.bodyColor, "oat", "Oat"),
        CosmeticItem(.bodyColor, "cocoa", "Cocoa"),

        // Hats
        CosmeticItem(.hat, "none", "No hat"),
        CosmeticItem(.hat, "beanie", "Beanie", regions: [.head]),
        CosmeticItem(.hat, "cap", "Cap", regions: [.head]),
        CosmeticItem(.hat, "flower", "Flower crown", regions: [.head]),
        CosmeticItem(.hat, "tophat", "Top hat", regions: [.head]),
        CosmeticItem(.hat, "party", "Party hat", unlock: .achievement(.firstFocusSession), regions: [.head]),
        CosmeticItem(.hat, "crown", "Crown", unlock: .achievement(.firstCommitment), regions: [.head]),
        CosmeticItem(.hat, "laurel", "Laurel wreath", unlock: .achievement(.centuryClub), regions: [.head]),
        CosmeticItem(.hat, "canopy", "Canopy crown", unlock: .achievement(.stillGrowing), regions: [.head]),
        CosmeticItem(.hat, "gradcap", "Graduation cap", unlock: .achievement(.academicWeapon), regions: [.head]),
        CosmeticItem(.hat, "frostcap", "Frost cap", unlock: .achievement(.winterSprout), regions: [.head]),
        CosmeticItem(.hat, "tulip", "Tulip sprout", unlock: .achievement(.springBloom), regions: [.head]),
        CosmeticItem(.hat, "acorn", "Acorn cap", unlock: .achievement(.autumnHarvest), regions: [.head]),

        // Accessories
        CosmeticItem(.accessory, "none", "Nothing"),
        CosmeticItem(.accessory, "bow", "Bow tie", regions: [.neck]),
        CosmeticItem(.accessory, "star", "Star"),
        CosmeticItem(.accessory, "leaf", "Sprout", regions: [.head]),
        CosmeticItem(.accessory, "headphones", "Headphones", regions: [.head]),
        CosmeticItem(.accessory, "glasses", "Glasses", regions: [.face]),
        CosmeticItem(.accessory, "scarf", "Scarf", regions: [.neck]),
        CosmeticItem(.accessory, "balloon", "Balloon", regions: [.hand]),
        CosmeticItem(.accessory, "sunglasses", "Sunglasses", unlock: .achievement(.firstCircle), regions: [.face]),
        CosmeticItem(.accessory, "medal", "Medal", unlock: .achievement(.firstContribution), regions: [.neck]),
        CosmeticItem(.accessory, "ember", "Ember pin", unlock: .achievement(.unstoppable), regions: [.neck]),
        CosmeticItem(.accessory, "podpin", "Pod pin", unlock: .achievement(.podPower), regions: [.neck]),
        CosmeticItem(.accessory, "sweatband", "Sweatband", unlock: .achievement(.gymRegular), regions: [.head]),
        CosmeticItem(.accessory, "charm", "Friendship charm", unlock: .achievement(.milosBestFriend), regions: [.neck]),
        CosmeticItem(.accessory, "lei", "Flower lei", unlock: .achievement(.summerSprint), regions: [.neck]),

        // Faces
        CosmeticItem(.expression, "auto", "Automatic"),
        CosmeticItem(.expression, "happy", "Happy"),
        CosmeticItem(.expression, "curious", "Curious"),
        CosmeticItem(.expression, "excited", "Excited"),
        CosmeticItem(.expression, "focused", "Focused"),
        CosmeticItem(.expression, "sleepy", "Sleepy"),
        CosmeticItem(.expression, "encouraging", "Encouraging"),
        CosmeticItem(.expression, "proud", "Proud", unlock: .achievement(.lockedIn)),
        CosmeticItem(.expression, "waving", "Waving hello", unlock: .achievement(.comebackSeason)),
        CosmeticItem(.expression, "relaxed", "Relaxed", unlock: .growth(stage: 2)),

        // Shoes
        CosmeticItem(.shoes, "none", "Bare feet"),
        CosmeticItem(.shoes, "sneakers", "Sneakers", regions: [.feet]),
        CosmeticItem(.shoes, "boots", "Boots", regions: [.feet]),
        CosmeticItem(.shoes, "slippers", "Slippers", regions: [.feet]),
        CosmeticItem(.shoes, "rainboots", "Rain boots", regions: [.feet]),
        CosmeticItem(.shoes, "hikers", "Trail hikers", unlock: .achievement(.theLongWay), regions: [.feet]),
        CosmeticItem(.shoes, "trailblazers", "Trailblazers", unlock: .achievement(.roadRunner), regions: [.feet]),

        // Backdrops
        CosmeticItem(.background, "none", "None"),
        CosmeticItem(.background, "meadow", "Meadow"),
        CosmeticItem(.background, "sunset", "Sunset"),
        CosmeticItem(.background, "bubbles", "Bubbles"),
        CosmeticItem(.background, "desk", "Study nook"),
        CosmeticItem(.background, "night", "Starry night", unlock: .achievement(.challengeFinisher)),
        CosmeticItem(.background, "stage", "Spotlight", unlock: .reward(description: "A reward from a featured challenge.")),
        CosmeticItem(.background, "summit", "Summit", unlock: .achievement(.aboveAndBeyond)),
        CosmeticItem(.background, "firstlight", "First light", unlock: .achievement(.dayOne)),
        CosmeticItem(.background, "garden", "Garden year", unlock: .achievement(.yearOfTheGarden)),

        // Milo's signature leaf: not on him at the start, earned by finishing onboarding. Local-only (no server row).
        CosmeticItem(.headLeaf, "none", "No leaf"),
        CosmeticItem(.headLeaf, "firstLeaf", "The First Leaf", unlock: .achievement(.firstLeaf)),

        // Seasonal decorations
        CosmeticItem(.decoration, "none", "None"),
        CosmeticItem(.decoration, "confetti", "Confetti"),
        CosmeticItem(.decoration, "hearts", "Hearts"),
        CosmeticItem(
            .decoration, "blossoms", "Blossoms",
            unlock: .seasonal(months: [3, 4, 5], seasonName: "spring (March to May)")
        ),
        CosmeticItem(
            .decoration, "sunshine", "Sunshine",
            unlock: .seasonal(months: [6, 7, 8], seasonName: "summer (June to August)")
        ),
        CosmeticItem(
            .decoration, "leaves", "Falling leaves",
            unlock: .seasonal(months: [9, 10, 11], seasonName: "autumn (September to November)")
        ),
        CosmeticItem(
            .decoration, "snow", "Snowfall",
            unlock: .seasonal(months: [12, 1, 2], seasonName: "winter (December to February)")
        ),
        // Also usable as a circle's pod decoration (`Circle.podDecorationID` draws the same pieces).
        CosmeticItem(.decoration, "fireflies", "Fireflies", unlock: .achievement(.dayOneCrew)),
        CosmeticItem(.decoration, "lanterns", "Lanterns", unlock: .growth(stage: 4)),
    ])
}
