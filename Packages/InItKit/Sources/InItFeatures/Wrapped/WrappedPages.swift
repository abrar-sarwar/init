import Foundation
import InItCore
import InItDesignSystem

/// Turns a report into the pages of the story viewer. Pure, so the order and content are testable.
/// Pages exist only for what happened: nothing is shown as a zero.
enum WrappedPages {
    static func pages(for report: WrappedReport) -> [WrappedStoryPageContent] {
        var pages = [WrappedStoryPageContent(
            id: "intro", eyebrow: report.periodLabel, title: report.headline,
            detail: report.subhead,
            symbolName: "leaf.fill", showsMilo: true,
            miloLine: report.isQuiet ? report.miloLine : nil
        )]
        guard !report.isQuiet else {
            return pages + privatePage(report)
        }
        func line(_ stat: WrappedStat?) -> String? {
            stat.map { "\($0.value) \($0.label)" }
        }
        if let met = report.stat("commitments.completed") {
            pages.append(WrappedStoryPageContent(
                id: "commitments", eyebrow: "Commitments", value: met.value, title: met.label, detail: met.detail,
                symbolName: met.symbolName,
                lines: [
                    line(report.stat("consistency.rate")),
                    line(report.stat("consistency.longestRun")),
                    line(report.stat("consistency.activeDays"))
                ]
                .compactMap(\.self)
            ))
        }
        if let focus = report.stat("focus.time") {
            pages.append(WrappedStoryPageContent(
                id: "focus", eyebrow: "Focus", value: focus.value, title: focus.label, detail: focus.detail, symbolName: focus.symbolName
            ))
        }
        let together = report.stats(in: .circles) + report.stats(in: .challenges) + report.stats(in: .milestones)
        if !together.isEmpty {
            let lead = together[0]
            pages.append(WrappedStoryPageContent(
                id: "together", eyebrow: "Together", value: lead.value, title: lead.label, detail: lead.detail, symbolName: lead.symbolName,
                lines: together.dropFirst().compactMap { line($0) }
            ))
        }
        let badges = report.stats(in: .achievements).filter(\.sensitivity.isShareable).flatMap(\.items)
            .compactMap { item -> WrappedCardContent.Badge? in
                guard let artwork = item.artworkID, let rarity = item.rarity else { return nil }
                return WrappedCardContent.Badge(
                    id: item.id,
                    title: item.title,
                    artworkID: artwork,
                    rarity: BadgeRarity(rawValue: rarity.rawValue) ?? .common
                )
            }
        let milo = report.stats(in: .milo)
        if !badges.isEmpty || !milo.isEmpty {
            let unlocked = report.stat("achievements.unlocked")
            pages.append(WrappedStoryPageContent(
                id: "achievements", eyebrow: "Milestones & rewards", value: unlocked?.value, title: unlocked?.label ?? "Milo's rewards",
                symbolName: "rosette", badges: Array(badges.prefix(3)), lines: milo.compactMap { line($0) }
            ))
        }
        if let back = report.stat("comebacks.count") {
            pages.append(WrappedStoryPageContent(
                id: "comebacks", eyebrow: "Comebacks", value: back.value, title: back.label, detail: back.detail,
                symbolName: back.symbolName
            ))
        }
        if let top = report.stat("commitments.top") {
            pages.append(WrappedStoryPageContent(
                id: "top", eyebrow: "Most consistent", title: "The ones you kept coming back to", symbolName: top.symbolName,
                lines: top.items.map(\.title)
            ))
        }
        pages += privatePage(report)
        pages.append(WrappedStoryPageContent(
            id: "outro", eyebrow: "From Milo", title: report.miloLine, symbolName: "heart.fill", showsMilo: true, titleIsMiloLine: true
        ))
        return pages
    }

    /// Health and private readings: shown only here, to the person, and labelled so.
    private static func privatePage(_ report: WrappedReport) -> [WrappedStoryPageContent] {
        let health = report.stats(in: .health)
        guard !health.isEmpty else { return [] }
        return [WrappedStoryPageContent(
            id: "private", eyebrow: "Only you see this", title: "From Health and your private readings",
            detail: "These stay on this device and are off in every share unless you turn one on.", symbolName: "lock.fill",
            lines: health.map { "\($0.value) \($0.label)" }
        )]
    }

    static func pages(for report: CircleWrappedReport) -> [WrappedStoryPageContent] {
        var pages = [WrappedStoryPageContent(
            id: "intro", eyebrow: report.periodLabel, title: report.headline, detail: report.subhead, symbolName: "person.3.fill",
            showsMilo: true
        )]
        guard let lead = report.stats.first else { return pages }
        pages.append(WrappedStoryPageContent(
            id: "totals", eyebrow: "Together", value: lead.value, title: lead.label, symbolName: lead.symbolName,
            lines: report.stats.dropFirst().map { "\($0.value) \($0.label)" }
        ))
        return pages
    }
}
