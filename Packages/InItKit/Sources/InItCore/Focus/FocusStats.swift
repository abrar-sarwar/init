import Foundation

/// What a person's focus history adds up to. Everything here is counted from sessions they started themselves, and
/// nothing claims to measure how well they concentrated: only how long they stayed in a session.
public struct FocusStats: Sendable, Hashable {
    public struct Partner: Sendable, Hashable, Identifiable {
        public let userID: UserID
        public let sessions: Int
        public let seconds: TimeInterval
        public var id: UserID {
            userID
        }
    }

    public let todaySeconds: TimeInterval
    public let weekSeconds: TimeInterval
    public let monthSeconds: TimeInterval
    public let totalSeconds: TimeInterval
    public let sessionCount: Int
    public let completedPlanCount: Int
    public let longestSeconds: TimeInterval
    public let personalSeconds: TimeInterval
    public let sharedSeconds: TimeInterval
    /// The hour of day (0 to 23) most focus time began in, once there are at least three sessions. A habit seen in the
    /// person's own history, not a measure of how productive they were.
    public let usualStartHour: Int?
    public let favouriteGoal: GoalID?
    public let favouriteEnvironment: FocusEnvironment?
    public let partners: [Partner]
    /// Days (of the last seven, ending today) with at least a minute of focus.
    public let focusDaysThisWeek: Int
    /// Seconds for each of the last seven days, oldest first.
    public let lastSevenDays: [TimeInterval]
    /// The weekday (1 = Sunday) with the most focus this period, once there is more than one day of history.
    public let mostFocusedWeekday: Int?
    public let longestSession: FocusSessionRecord?
}

public enum FocusStatsBuilder {
    public static func stats(from records: [FocusSessionRecord], now: Date, calendar: Calendar = .current) -> FocusStats {
        let counted = records.filter(\.counts)
        func seconds(_ list: [FocusSessionRecord]) -> TimeInterval {
            list.reduce(0) { $0 + $1.focusedSeconds }
        }
        let today = calendar.startOfDay(for: now)
        let weekStart = calendar.dateInterval(of: .weekOfYear, for: now)?.start ?? today
        let monthStart = calendar.dateInterval(of: .month, for: now)?.start ?? today
        let todays = counted.filter { calendar.startOfDay(for: $0.startedAt) == today }
        let weeks = counted.filter { $0.startedAt >= weekStart }
        let months = counted.filter { $0.startedAt >= monthStart }

        var perDay: [TimeInterval] = []
        for offset in stride(from: 6, through: 0, by: -1) {
            guard let day = calendar.date(byAdding: .day, value: -offset, to: today) else { continue }
            perDay.append(seconds(counted.filter { calendar.startOfDay(for: $0.startedAt) == day }))
        }

        let hours = Dictionary(grouping: counted) { calendar.component(.hour, from: $0.startedAt) }.mapValues(seconds)
        let usualHour = counted.count >= 3 ? hours.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key : nil

        let goalTotals = Dictionary(grouping: counted.compactMap { r in r.goalID.map { ($0, r.focusedSeconds) } }, by: \.0)
            .mapValues { $0.reduce(0) { $0 + $1.1 } }
        let favGoal = goalTotals.max { ($0.value, $1.key.rawValue.uuidString) < ($1.value, $0.key.rawValue.uuidString) }?.key

        let envCounts = Dictionary(grouping: counted, by: \.environment).mapValues(\.count)
        let favEnv = envCounts.max { ($0.value, $1.key.rawValue) < ($1.value, $0.key.rawValue) }?.key

        var partnerSessions: [UserID: (Int, TimeInterval)] = [:]
        for record in counted where record.isShared {
            for id in Set(record.companions) {
                let current = partnerSessions[id] ?? (0, 0)
                partnerSessions[id] = (current.0 + 1, current.1 + record.togetherSeconds)
            }
        }
        let partners = partnerSessions
            .map { FocusStats.Partner(userID: $0.key, sessions: $0.value.0, seconds: $0.value.1) }
            .sorted { ($0.sessions, $0.seconds) > ($1.sessions, $1.seconds) }

        let weekdayTotals = Dictionary(grouping: weeks) { calendar.component(.weekday, from: $0.startedAt) }.mapValues(seconds)
        let weekday = Set(weeks.map { calendar.startOfDay(for: $0.startedAt) }).count > 1
            ? weekdayTotals.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key : nil

        return FocusStats(
            todaySeconds: seconds(todays), weekSeconds: seconds(weeks), monthSeconds: seconds(months),
            totalSeconds: seconds(counted), sessionCount: counted.count, completedPlanCount: counted.filter(\.completedPlan).count,
            longestSeconds: counted.map(\.focusedSeconds).max() ?? 0,
            personalSeconds: seconds(counted) - counted.reduce(0) { $0 + $1.togetherSeconds },
            sharedSeconds: counted.reduce(0) { $0 + $1.togetherSeconds },
            usualStartHour: usualHour, favouriteGoal: favGoal, favouriteEnvironment: favEnv, partners: partners,
            focusDaysThisWeek: perDay.filter { $0 >= FocusSessionRecord.minimumRecordedSeconds }.count,
            lastSevenDays: perDay, mostFocusedWeekday: weekday, longestSession: counted.max { $0.focusedSeconds < $1.focusedSeconds }
        )
    }

    /// A phrase for a count of seconds: "1h 15m", "45m", "20s".
    public static func duration(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded())
        if total >= 3600 {
            let m = (total % 3600) / 60
            return m == 0 ? "\(total / 3600)h" : "\(total / 3600)h \(m)m"
        }
        return total >= 60 ? "\(total / 60)m" : "\(total)s"
    }
}
