import Foundation
import InItCore
import InItFixtures
import Testing

/// Phase 9: the interface draws SF Symbols from one registry, never developer-written emoji.
/// What people write (messages, names, captions, their own reactions) is theirs and is not checked.
@Suite("No emoji in the interface")
struct InterfaceEmojiTests {
    /// True for a scalar an emoji font may draw: emoji presentation, the emoji variation selector and
    /// zero-width joiner, the pictograph blocks (U+1F000-1FAFF, U+2600-27BF, U+2B00-2BFF, which also hold
    /// text-style symbols such as ♪), and text-default emoji from U+2300 up, such as ⏱ (U+23F1). Arrows and
    /// marks below U+2300 (→, ™) are ordinary text.
    static func isEmoji(_ scalar: Unicode.Scalar) -> Bool {
        let value = scalar.value
        return scalar.properties.isEmojiPresentation
            || value == 0xFE0F || value == 0x200D
            || (0x1F000 ... 0x1FAFF).contains(value)
            || (0x2600 ... 0x27BF).contains(value)
            || (0x2B00 ... 0x2BFF).contains(value)
            || (scalar.properties.isEmoji && value >= 0x2300)
    }

    /// Emoji in a line: literal characters, and Swift escapes (`\u{1F525}`) that would produce one.
    static func emoji(in text: String) -> String {
        var found = String(String.UnicodeScalarView(text.unicodeScalars.filter(isEmoji)))
        for match in text.matches(of: /\\u\{([0-9A-Fa-f]{1,8})\}/) {
            if let value = UInt32(match.output.1, radix: 16), let scalar = Unicode.Scalar(value), isEmoji(scalar) {
                found.unicodeScalars.append(scalar)
            }
        }
        return found
    }

    @Test("The detector finds emoji and leaves plain text alone")
    func detector() {
        #expect(Self.emoji(in: "Day 1 of guitar 🎸") == "🎸")
        #expect(Self.emoji(in: "Sunday long run moved to 8am ☀️") == "☀️")
        #expect(Self.emoji(in: "On fire, 75% → done").isEmpty)
        #expect(Self.emoji(in: "Timer \u{23F1}") == "\u{23F1}", "text-default emoji count")
        #expect(Self.emoji(in: "Star \u{2B50}") == "\u{2B50}")
        #expect(Self.emoji(in: #"let key = "\u{1F525}""#) == "\u{1F525}", "escapes in source count")
        #expect(Self.emoji(in: #"let arrow = "\u{2192}""#).isEmpty)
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

    /// A line may hold an emoji only if it says why, at its end: `// user-content` for people's own words
    /// in sample data, `// stored-key` for a value persisted under that exact string. A marker covers its
    /// own line only, so an interface string written elsewhere can never borrow it.
    private static let lineMarkers = ["// user-content", "// stored-key"]

    /// Packages/InItKit/Tests/InItCoreTests/<this file> → the package's Sources, and the app target.
    private static var roots: [URL] {
        var package = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 3 {
            package.deleteLastPathComponent()
        }
        let repository = package.deletingLastPathComponent().deletingLastPathComponent()
        return [package.appending(path: "Sources"), repository.appending(path: "App")]
    }

    private static let scannedExtensions: Set<String> = ["swift", "json", "plist", "strings", "xcstrings", "stringsdict"]

    @Test("No source or resource file writes an emoji into the interface")
    func sources() throws {
        var scanned = 0
        var offenders: [String] = []
        for root in Self.roots {
            let enumerator = try #require(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil))
            for case let url as URL in enumerator where Self.scannedExtensions.contains(url.pathExtension) {
                scanned += 1
                let relative = String(url.path.dropFirst(root.deletingLastPathComponent().path.count + 1))
                let text = try String(contentsOf: url, encoding: .utf8)
                for (index, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                    let trimmed = line.trimmingCharacters(in: .whitespaces)
                    // Swift comments may flag development-only code with a warning sign; they are never drawn.
                    if url.pathExtension == "swift", trimmed.hasPrefix("//") {
                        continue
                    }
                    let found = Self.emoji(in: String(line))
                    guard !found.isEmpty else { continue }
                    if Self.lineMarkers.contains(where: { trimmed.hasSuffix($0) }) {
                        continue
                    }
                    offenders.append("\(relative):\(index + 1) \(found)")
                }
            }
        }
        #expect(scanned > 100, "the scan should see the package and the app, saw \(scanned) files")
        #expect(offenders.isEmpty, "emoji in interface code: \(offenders)")
    }

    @Test("Chat reactions keep their stored emoji keys and are drawn from the registry by meaning")
    func chatReactionKeys() {
        // The keys every earlier build wrote. Changing one would orphan existing reactions.
        #expect(CircleMessage.reactionChoices == ["\u{2764}\u{FE0F}", "\u{1F525}", "\u{1F44F}", "\u{1F4AA}", "\u{1F602}", "\u{1F64C}"])
        for choice in MessageReactionChoice.allCases {
            #expect(MessageReactionChoice(key: choice.key) == choice)
            #expect(!choice.label.isEmpty && Self.emoji(in: choice.label).isEmpty)
        }
        #expect(MessageReactionChoice(key: "\u{1F98A}") == nil, "an unknown key is left to render as stored")
        #expect(MessageReactionChoice(key: "milo.proud") == nil)
    }
}
