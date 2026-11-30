import Foundation

/// Describes *how* a progress entry was corroborated. This is transparency metadata, not a
/// judgement: every classification counts fully toward progress. Missing or weak evidence
/// must never be presented as dishonesty.
public enum EvidenceClassification: String, Sendable, Codable, CaseIterable, Comparable {
    /// Backed by sensor or device data the user authorized (HealthKit workout, motion, location visit).
    case deviceCorroborated
    /// The user's device noticed them at a place they registered (for example their gym) for long
    /// enough to count as a visit. Says where, not what they did there.
    case attendanceDetected
    /// Derived from signals that strongly suggest the activity happened but did not measure it directly.
    case inferred
    /// The user said it happened. The default for manual check-ins.
    case selfReported
    /// Recorded but not yet classified (for example, awaiting a sync or an integration callback).
    case unconfirmed

    public var displayName: String {
        switch self {
        case .deviceCorroborated: "Device-corroborated"
        case .attendanceDetected: "Attendance detected"
        case .inferred: "Inferred"
        case .selfReported: "Self-reported"
        case .unconfirmed: "Unconfirmed"
        }
    }

    /// Product invariant: evidence strength never discounts progress.
    public var progressWeight: Double {
        1
    }

    private var rank: Int {
        switch self {
        case .deviceCorroborated: 4
        case .attendanceDetected: 3
        case .inferred: 2
        case .selfReported: 1
        case .unconfirmed: 0
        }
    }

    public static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.rank < rhs.rank
    }
}

/// Where a progress entry came from.
public enum ProgressSource: Sendable, Codable, Hashable {
    case manual
    /// An in-app focus/practice timer that ran on this device.
    case timer
    case healthKit
    case motion
    case location
    case integration(name: String)

    /// The classification a source produces by default. Callers may override when they know better.
    public var defaultEvidence: EvidenceClassification {
        switch self {
        case .manual: .selfReported
        case .healthKit, .motion, .location, .timer: .deviceCorroborated
        case .integration: .inferred
        }
    }
}
