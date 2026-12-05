import Foundation

/// The AI tasks the app may request. Mirrors the gateway's task registry
/// (`supabase/functions/_shared/ai/tasks.ts`); anything else is rejected server-side.
public enum AITask: String, Codable, Sendable, CaseIterable {
    case miloChat = "milo.chat"
    case dailyCheckIn = "milo.daily_checkin"
    case goalsGenerate = "goals.generate"
    /// Fitting several commitments together. Same contract as chat; the gateway may route it to a larger model.
    case miloPlan = "milo.plan"
}

/// What the app sends to the InIt AI gateway. Never contains a user id (identity comes from the
/// verified session), app record ids, raw Health samples, location or anyone else's data.
public struct AIGatewayRequest: Encodable, Sendable, Equatable {
    public struct Turn: Codable, Sendable, Hashable {
        public enum Role: String, Codable, Sendable { case user, milo }
        public let role: Role
        public let text: String
        public init(role: Role, text: String) {
            self.role = role
            self.text = text
        }
    }

    public let task: AITask
    /// Idempotency key: a retried request with the same id gets the first answer, not a second model call.
    public let requestId: UUID
    public let message: String?
    public let history: [Turn]
    public let context: AIContextPayload

    public init(task: AITask, requestId: UUID = UUID(), message: String? = nil, history: [Turn] = [], context: AIContextPayload) {
        self.task = task
        self.requestId = requestId
        self.message = message
        self.history = history
        self.context = context
    }
}

/// The minimised context for one request. Built only by `AIContextBuilder`.
public struct AIContextPayload: Codable, Sendable, Hashable {
    public struct GoalLine: Codable, Sendable, Hashable {
        public struct Recent: Codable, Sendable, Hashable {
            public let met: Int
            public let of: Int
        }

        public let title: String
        public let category: String
        public let cadence: String
        public let metric: String
        public let target: Double
        public let unit: String
        public let progress: Double
        public let done: Bool
        public let dueToday: Bool
        public let streak: Int?
        public let recent: Recent?
    }

    public struct Today: Codable, Sendable, Hashable {
        public let due: Int
        public let done: Int
    }

    public struct Adjustment: Codable, Sendable, Hashable {
        /// `g1`, `g2`… in the order of `goals`. The model never sees an app id.
        public let ref: String
        public let kind: String
        public let from: Double
        public let to: Double
    }

    public var firstName: String?
    public var localDate: String?
    public var localHour: Int?
    public var style: String?
    public var interests: [String]?
    public var goals: [GoalLine]?
    public var today: Today?
    public var adjustments: [Adjustment]?
    /// Action kinds this person can use (`MiloCapabilityRegistry.actions`). The gateway drops any other action.
    public var can: [String]?
    /// What InIt offers this person, so Milo never describes a feature they don't have.
    public var features: [String]?
    /// Patterns InIt inferred on the device, by kind only; never free text.
    public var patterns: [Pattern]?

    public struct Pattern: Codable, Sendable, Hashable {
        public let kind: String
        public let ref: String?
    }

    public init() {}
}

/// A goal draft as the model returned it, after the gateway's schema check. Still untrusted:
/// `AIGoalDraftValidator` turns it into a `GoalProposal` or rejects it.
public struct AIGoalDraft: Codable, Sendable, Hashable {
    public var title: String
    public var category: String
    public var description: String?
    public var metric: String
    public var unit: String
    public var target: Double
    public var cadence: String
    public var difficulty: String
    public var milestone: String?
    public var explanation: String

    public init(
        title: String, category: String, description: String? = nil, metric: String, unit: String, target: Double,
        cadence: String, difficulty: String, milestone: String? = nil, explanation: String
    ) {
        self.title = title
        self.category = category
        self.description = description
        self.metric = metric
        self.unit = unit
        self.target = target
        self.cadence = cadence
        self.difficulty = difficulty
        self.milestone = milestone
        self.explanation = explanation
    }
}

public struct AIGatewayResponse: Decodable, Sendable, Hashable {
    public enum Source: String, Decodable, Sendable { case model, cache, safety }
    public struct Usage: Decodable, Sendable, Hashable {
        public let inputTokens: Int
        public let outputTokens: Int
        public let costMicros: Int
        public init(inputTokens: Int, outputTokens: Int, costMicros: Int) {
            self.inputTokens = inputTokens
            self.outputTokens = outputTokens
            self.costMicros = costMicros
        }
    }

    public let task: AITask
    public let requestId: UUID
    public let source: Source
    public let reply: String?
    public let line: String?
    public let intent: String?
    public let goal: AIGoalDraft?
    /// One typed action, already checked by the gateway against `can`. Checked again on the device.
    public let action: AIWireAction?
    /// Model sentences the gateway removed (invented numbers, claims of changes).
    public let repaired: Int?
    public let model: String?
    public let usage: Usage

    public init(
        task: AITask, requestId: UUID, source: Source, reply: String? = nil, line: String? = nil, intent: String? = nil,
        goal: AIGoalDraft? = nil, action: AIWireAction? = nil, repaired: Int? = nil, model: String? = nil,
        usage: Usage = Usage(inputTokens: 0, outputTokens: 0, costMicros: 0)
    ) {
        self.task = task
        self.requestId = requestId
        self.source = source
        self.reply = reply
        self.line = line
        self.intent = intent
        self.goal = goal
        self.action = action
        self.repaired = repaired
        self.model = model
        self.usage = usage
    }
}

/// Why an AI request did not produce an answer. Every case has a deterministic fallback in the app.
public enum AIGatewayError: Error, Sendable, Equatable {
    /// AI is switched off (the global kill switch or this build's flag).
    case disabled
    case unauthenticated
    /// The person has not agreed to external AI processing.
    case consentRequired
    /// InIt AI is open only to invited alpha testers and this account isn't one (enforced by the server, 0044).
    case notEnrolled
    case rateLimited
    case budgetExhausted
    case quotaExhausted
    case timeout
    case unavailable
    case invalidResponse
    case invalidRequest
    case offline
    case cancelled

    /// Whether trying again later might work.
    public var isRetryable: Bool {
        switch self {
        case .timeout, .unavailable, .invalidResponse, .offline, .rateLimited: true
        default: false
        }
    }

    /// The gateway's error code (`GatewayErrorCode` in orchestrator.ts).
    public init(code: String) {
        switch code {
        case "disabled": self = .disabled
        case "unauthenticated": self = .unauthenticated
        case "consent_required": self = .consentRequired
        case "not_enrolled": self = .notEnrolled
        case "rate_limited": self = .rateLimited
        case "budget_exhausted": self = .budgetExhausted
        case "quota_exhausted": self = .quotaExhausted
        case "timeout": self = .timeout
        case "invalid_response": self = .invalidResponse
        case "invalid_request": self = .invalidRequest
        default: self = .unavailable
        }
    }
}

/// The app's only route to AI inference. Implementations: the Supabase Edge Function client
/// (`SupabaseAIGateway`) and a deterministic mock (`MockAIGateway`). Swapping one for the other
/// changes no view, view model or domain rule.
public protocol AIGatewayClient: Sendable {
    func perform(_ request: AIGatewayRequest) async throws -> AIGatewayResponse
}

/// Converts between `GoalCategory` raw values (`habitReduction`) and the wire form (`habit_reduction`).
public enum AIWireNames {
    public static func wire(_ category: GoalCategory) -> String {
        category.rawValue.reduce(into: "") { result, character in
            if character.isUppercase {
                result += "_" + character.lowercased()
            } else {
                result.append(character)
            }
        }
    }

    public static func category(_ wire: String) -> GoalCategory? {
        GoalCategory.allCases.first { self.wire($0) == wire }
    }

    public static func cadence(_ cadence: GoalCadence) -> String {
        switch cadence {
        case .daily: "daily"
        case .weekly: "weekly"
        case .monthly: "monthly"
        case .total: "total"
        }
    }

    public static func metric(_ metric: GoalMetric) -> String {
        switch metric {
        case .count: "count"
        case .duration: "duration"
        case .quantity: "quantity"
        case .completion: "completion"
        }
    }
}
