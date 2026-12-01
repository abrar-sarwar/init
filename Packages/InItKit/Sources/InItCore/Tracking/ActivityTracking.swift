import Foundation

public enum TrackingAccess: String, Sendable, Codable {
    /// The platform has no such data source (e.g. iPad without Health, macOS).
    case unavailable
    case notRequested
    /// Asked. Apple does not reveal whether read access was granted, so this means "asked", not "granted".
    case requested
}

/// Device step counts from an authorized source. Optional and purpose-specific: only asked for when
/// the user turns on automatic tracking for a steps goal. Raw samples never leave the device.
public protocol ActivityTrackingProviding: Sendable {
    var access: TrackingAccess { get async }
    /// Presents the system permissions sheet for the device tracking provider.
    func requestAccess() async throws
    func stepCount(from start: Date, to end: Date) async throws -> Double
}

public enum StepGoal {
    /// Goals this provider can fill in: a quantity counted in steps, with automatic tracking on and
    /// no explicit source. Goals that name a `trackingSource` are imported by the tracking
    /// coordinator instead, so a step is never counted by both paths.
    public static func isTrackable(_ goal: Goal) -> Bool {
        guard goal.trackingSource == nil, goal.tracking == .automaticWhenAuthorized,
              case let .quantity(unit) = goal.target.metric else { return false }
        return unit.lowercased().trimmingCharacters(in: .whitespaces) == "steps"
    }

    /// One entry per goal per day, with a stable id, so re-syncing replaces instead of adding.
    public static func entryID(goalID: GoalID, dayStart: Date) -> ProgressEntryID {
        var bytes = [UInt8](repeating: 0, count: 16)
        let goalBytes = withUnsafeBytes(of: goalID.rawValue.uuid) { Array($0) }
        let day = UInt64(max(0, dayStart.timeIntervalSince1970 / 86_400))
        for i in 0 ..< 16 {
            bytes[i] = goalBytes[i] ^ UInt8((day >> UInt64((i % 8) * 8)) & 0xFF) ^ (i < 8 ? 0x5A : 0xA5)
        }
        bytes[6] = (bytes[6] & 0x0F) | 0x50
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        return ProgressEntryID(UUID(uuid: (
            bytes[0],
            bytes[1],
            bytes[2],
            bytes[3],
            bytes[4],
            bytes[5],
            bytes[6],
            bytes[7],
            bytes[8],
            bytes[9],
            bytes[10],
            bytes[11],
            bytes[12],
            bytes[13],
            bytes[14],
            bytes[15]
        )))
    }
}

/// Copies today's device step count into step goals. Idempotent: one replaceable entry per goal per day.
public struct StepSync: Sendable {
    private let tracking: any ActivityTrackingProviding
    private let goals: any GoalRepository
    private let calendar: Calendar

    public init(tracking: any ActivityTrackingProviding, goals: any GoalRepository, calendar: Calendar = .autoupdatingCurrent) {
        self.tracking = tracking
        self.goals = goals
        self.calendar = calendar
    }

    /// Returns the number of goals updated. Does nothing unless access was requested.
    @discardableResult
    public func sync(userID: UserID, now: Date) async -> Int {
        guard await tracking.access == .requested else { return 0 }
        let candidates = await ((try? goals.goals(ownedBy: userID)) ?? []).filter(StepGoal.isTrackable)
        guard !candidates.isEmpty else { return 0 }
        let dayStart = calendar.startOfDay(for: now)
        guard let steps = try? await tracking.stepCount(from: dayStart, to: now), steps > 0 else { return 0 }
        var updated = 0
        for goal in candidates {
            let entry = ProgressEntry(
                id: StepGoal.entryID(goalID: goal.id, dayStart: dayStart),
                goalID: goal.id,
                value: steps.rounded(),
                recordedAt: now,
                source: .healthKit,
                note: "From Apple Health"
            )
            if await (try? goals.record(entry)) != nil {
                updated += 1
            }
        }
        return updated
    }
}
