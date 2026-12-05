import Foundation

/// Builds the smallest context each AI task needs from what the app already computed.
///
/// Rules (docs/ai/context-engine.md):
/// - first name only, never the full name, handle, email or phone;
/// - goals by title, category and computed numbers; no app ids (the gateway assigns `g1`, `g2`…);
/// - goals fed by Apple Health or made through a health setup are left out entirely while
///   `AISettings.healthContextAllowed` is false: Health permission is not AI permission;
/// - nothing about friends or circles: not even a count;
/// - at most `maxGoals` goals, titles truncated;
/// - `goals.generate` gets no existing goals at all.
public struct AIContextBuilder: Sendable {
    public static let maxGoals = 8
    public static let maxTitle = 60

    public let calendar: Calendar

    public init(calendar: Calendar = .autoupdatingCurrent) {
        self.calendar = calendar
    }

    /// Whether a goal's data may be sent to an external AI provider.
    public static func isEligible(_ goal: Goal) -> Bool {
        if goal.isArchived {
            return false
        }
        if AISettings.healthContextAllowed {
            return true
        }
        if goal.healthKind != nil {
            return false
        }
        if let source = goal.trackingSource, source.isHealthDerived {
            return false
        }
        return true
    }

    /// The goals that would be sent, in the order they are sent (so `g1` is `result[0]`).
    public func eligibleGoals(_ goals: [MiloContext.GoalState]) -> [MiloContext.GoalState] {
        Array(goals.filter { Self.isEligible($0.goal) }.prefix(Self.maxGoals))
    }

    public func payload(
        for task: AITask,
        context: MiloContext,
        settings: AISettings,
        adjustments: [AccountabilityAdjustment] = [],
        dueToday: Set<GoalID> = [],
        registry: MiloCapabilityRegistry? = nil,
        patterns: [MiloPattern] = []
    ) -> AIContextPayload {
        var payload = AIContextPayload()
        payload.firstName = MiloInteractionEngine.firstName(from: context.displayName).map { String($0.prefix(30)) }
        payload.style = settings.accountabilityStyle.rawValue
        switch task {
        case .goalsGenerate:
            payload.interests = Array(context.interests.prefix(8)).map(AIWireNames.wire)
            return payload
        case .miloChat, .miloPlan, .dailyCheckIn:
            break
        }
        let conversational = task == .miloChat || task == .miloPlan
        let components = calendar.dateComponents([.year, .month, .day, .hour], from: context.now)
        if let year = components.year, let month = components.month, let day = components.day {
            payload.localDate = String(format: "%04d-%02d-%02d", year, month, day)
        }
        payload.localHour = components.hour
        if conversational {
            payload.interests = Array(context.interests.prefix(8)).map(AIWireNames.wire)
        }
        let goals = eligibleGoals(context.goals)
        payload.goals = goals.map { state in
            let goal = state.goal
            let snapshot = state.snapshot
            let isDuration = goal.target.metric == .duration
            let scale = isDuration ? 60.0 : 1.0
            return AIContextPayload.GoalLine(
                title: String(goal.title.prefix(Self.maxTitle)),
                category: AIWireNames.wire(goal.category),
                cadence: AIWireNames.cadence(goal.target.cadence),
                metric: AIWireNames.metric(goal.target.metric),
                target: goal.target.value / scale,
                unit: goal.target.metric.unitLabel,
                progress: (snapshot.accumulatedValue / scale * 10).rounded() / 10,
                done: snapshot.isComplete,
                dueToday: dueToday.contains(goal.id),
                streak: snapshot.currentStreak,
                recent: nil
            )
        }
        let due = goals.filter { dueToday.isEmpty || dueToday.contains($0.goal.id) }
        payload.today = .init(due: due.count, done: due.count { $0.snapshot.isComplete })
        if conversational {
            let refs = Dictionary(uniqueKeysWithValues: goals.enumerated().map { ($1.goal.id, "g\($0 + 1)") })
            if let registry {
                payload.can = registry.actions.map(\.rawValue)
                payload.features = registry.capabilities.map(\.rawValue)
            }
            // Only kinds, and only about goals that are being sent. A pattern about a left-out goal is left out too.
            let patternLines = patterns.prefix(6).compactMap { pattern -> AIContextPayload.Pattern? in
                guard let goal = pattern.goalID else { return .init(kind: pattern.kind.rawValue, ref: nil) }
                return refs[goal].map { .init(kind: pattern.kind.rawValue, ref: $0) }
            }
            payload.patterns = patternLines.isEmpty ? nil : patternLines
            let lines = adjustments.prefix(3).compactMap { adjustment -> AIContextPayload.Adjustment? in
                guard let ref = refs[adjustment.goalID] else { return nil }
                let scale = goals.first { $0.goal.id == adjustment.goalID }?.goal.target.metric == .duration ? 60.0 : 1.0
                return .init(ref: ref, kind: adjustment.kind.rawValue, from: adjustment.from / scale, to: adjustment.to / scale)
            }
            payload.adjustments = lines.isEmpty ? nil : lines
        }
        return payload
    }

    /// The last few turns of the conversation, text only, for short-term context.
    public static func history(from messages: [MiloChatMessage], limit: Int = 6) -> [AIGatewayRequest.Turn] {
        messages.suffix(limit).map {
            AIGatewayRequest.Turn(role: $0.role == .user ? .user : .milo, text: String($0.text.prefix(400)))
        }
    }
}

public extension TrackingSourceID {
    /// Sources whose numbers come from Apple Health (or health-derived insights).
    var isHealthDerived: Bool {
        TrackingSource.source(self)?.permission == .health || TrackingRegistry.personalInsightSources.contains(self)
    }
}
