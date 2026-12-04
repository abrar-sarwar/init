import Foundation

/// What the person told Milo about how they like to be supported. Explicit: set by the person, never inferred.
/// Stored on the device (`MiloPreferenceStore`); nothing here is health, location or anyone else's data.
public struct MiloPreferences: Codable, Sendable, Hashable {
    public enum ReminderTime: String, Codable, Sendable, CaseIterable {
        case morning
        case midday
        case evening
    }

    public enum FocusLength: String, Codable, Sendable, CaseIterable {
        case short
        case standard
        case long
    }

    public var reminderTime: ReminderTime?
    public var focusLength: FocusLength?
    /// Inferred patterns the person said are wrong or doesn't want used. Never inferred again.
    public var dismissedPatterns: Set<MiloPattern.Kind>

    public init(reminderTime: ReminderTime? = nil, focusLength: FocusLength? = nil, dismissedPatterns: Set<MiloPattern.Kind> = []) {
        self.reminderTime = reminderTime
        self.focusLength = focusLength
        self.dismissedPatterns = dismissedPatterns
    }

    public static let none = MiloPreferences()

    public var isEmpty: Bool {
        reminderTime == nil && focusLength == nil && dismissedPatterns.isEmpty
    }

    /// Turns a pattern the person confirmed into an explicit preference, where one exists.
    public mutating func adopt(_ pattern: MiloPattern.Kind) {
        switch pattern {
        case .eveningPerson: reminderTime = .evening
        case .morningPerson: reminderTime = .morning
        case .shortFocus: focusLength = .short
        case .longFocus: focusLength = .long
        default: break
        }
    }
}

/// Per-person store for `MiloPreferences`. The person can read, change and remove everything in it.
public protocol MiloPreferenceStore: Sendable {
    func preferences(for user: UserID) async -> MiloPreferences
    func save(_ preferences: MiloPreferences, for user: UserID) async
    /// Removes everything (account deletion, "Reset Milo's preferences").
    func remove(for user: UserID) async
}

/// Something InIt noticed in the person's own logged history. An inference: shown as "seems", never as a fact,
/// labelled in the app, and dismissable. Only kinds with a fixed rule below exist.
public struct MiloPattern: Sendable, Hashable, Identifiable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        case eveningPerson = "evening_person"
        case morningPerson = "morning_person"
        case weekendConsistent = "weekend_consistent"
        case weekdayConsistent = "weekday_consistent"
        case shortFocus = "short_focus"
        case longFocus = "long_focus"
        case overambitious
        case withFriends = "with_friends"

        /// How the app phrases it: tentative, about the record, not the person.
        public var phrase: String {
            switch self {
            case .eveningPerson: "You seem to log most often in the evening"
            case .morningPerson: "You seem to log most often in the morning"
            case .weekendConsistent: "You seem more consistent at weekends"
            case .weekdayConsistent: "You seem more consistent on weekdays"
            case .shortFocus: "Shorter focus sessions seem to suit you"
            case .longFocus: "Longer focus sessions seem to suit you"
            case .overambitious: "This target has often been more than the week allowed"
            case .withFriends: "Goals you keep with friends seem to stick"
            }
        }
    }

    public let kind: Kind
    /// The goal it is about, when it is about one.
    public let goalID: GoalID?
    /// What it rests on, in plain numbers ("14 of 18 check-ins after 5 pm").
    public let evidence: String

    public var id: String {
        kind.rawValue + (goalID.map { "-\($0.description)" } ?? "")
    }

    public init(kind: Kind, goalID: GoalID? = nil, evidence: String) {
        self.kind = kind
        self.goalID = goalID
        self.evidence = evidence
    }
}

/// Finds patterns with fixed thresholds over the person's own manual check-ins. Pure and deterministic.
/// Health-derived and automatic entries are ignored (they say when a device synced, not when the person acted).
public enum MiloPatternDetector {
    /// Fewer check-ins than this in the window, and nothing is inferred.
    public static let minimumEntries = 8
    public static let windowDays = 28

    public static func detect(
        goals: [Goal],
        entries: [GoalID: [ProgressEntry]],
        adjustments: [AccountabilityAdjustment],
        sharedGoalIDs: Set<GoalID> = [],
        focus: [FocusSessionRecord] = [],
        calendar: Calendar,
        now: Date,
        dismissed: Set<MiloPattern.Kind> = []
    ) -> [MiloPattern] {
        let since = now.addingTimeInterval(-Double(windowDays) * 86_400)
        let eligible = Set(goals.filter { AIContextBuilder.isEligible($0) }.map(\.id))
        let manual = entries.filter { eligible.contains($0.key) }.values.joined()
            .filter { $0.recordedAt >= since && $0.recordedAt <= now && $0.source == .manual }
        var found: [MiloPattern] = []
        if manual.count >= minimumEntries {
            let hours = manual.map { calendar.component(.hour, from: $0.recordedAt) }
            let evening = hours.count { $0 >= 17 }
            let morning = hours.count { $0 < 12 }
            if Double(evening) / Double(hours.count) >= 0.7 {
                found.append(.init(kind: .eveningPerson, evidence: "\(evening) of \(hours.count) check-ins after 5 pm"))
            } else if Double(morning) / Double(hours.count) >= 0.7 {
                found.append(.init(kind: .morningPerson, evidence: "\(morning) of \(hours.count) check-ins before noon"))
            }
            // Active days per weekend day vs per weekday, over the window.
            let days = Set(manual.map { calendar.startOfDay(for: $0.recordedAt) })
            let weekend = days.count { calendar.isDateInWeekend($0) }
            let weekday = days.count - weekend
            let weekendRate = Double(weekend) / (Double(windowDays) * 2 / 7)
            let weekdayRate = Double(weekday) / (Double(windowDays) * 5 / 7)
            if weekend >= 3, weekendRate >= weekdayRate * 1.5 {
                found.append(.init(kind: .weekendConsistent, evidence: "active on \(weekend) weekend days and \(weekday) weekdays"))
            } else if weekday >= 6, weekdayRate >= weekendRate * 1.5 {
                found.append(.init(kind: .weekdayConsistent, evidence: "active on \(weekday) weekdays and \(weekend) weekend days"))
            }
        }
        for adjustment in adjustments where adjustment.kind == .lowerTarget && eligible.contains(adjustment.goalID) {
            found.append(.init(
                kind: .overambitious,
                goalID: adjustment.goalID,
                evidence: "target met in \(adjustment.periodsMet) of the last \(adjustment.periodsLooked) periods"
            ))
        }
        // Focus length: the middle of the last finished solo or shared sessions, at least five of them.
        let sessions = focus.filter { $0.endedAt >= since && $0.endedAt <= now && $0.focusedSeconds >= 60 }.map(\.focusedSeconds).sorted()
        if sessions.count >= 5 {
            let middle = sessions[sessions.count / 2]
            if middle <= 20 * 60 {
                found.append(.init(kind: .shortFocus, evidence: "your typical session is about \(Int(middle / 60)) min"))
            } else if middle >= 45 * 60 {
                found.append(.init(kind: .longFocus, evidence: "your typical session is about \(Int(middle / 60)) min"))
            }
        }
        let shared = goals.filter { sharedGoalIDs.contains($0.id) && eligible.contains($0.id) }
        if !shared.isEmpty {
            found.append(.init(kind: .withFriends, evidence: "\(shared.count) of your goals are shared with friends"))
        }
        return found.filter { !dismissed.contains($0.kind) }
    }
}
