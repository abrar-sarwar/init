import Foundation
import InItCore
import InItDesignSystem
import Testing
@testable import InItFeatures

@Suite("Milo's voice in Wrapped")
struct MiloVoiceTests {
    private func report(isQuiet: Bool) -> WrappedReport {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        return WrappedReport(
            period: WrappedPeriod(kind: .week, interval: DateInterval(start: start, duration: 7 * 86_400)),
            periodLabel: "This week", headline: "Headline", subhead: "Subhead", miloLine: "Milo says hi.",
            stats: [], isQuiet: isQuiet
        )
    }

    @Test("Milo's lines are marked as his, so they are set in Typography.script; the subhead stays plain")
    func miloLinesAreHis() throws {
        let quiet = WrappedPages.pages(for: report(isQuiet: true))
        let intro = try #require(quiet.first)
        #expect(intro.miloLine == "Milo says hi.")
        #expect(intro.detail == "Subhead", "the plain subhead is not mixed into his line")
        let full = WrappedPages.pages(for: report(isQuiet: false))
        #expect(full.first?.miloLine == nil)
        let outro = try #require(full.last)
        #expect(outro.titleIsMiloLine)
        #expect(outro.title == "Milo says hi.")
        #expect(full.dropLast().allSatisfy { !$0.titleIsMiloLine })
    }

    // MARK: Only Milo's speech is set in his face

    /// The files that may use Chalkboard script, and why. Everything else (brand taglines, labels, tags) is the system face.
    private static let allowed: [String: String] = [
        "Typography.swift": "defines it",
        "SpeechBubble.swift": "Milo's speech",
        "WrappedStoryPage.swift": "the story pages where Milo speaks the title and his line",
        "MiloFigure.swift": "the marks he draws himself (a zzz, a sparkle)",
        "ProfileRewardsView.swift": "the preview line of an item is Milo's line",
    ]

    @Test("Chalkboard script is used only in files where Milo speaks")
    func scriptIsOnlyMilos() throws {
        let sources = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources", isDirectory: true)
        let walker = try #require(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        var offenders: [String] = []
        var checked = 0
        for case let url as URL in walker where url.pathExtension == "swift" {
            checked += 1
            let text = try String(contentsOf: url, encoding: .utf8)
            let usesScript = text.contains("Typography.script") || text.contains("Typography.scriptSmall")
                || text.contains("Typography.scriptLarge") || text.contains(".scriptLarge :")
            if usesScript, Self.allowed[url.lastPathComponent] == nil {
                offenders.append(url.lastPathComponent)
            }
        }
        #expect(checked > 100)
        #expect(offenders.isEmpty, "set in Milo's face but not his speech: \(offenders)")
    }

    @Test("Share-card taglines and the 'you' tag use the system face, never Milo's")
    func brandLinesArePlain() throws {
        let design = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/InItDesignSystem", isDirectory: true)
        for file in ["Components/ShareCard.swift", "Wrapped/WrappedShareCard.swift", "Pod/PodView.swift"] {
            let text = try String(contentsOf: design.appendingPathComponent(file), encoding: .utf8)
            #expect(!text.contains("Typography.script"), "\(file) must not use Milo's face")
        }
    }
}
