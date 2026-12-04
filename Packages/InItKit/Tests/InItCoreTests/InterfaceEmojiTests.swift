import Foundation
import InItCore
import InItFixtures
import Testing

/// Phase 9: the interface draws SF Symbols from one registry, never developer-written emoji.
/// What people write (messages, names, captions, their own reactions) is theirs and is not checked.
@Suite("No emoji in the interface")
struct InterfaceEmojiTests {
    /// True for a character an emoji font would draw: emoji presentation, the emoji variation
    /// selector, flags, and the pictograph blocks (which also hold text-style symbols such as ♪).
    static func isEmoji(_ character: Character) -> Bool {
        character.unicodeScalars.contains { scalar in
            scalar.properties.isEmojiPresentation
                || scalar.value == 0xFE0F
                || (0x1F000 ... 0x1FAFF).contains(scalar.value)
                || (0x2600 ... 0x27BF).contains(scalar.value)
        }
    }

    static func emoji(in text: String) -> String {
        String(text.filter(isEmoji))
    }

    @Test("The detector finds emoji and leaves plain text alone")
    func detector() {
        #expect(Self.emoji(in: "Day 1 of guitar 🎸") == "🎸")
        #expect(Self.emoji(in: "Sunday long run moved to 8am ☀️") == "☀️")
        #expect(Self.emoji(in: "On fire, 75% → done").isEmpty)
    }

    @Test("Display catalogs carry no emoji: interests, templates, achievements, reactions, commitments")
    func catalogs() {
        var dumped = ""
        dump(GoalCategory.allCases.map { ($0.displayName, $0.symbolName) }, to: &dumped)
        dump(GoalSuggestionCatalog.all, to: &dumped)
        dump(AchievementCatalog.all, to: &dumped)
        dump(AchievementCatalog.definitions.map { ($0.title, $0.detail, $0.symbolName) }, to: &dumped)
        dump(CircleAchievementCatalog.definitions, to: &dumped)
        dump(ReactionKind.allCases.map(\.accessibilityLabel), to: &dumped)
        dump(MiloChatReaction.allCases.map(\.label), to: &dumped)
        dump(CommitmentKind.all, to: &dumped)
        dump(ChallengeKind.allCases.map { ($0.title, $0.symbolName) }, to: &dumped)
        #expect(Self.emoji(in: dumped).isEmpty, "emoji in a display catalog: \(Self.emoji(in: dumped))")
    }

    @Test("Challenges are drawn with a symbol; a stored emoji still decodes and is ignored")
    func challengeSymbols() throws {
        let owner = UserID()
        let plain = Challenge(
            circleID: nil, creatorID: owner, title: "Read", startDate: .now, endDate: .now.addingTimeInterval(86_400),
            kind: .parallel, measure: .commitment
        )
        #expect(plain.emoji.isEmpty)
        #expect(plain.symbolName == ChallengeKind.parallel.symbolName)

        var legacy = plain
        legacy.emoji = "🎯"
        legacy.categories = [.reading]
        let decoded = try JSONDecoder().decode(Challenge.self, from: JSONEncoder().encode(legacy))
        #expect(decoded.emoji == "🎯", "older saved challenges keep their field")
        #expect(decoded.symbolName == GoalCategory.reading.symbolName)

        for challenge in DevelopmentFixtures.sampleSponsoredChallenges(now: DevelopmentFixtures.referenceDate) {
            #expect(challenge.emoji.isEmpty)
            #expect(challenge.symbolName == challenge.category.symbolName)
        }
    }

    /// Lines that hold people's own words or choices, not interface: sample messages and a circle
    /// note in the development fixtures, and the emoji people react to a chat message with.
    private static let userContent: [(file: String, marker: String)] = [
        ("InItCore/Circles/Messaging.swift", "reactionChoices"),
        ("InItFixtures/DevelopmentFixtures.swift", "messageOfTheDay:"),
        ("InItFixtures/DevelopmentFixtures.swift", "text:"),
        ("InItFixtures/DevelopmentFixtures.swift", "reactions:"),
    ]

    /// Packages/InItKit/Tests/InItCoreTests/<this file> → Packages/InItKit/Sources.
    private static var sourcesURL: URL {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 3 {
            url.deleteLastPathComponent()
        }
        return url.appending(path: "Sources")
    }

    @Test("No source file writes an emoji into the interface")
    func sources() throws {
        let root = Self.sourcesURL
        let enumerator = try #require(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil))
        var scanned = 0
        var offenders: [String] = []
        for case let url as URL in enumerator where url.pathExtension == "swift" {
            scanned += 1
            let relative = String(url.path.dropFirst(root.path.count + 1))
            let text = try String(contentsOf: url, encoding: .utf8)
            for (index, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                // Doc comments may flag development-only code with a warning sign; they are never drawn.
                if trimmed.hasPrefix("//") {
                    continue
                }
                let found = Self.emoji(in: String(line))
                guard !found.isEmpty else { continue }
                if Self.userContent.contains(where: { relative == $0.file && trimmed.contains($0.marker) }) {
                    continue
                }
                offenders.append("\(relative):\(index + 1) \(found)")
            }
        }
        #expect(scanned > 100, "the scan should see the whole package, saw \(scanned) files")
        #expect(offenders.isEmpty, "emoji in interface code: \(offenders)")
    }
}
