import Foundation

/// The words a Wrapped uses. One place, so the tone is easy to check: about what happened, warm,
/// never a verdict on what didn't.
public enum WrappedCopy {
    /// Words and phrases no Wrapped copy may contain. A test scans every string a report produces.
    public static let bannedWords: [String] = [
        "fail", "missed", "miss ", "lazy", "guilt", "shame", "behind", "worse", "slack", "disappoint",
        "give up", "gave up", "broke your", "broken streak", "lost your", "only ", "just ", "excuse", "poor", "bad week", "zero",
    ]

    public static func headline(kind: WrappedPeriodKind, isQuiet: Bool, isOver: Bool) -> String {
        if isQuiet {
            switch kind {
            case .week: return "A quiet week."
            case .month: return "A quiet month."
            case .year: return "A quiet year."
            }
        }
        switch kind {
        case .week: return isOver ? "Your week, in bloom." : "Your week so far."
        case .month: return isOver ? "Your month, grown." : "Your month so far."
        case .year: return isOver ? "Your year in the garden." : "Your year so far."
        }
    }

    public static func subhead(kind: WrappedPeriodKind, isQuiet: Bool) -> String {
        if isQuiet {
            return "Rest is part of growing. Nothing to add up here, and that's fine."
        }
        switch kind {
        case .week: return "Here's what you grew these seven days."
        case .month: return "A month of small steps, added up."
        case .year: return "A whole year of showing up, in one place."
        }
    }

    public static func miloLine(kind: WrappedPeriodKind, isQuiet: Bool) -> String {
        if isQuiet {
            return "Quiet stretches happen. I'm here whenever you want to start the next one."
        }
        switch kind {
        case .week: return "That was a good week to be in it with you."
        case .month: return "Look how much grew while you weren't counting."
        case .year: return "We grew a whole garden together."
        }
    }

    public static func duration(minutes: Int) -> String {
        let hours = minutes / 60, rest = minutes % 60
        if hours == 0 {
            return "\(rest)m"
        }
        return rest == 0 ? "\(hours)h" : "\(hours)h \(rest)m"
    }

    /// Every sentence a report shows, for the tone test.
    public static func allText(of report: WrappedReport) -> [String] {
        var text = [report.headline, report.subhead, report.miloLine, report.periodLabel]
        for stat in report.stats {
            text += [stat.value, stat.label, stat.detail ?? ""] + stat.items.map(\.title)
        }
        return text
    }
}
