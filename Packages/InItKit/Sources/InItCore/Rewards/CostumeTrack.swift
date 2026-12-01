import Foundation

// Which of Milo's outfits a goal counts toward.
//
// A costume track ties one outfit to an area of life. Goals are matched to a track from what they
// are (a health kind, a category, the words in the title); several goals can share a track, and
// they then earn the same outfit together instead of one each. Adding an outfit for a new area is
// one more `CostumeTrack` in the catalog: nothing else has to change.

/// Stable identifier of a costume track. Raw strings so the catalog can grow without migrations.
public struct CostumeTrackID: RawRepresentable, Hashable, Sendable, Codable, CustomStringConvertible {
    public let rawValue: String
    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public init(_ rawValue: String) {
        self.rawValue = rawValue
    }

    public var description: String {
        rawValue
    }

    public static let gym = CostumeTrackID("gym")
    public static let scholar = CostumeTrackID("scholar")
    public static let developer = CostumeTrackID("developer")
    public static let musician = CostumeTrackID("musician")
    public static let chef = CostumeTrackID("chef")
    public static let bookworm = CostumeTrackID("bookworm")
    public static let photographer = CostumeTrackID("photographer")
    public static let artist = CostumeTrackID("artist")
    public static let runner = CostumeTrackID("runner")
    public static let explorer = CostumeTrackID("explorer")
    public static let linguist = CostumeTrackID("linguist")
    public static let founder = CostumeTrackID("founder")
    public static let rested = CostumeTrackID("rested")
}

public struct CostumeTrack: Identifiable, Sendable, Hashable {
    public let id: CostumeTrackID
    /// The outfit in the cosmetic catalog this track earns.
    public let outfitID: String
    /// "Gym Milo".
    public let name: String
    /// The goals that count, as a label: "Fitness, gym and weight management".
    public let area: String
    /// The same thing mid-sentence: "fitness, gym or weight management".
    public let areaPhrase: String
    /// A small illustration of the area, shown beside the goal.
    public let symbolName: String
    /// Categories that belong to this track when nothing more specific matches.
    let categories: Set<GoalCategory>
    /// Whole words in a goal's title that point at this track.
    let words: Set<String>

    public var outfit: CosmeticRef {
        CosmeticRef(.outfit, outfitID)
    }

    /// What it takes, said the same way everywhere.
    public var requirement: String {
        "Build \(ConsistencyEngine.requiredDays) days of consistency on a goal for \(areaPhrase)."
    }
}

public struct CostumeTrackCatalog: Sendable {
    /// In matching order: the more specific an area, the earlier it is tried.
    public let tracks: [CostumeTrack]

    public init(tracks: [CostumeTrack]) {
        self.tracks = tracks
    }

    public func track(_ id: CostumeTrackID) -> CostumeTrack? {
        tracks.first { $0.id == id }
    }

    public func track(forOutfit outfitID: String) -> CostumeTrack? {
        tracks.first { $0.outfitID == outfitID }
    }

    /// Categories where a title is never read for keywords: a private goal about money or health is
    /// not sorted into a costume by what it happens to mention.
    static let keywordExempt: Set<GoalCategory> = [.finance, .wellness, .habitReduction, .recovery, .sleep, .relationships]

    /// The track a goal counts toward, or `nil` when no outfit is tied to it.
    public func track(for goal: Goal) -> CostumeTrack? {
        if let kind = goal.healthKind {
            switch kind {
            case .improveEndurance: return track(.runner)
            case .improveSleep: return track(.rested)
            default: return track(.gym)
            }
        }
        if !Self.keywordExempt.contains(goal.category) {
            let tokens = Set(goal.title.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init))
            if let match = tracks.first(where: { !$0.words.isDisjoint(with: tokens) }) {
                return match
            }
        }
        return tracks.first { $0.categories.contains(goal.category) }
    }
}

public extension CostumeTrackCatalog {
    static let standard = CostumeTrackCatalog(tracks: [
        CostumeTrack(
            id: .founder, outfitID: "founder", name: "Founder Milo", area: "Entrepreneurship",
            areaPhrase: "entrepreneurship", symbolName: "lightbulb", categories: [],
            words: [
                "startup",
                "business",
                "founder",
                "entrepreneur",
                "entrepreneurship",
                "customers",
                "customer",
                "pitch",
                "investors",
                "venture"
            ]
        ),
        CostumeTrack(
            id: .linguist, outfitID: "linguist", name: "Language Explorer Milo", area: "Language learning",
            areaPhrase: "language learning", symbolName: "character.bubble", categories: [],
            words: [
                "language", "languages", "spanish", "french", "korean", "japanese", "german", "italian", "mandarin", "chinese",
                "portuguese", "arabic", "hindi", "vocabulary", "duolingo", "fluent",
            ]
        ),
        CostumeTrack(
            id: .photographer, outfitID: "photographer", name: "Photographer Milo", area: "Photography",
            areaPhrase: "photography", symbolName: "camera", categories: [],
            words: ["photo", "photos", "photography", "photograph", "photographs", "camera", "portraits"]
        ),
        CostumeTrack(
            id: .chef, outfitID: "chef", name: "Chef Milo", area: "Cooking and culinary goals",
            areaPhrase: "cooking", symbolName: "frying.pan", categories: [],
            words: ["cook", "cooking", "bake", "baking", "recipe", "recipes", "culinary", "kitchen"]
        ),
        CostumeTrack(
            id: .explorer, outfitID: "explorer", name: "Explorer Milo", area: "Hiking and outdoor activities",
            areaPhrase: "hiking and the outdoors", symbolName: "mountain.2", categories: [],
            words: [
                "hike",
                "hikes",
                "hiking",
                "trail",
                "trails",
                "outdoor",
                "outdoors",
                "camp",
                "camping",
                "trek",
                "trekking",
                "backpacking"
            ]
        ),
        CostumeTrack(
            id: .runner, outfitID: "runner", name: "Runner Milo", area: "Running and endurance",
            areaPhrase: "running or endurance", symbolName: "figure.run", categories: [],
            words: [
                "run", "runs", "running", "jog", "jogging", "5k", "10k", "marathon", "endurance", "cardio", "cycling", "cycle", "triathlon",
            ]
        ),
        CostumeTrack(
            id: .bookworm, outfitID: "bookworm", name: "Bookworm Milo", area: "Reading",
            areaPhrase: "reading", symbolName: "books.vertical", categories: [.reading],
            words: ["read", "reading", "book", "books", "novel", "novels", "pages", "chapter", "chapters"]
        ),
        CostumeTrack(
            id: .musician, outfitID: "musician", name: "Musician Milo", area: "Music and instrument practice",
            areaPhrase: "music practice", symbolName: "music.note", categories: [.music],
            words: [
                "guitar",
                "piano",
                "drum",
                "drums",
                "violin",
                "sing",
                "singing",
                "instrument",
                "music",
                "bass",
                "ukulele",
                "cello",
                "songs"
            ]
        ),
        CostumeTrack(
            id: .developer, outfitID: "programmer", name: "Developer Milo", area: "Programming and software development",
            areaPhrase: "programming", symbolName: "chevron.left.forwardslash.chevron.right", categories: [.programming, .technology],
            words: [
                "code", "coding", "program", "programming", "app", "apps", "software", "python", "swift", "javascript", "leetcode",
                "developer", "website",
            ]
        ),
        CostumeTrack(
            id: .scholar, outfitID: "scholar", name: "Scholar Milo", area: "Studying and academic goals",
            areaPhrase: "studying", symbolName: "graduationcap", categories: [.education],
            words: [
                "study", "studying", "exam", "exams", "homework", "class", "classes", "course", "revise", "revision", "school",
                "university", "college", "thesis",
            ]
        ),
        CostumeTrack(
            id: .artist, outfitID: "artist", name: "Artist Milo", area: "Creative activities",
            areaPhrase: "creative work", symbolName: "paintpalette", categories: [.creative],
            words: [
                "draw", "drawing", "sketch", "sketching", "paint", "painting", "art", "illustrate", "illustration", "pottery", "craft",
                "write", "writing", "poem", "poetry",
            ]
        ),
        CostumeTrack(
            id: .gym, outfitID: "gym", name: "Gym Milo", area: "Fitness, gym and weight management",
            areaPhrase: "fitness, gym or weight management", symbolName: "dumbbell", categories: [.fitness, .sports],
            words: [
                "gym",
                "workout",
                "workouts",
                "lift",
                "lifting",
                "exercise",
                "strength",
                "muscle",
                "yoga",
                "pilates",
                "swim",
                "swimming"
            ]
        ),
        CostumeTrack(
            id: .rested, outfitID: "sleepy", name: "Sleepy Milo", area: "Sleep and rest",
            areaPhrase: "sleep", symbolName: "moon.zzz", categories: [.sleep], words: []
        ),
    ])
}
