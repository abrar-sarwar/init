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
}
