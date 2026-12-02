import Foundation

/// How a focus session is shaped. Pure data: the clock turns it, with elapsed time, into a phase.
public struct FocusPlan: Sendable, Codable, Hashable {
    public enum Kind: String, Sendable, Codable, CaseIterable, Hashable {
        case quick
        case pomodoro
        case deep
        case stopwatch
        case shared

        public var title: String {
            switch self {
            case .quick: "Quick focus"
            case .pomodoro: "Pomodoro"
            case .deep: "Deep focus"
            case .stopwatch: "Stopwatch"
            case .shared: "Shared focus"
            }
        }

        public var symbolName: String {
            switch self {
            case .quick: "bolt"
            case .pomodoro: "timer"
            case .deep: "moon.stars"
            case .stopwatch: "stopwatch"
            case .shared: "person.2"
            }
        }
    }

    public var kind: Kind
    /// One focus block. Ignored by a stopwatch.
    public var focusSeconds: TimeInterval
    public var breakSeconds: TimeInterval
    public var longBreakSeconds: TimeInterval
    /// A long break replaces the short one after this many focus blocks.
    public var cyclesBeforeLongBreak: Int
    /// Focus blocks in all. `nil` means keep going until the person ends it (Pomodoro only).
    public var totalCycles: Int?

    public static let minimumFocusSeconds: TimeInterval = 60
    public static let maximumFocusSeconds: TimeInterval = 4 * 3600
    public static let maximumCycles = 12

    public init(
        kind: Kind,
        focusSeconds: TimeInterval,
        breakSeconds: TimeInterval = 0,
        longBreakSeconds: TimeInterval = 0,
        cyclesBeforeLongBreak: Int = 4,
        totalCycles: Int? = 1
    ) {
        self.kind = kind
        self.focusSeconds = min(max(focusSeconds, kind == .stopwatch ? 0 : Self.minimumFocusSeconds), Self.maximumFocusSeconds)
        self.breakSeconds = max(0, breakSeconds)
        self.longBreakSeconds = max(0, longBreakSeconds)
        self.cyclesBeforeLongBreak = max(1, cyclesBeforeLongBreak)
        self.totalCycles = totalCycles.map { min(max($0, 1), Self.maximumCycles) }
    }

    // MARK: Presets

    public static func quick(minutes: Int = 25) -> FocusPlan {
        FocusPlan(kind: .quick, focusSeconds: TimeInterval(minutes * 60))
    }

    public static func pomodoro(
        focusMinutes: Int = 25,
        breakMinutes: Int = 5,
        longBreakMinutes: Int? = nil,
        cycles: Int? = 4
    ) -> FocusPlan {
        FocusPlan(
            kind: .pomodoro, focusSeconds: TimeInterval(focusMinutes * 60), breakSeconds: TimeInterval(breakMinutes * 60),
            longBreakSeconds: TimeInterval((longBreakMinutes ?? breakMinutes * 3) * 60), cyclesBeforeLongBreak: 4, totalCycles: cycles
        )
    }

    public static func deep(minutes: Int = 90) -> FocusPlan {
        FocusPlan(kind: .deep, focusSeconds: TimeInterval(minutes * 60))
    }

    public static let stopwatch = FocusPlan(kind: .stopwatch, focusSeconds: 0, totalCycles: nil)

    public static func shared(minutes: Int = 50) -> FocusPlan {
        FocusPlan(kind: .shared, focusSeconds: TimeInterval(minutes * 60))
    }

    public var isOpenEnded: Bool {
        kind == .stopwatch || totalCycles == nil
    }

    /// The same rhythm in the form shared rooms use.
    public var roomRhythm: PomodoroRhythm? {
        guard kind == .pomodoro else { return nil }
        return PomodoroRhythm(focusMinutes: Int(focusSeconds / 60), breakMinutes: Int(breakSeconds / 60))
    }

    // MARK: Schedule

    public enum Block: Sendable, Hashable {
        case focus(index: Int)
        case shortBreak(after: Int)
        case longBreak(after: Int)
    }

    /// The `n`th piece of the schedule (0-based): focus, break, focus, break, ... Ends after the last focus block.
    /// `nil` once the schedule is over. A stopwatch is one endless focus block.
    func block(at n: Int) -> (block: Block, length: TimeInterval?)? {
        if kind == .stopwatch {
            return n == 0 ? (.focus(index: 1), nil) : nil
        }
        let cycles = totalCycles ?? Int.max
        let cycle = n / 2 + 1
        if n.isMultiple(of: 2) {
            return cycle <= cycles ? (.focus(index: cycle), focusSeconds) : nil
        }
        let finished = cycle // the focus block just done
        if let total = totalCycles, finished >= total {
            return nil
        }
        guard breakSeconds > 0 || longBreakSeconds > 0 else { return nil }
        if finished.isMultiple(of: cyclesBeforeLongBreak), longBreakSeconds > 0 {
            return (.longBreak(after: finished), longBreakSeconds)
        }
        return breakSeconds > 0 ? (.shortBreak(after: finished), breakSeconds) : nil
    }

    /// Total length when it has one: all focus blocks and breaks.
    public var totalSeconds: TimeInterval? {
        guard !isOpenEnded else { return nil }
        var total: TimeInterval = 0
        var n = 0
        while let item = block(at: n), let length = item.length {
            total += length
            n += 1
        }
        return total
    }

    /// Focus time when the plan runs to the end.
    public var plannedFocusSeconds: TimeInterval? {
        guard !isOpenEnded else { return nil }
        var total: TimeInterval = 0
        var n = 0
        while let item = block(at: n), let length = item.length {
            if case .focus = item.block {
                total += length
            }
            n += 1
        }
        return total
    }
}
