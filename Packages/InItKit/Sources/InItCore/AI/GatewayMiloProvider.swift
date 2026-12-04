import Foundation

/// Milo backed by InIt AI, with the built-in rules always underneath.
///
/// Order for every message:
/// 1. `AISafetyScreen`: crisis, medical and unsafe-diet messages get a fixed answer; nothing leaves the device.
/// 2. Consent: without the person's consent to external processing, the built-in rules answer.
/// 3. Routing: goal requests go to `goals.generate`, everything else to `milo.chat`.
/// 4. The gateway call. Any failure (offline, timeout, limits, kill switch) falls back to the
///    built-in rules, and the reply says it came from them.
/// 5. Goal drafts pass `AIGoalDraftValidator`; a rejected draft is never shown as a proposal.
///
/// It returns text and proposals only: it cannot create goals, record progress or change visibility.
public struct GatewayMiloProvider: MiloModelProvider {
    private let gateway: any AIGatewayClient
    private let settings: any AISettingsStore
    private let userID: UserID
    private let fallback: any MiloModelProvider
    private let builder: AIContextBuilder

    public init(
        gateway: any AIGatewayClient,
        settings: any AISettingsStore,
        userID: UserID,
        fallback: any MiloModelProvider = RuleBasedMiloProvider(),
        builder: AIContextBuilder = AIContextBuilder()
    ) {
        self.gateway = gateway
        self.settings = settings
        self.userID = userID
        self.fallback = fallback
        self.builder = builder
    }

    public var isLiveModel: Bool {
        true
    }

    public func reply(to message: String, history: [MiloChatMessage], context: MiloContext) async throws -> MiloReply {
        if let screened = AISafetyScreen.screen(message) {
            return MiloReply(text: screened.reply, mood: .thinking, source: .safety)
        }
        let current = await (try? settings.settings(for: userID)) ?? .off
        guard current.externalProcessing else {
            var reply = try await fallback.reply(to: message, history: history, context: context)
            reply.source = .builtIn
            return reply
        }
        let task: AITask = GoalIntentRouter.wantsGoal(message) ? .goalsGenerate : .miloChat
        // The current message is the last item of `history` when sent from the conversation; drop it.
        let earlier = history.last?.role == .user && history.last?.text == message ? Array(history.dropLast()) : history
        let request = AIGatewayRequest(
            task: task,
            message: message,
            history: AIContextBuilder.history(from: earlier, limit: task == .goalsGenerate ? 2 : 6),
            context: builder.payload(
                for: task, context: context, settings: current, adjustments: context.adjustments, dueToday: context.dueToday
            )
        )
        let response: AIGatewayResponse
        do {
            try Task.checkCancellation()
            response = try await gateway.perform(request)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            let reason = error as? AIGatewayError ?? .unavailable
            if reason == .cancelled {
                throw CancellationError()
            }
            var reply = try await fallback.reply(to: message, history: history, context: context)
            reply.source = .fallback(reason)
            return reply
        }
        return interpret(response, message: message, history: history, context: context)
    }

    private func interpret(_ response: AIGatewayResponse, message: String, history: [MiloChatMessage], context: MiloContext) -> MiloReply {
        let source: MiloReplySource = response.source == .safety ? .safety : .live
        let text = (response.reply ?? response.line ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        var proposal: GoalProposal?
        if let draft = response.goal, case let .success(valid) = AIGoalDraftValidator.proposal(from: draft) {
            proposal = valid
        }
        guard !text.isEmpty else {
            return MiloReply(
                text: "I couldn't answer just now. Try again in a moment.",
                mood: .thinking,
                source: .fallback(.invalidResponse)
            )
        }
        return MiloReply(
            text: text,
            proposal: proposal,
            mood: Self.mood(for: response.intent, hasProposal: proposal != nil),
            source: source
        )
    }

    static func mood(for intent: String?, hasProposal: Bool) -> MiloMood {
        if hasProposal {
            return .cheering
        }
        switch intent {
        case "celebrate": return .cheering
        case "support", "decline", "reflect": return .thinking
        case "rest": return .sleepy
        default: return .happy
        }
    }
}

/// Decides, without a model, whether a message is asking for a new goal.
public enum GoalIntentRouter {
    private static let asks = [
        #"\bi (?:want|wanna|need|would like|'d like|d like|hope) to\b"#, #"\bhelp me (?:start|build|get|stop|quit|learn|become)\b"#,
        #"\b(?:new|set a|make a|create a|start a) (?:goal|habit|commitment)\b"#, #"\bi(?:'m| am) trying to\b"#,
        #"\b(?:stop|quit) (?:vaping|smoking|drinking)\b"#,
    ]
    private static let notGoal = [
        #"\bhow (?:am i|is my|are my|'s my)\b"#, #"\bmy (?:week|progress|day)\b"#, #"\bplan my day\b"#, #"\bpep talk\b"#,
        #"\b(?:goal|habit|commitment)s? (?:is|are) (?:too|so)\b"#,
    ]

    public static func wantsGoal(_ message: String) -> Bool {
        func any(_ patterns: [String]) -> Bool {
            patterns.contains { message.range(of: $0, options: [.regularExpression, .caseInsensitive]) != nil }
        }
        return any(asks) && !any(notGoal)
    }
}
