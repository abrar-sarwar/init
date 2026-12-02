import Foundation

/// A reading of both the wall clock and a clock that never goes backwards. Timers run on the second, so a person
/// changing the device's time, or the time zone moving, cannot add or remove focus time.
public struct ClockAnchor: Sendable, Codable, Hashable {
    public var wall: Date
    /// Seconds from a clock that keeps counting while the device sleeps and resets only when it restarts.
    public var mono: TimeInterval

    public init(wall: Date, mono: TimeInterval) {
        self.wall = wall
        self.mono = mono
    }
}

public protocol FocusTimeSource: Sendable {
    func sample() -> ClockAnchor
}

public struct SystemFocusTimeSource: FocusTimeSource {
    public init() {}

    public func sample() -> ClockAnchor {
        #if canImport(Darwin)
            let nanos = clock_gettime_nsec_np(CLOCK_MONOTONIC)
            return ClockAnchor(wall: Date(), mono: TimeInterval(nanos) / 1_000_000_000)
        #else
            return ClockAnchor(wall: Date(), mono: ProcessInfo.processInfo.systemUptime)
        #endif
    }
}

public enum FocusPhase: String, Sendable, Codable, Hashable {
    case focus
    case shortBreak
    case longBreak
    case finished

    public var isBreak: Bool {
        self == .shortBreak || self == .longBreak
    }

    public var title: String {
        switch self {
        case .focus: "Focus"
        case .shortBreak: "Break"
        case .longBreak: "Long break"
        case .finished: "Done"
        }
    }
}

public struct FocusClockSnapshot: Sendable, Hashable {
    public let phase: FocusPhase
    /// Time into the current phase.
    public let phaseElapsed: TimeInterval
    /// Time left in the current phase. `nil` for an endless one.
    public let phaseRemaining: TimeInterval?
    public let focusedSeconds: TimeInterval
    public let breakSeconds: TimeInterval
    /// Which focus block, counting from 1.
    public let cycle: Int
    public let totalCycles: Int?
    public let isFinished: Bool
    /// Fraction of the current phase done, 0 to 1. Endless phases return 0.
    public var phaseProgress: Double {
        guard let remaining = phaseRemaining else { return 0 }
        let total = phaseElapsed + remaining
        return total > 0 ? min(1, phaseElapsed / total) : 1
    }
}

/// The state of one running session. Everything is derived from timestamps, so it survives backgrounding, a force
/// quit and a restart: persist this and read it again later.
public struct FocusClock: Sendable, Codable, Hashable {
    public var plan: FocusPlan
    /// When the session was first started (wall time), for the record.
    public var startedAt: Date
    /// Active seconds banked before the current stretch.
    public var banked: TimeInterval
    /// Set while running; `nil` while paused.
    public var anchor: ClockAnchor?
    /// Seconds of break the person skipped. They sit inside break phases and are never counted as focus or break.
    public var skipped: TimeInterval
    /// The most recent reading seen, so a clock that jumped backwards can't shorten a session.
    public var lastSeen: ClockAnchor
    /// For someone joining a room that was already running: how far into the room's plan they arrived. The clock follows
    /// the room's phases from there, and time before they joined is never theirs.
    public var joinOffset: TimeInterval = 0

    public static let maximumActiveSeconds: TimeInterval = 8 * 3600

    public init(plan: FocusPlan, startedAt: ClockAnchor, running: Bool = true, joinOffset: TimeInterval = 0) {
        self.joinOffset = max(0, joinOffset)
        self.plan = plan
        self.startedAt = startedAt.wall
        banked = 0
        anchor = running ? startedAt : nil
        skipped = 0
        lastSeen = startedAt
    }

    public var isRunning: Bool {
        anchor != nil
    }

    /// Seconds since `from`, by the steady clock when the device hasn't restarted, else by the wall clock. Never negative.
    static func delta(from: ClockAnchor, to now: ClockAnchor) -> TimeInterval {
        let mono = now.mono - from.mono
        if mono >= 0 {
            return mono
        }
        return max(0, now.wall.timeIntervalSince(from.wall))
    }

    /// Whether the wall clock disagrees with the steady one by more than a couple of seconds since `from`.
    public func clockWasAdjusted(now: ClockAnchor) -> Bool {
        guard let anchor else { return false }
        let mono = now.mono - anchor.mono
        guard mono >= 0 else { return false }
        return abs(now.wall.timeIntervalSince(anchor.wall) - mono) > 2
    }

    public func activeSeconds(at now: ClockAnchor) -> TimeInterval {
        let running = anchor.map { Self.delta(from: $0, to: now) } ?? 0
        return min(Self.maximumActiveSeconds, banked + running)
    }

    public func snapshot(at now: ClockAnchor) -> FocusClockSnapshot {
        let at = position(total: activeSeconds(at: now) + skipped + joinOffset, skippedBreak: skipped)
        guard joinOffset > 0 else { return at }
        let before = position(total: joinOffset, skippedBreak: 0)
        return FocusClockSnapshot(
            phase: at.phase, phaseElapsed: at.phaseElapsed, phaseRemaining: at.phaseRemaining,
            focusedSeconds: max(0, at.focusedSeconds - before.focusedSeconds), breakSeconds: max(0, at.breakSeconds - before.breakSeconds),
            cycle: at.cycle, totalCycles: at.totalCycles, isFinished: at.isFinished
        )
    }

    func position(total: TimeInterval, skippedBreak skipped: TimeInterval) -> FocusClockSnapshot {
        var remaining = total
        var focused: TimeInterval = 0
        var breaks: TimeInterval = 0
        var n = 0
        while let item = plan.block(at: n) {
            let isFocus: Bool
            var cycle = 1
            switch item.block {
            case let .focus(index):
                isFocus = true
                cycle = index
            case let .shortBreak(after), let .longBreak(after):
                isFocus = false
                cycle = after
            }
            guard let length = item.length else {
                // Endless block (stopwatch): the clock stays here.
                return FocusClockSnapshot(
                    phase: .focus, phaseElapsed: remaining, phaseRemaining: nil, focusedSeconds: focused + remaining,
                    breakSeconds: breaks, cycle: cycle, totalCycles: plan.totalCycles, isFinished: false
                )
            }
            if remaining < length {
                let phase: FocusPhase = isFocus ? .focus : {
                    if case .longBreak = item.block {
                        .longBreak
                    } else {
                        .shortBreak
                    }
                }()
                return FocusClockSnapshot(
                    phase: phase, phaseElapsed: remaining, phaseRemaining: length - remaining,
                    focusedSeconds: focused + (isFocus ? remaining : 0),
                    breakSeconds: max(0, breaks + (isFocus ? 0 : remaining) - skipped),
                    cycle: cycle, totalCycles: plan.totalCycles, isFinished: false
                )
            }
            remaining -= length
            if isFocus {
                focused += length
            } else {
                breaks += length
            }
            n += 1
        }
        return FocusClockSnapshot(
            phase: .finished, phaseElapsed: 0, phaseRemaining: 0, focusedSeconds: focused, breakSeconds: max(0, breaks - skipped),
            cycle: plan.totalCycles ?? n / 2 + 1, totalCycles: plan.totalCycles, isFinished: true
        )
    }

    /// Focus seconds so far, capped at what the plan allows and at `FocusPlan.maximumFocusSeconds` times its blocks.
    public func focusedSeconds(at now: ClockAnchor) -> TimeInterval {
        snapshot(at: now).focusedSeconds
    }

    // MARK: Transitions (all return a new value)

    public func pausing(at now: ClockAnchor) -> FocusClock {
        guard anchor != nil else { return self }
        var next = self
        next.banked = activeSeconds(at: now)
        next.anchor = nil
        next.lastSeen = now
        return next
    }

    public func resuming(at now: ClockAnchor) -> FocusClock {
        guard anchor == nil, !snapshot(at: now).isFinished else { return self }
        var next = self
        next.anchor = now
        next.lastSeen = now
        return next
    }

    /// Skip the rest of the current break. Does nothing during focus.
    public func skippingBreak(at now: ClockAnchor) -> FocusClock {
        let snap = snapshot(at: now)
        guard snap.phase.isBreak, let remaining = snap.phaseRemaining else { return self }
        var next = self
        next.skipped += remaining
        return next
    }

    /// Ends the clock where it stands: banked and stopped.
    public func finishing(at now: ClockAnchor) -> FocusClock {
        pausing(at: now)
    }

    /// When the plan will end if it keeps running, by the steady clock's offset from `now`.
    public func secondsUntilEnd(at now: ClockAnchor) -> TimeInterval? {
        guard let total = plan.totalSeconds else { return nil }
        return max(0, total - skipped - joinOffset - activeSeconds(at: now))
    }

    /// When a running clock reaches its end, as a wall-clock time for scheduling a notification.
    public func plannedEnd(at now: ClockAnchor) -> Date? {
        guard isRunning, let left = secondsUntilEnd(at: now) else { return nil }
        return now.wall.addingTimeInterval(left)
    }

    /// When the next phase begins, for a break notification.
    public func nextPhaseChange(at now: ClockAnchor) -> Date? {
        guard isRunning, let remaining = snapshot(at: now).phaseRemaining, remaining > 0 else { return nil }
        return now.wall.addingTimeInterval(remaining)
    }
}
