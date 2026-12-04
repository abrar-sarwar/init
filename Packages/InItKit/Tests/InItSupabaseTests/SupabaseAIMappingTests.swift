import Foundation
import InItCore
import Supabase
import Testing
@testable import InItSupabase

@Suite("InIt AI on Supabase: wire mapping")
struct SupabaseAIMappingTests {
    @Test("Gateway errors map to the app's errors from the body, then the status")
    func errors() {
        func http(_ code: Int, _ body: String) -> any Error {
            FunctionsError.httpError(code: code, data: Data(body.utf8))
        }
        #expect(SupabaseAIGateway.map(http(503, #"{"ok":false,"error":"disabled","retryable":false}"#)) == .disabled)
        #expect(SupabaseAIGateway.map(http(403, #"{"ok":false,"error":"consent_required"}"#)) == .consentRequired)
        #expect(SupabaseAIGateway.map(http(429, #"{"ok":false,"error":"rate_limited"}"#)) == .rateLimited)
        #expect(SupabaseAIGateway.map(http(429, #"{"ok":false,"error":"budget_exhausted"}"#)) == .budgetExhausted)
        #expect(SupabaseAIGateway.map(http(503, #"{"ok":false,"error":"quota_exhausted"}"#)) == .quotaExhausted)
        #expect(SupabaseAIGateway.map(http(504, #"{"ok":false,"error":"timeout","retryable":true}"#)) == .timeout)
        #expect(SupabaseAIGateway.map(http(502, #"{"ok":false,"error":"invalid_response"}"#)) == .invalidResponse)
        #expect(SupabaseAIGateway.map(http(401, "unauthorized")) == .unauthenticated)
        #expect(SupabaseAIGateway.map(http(404, "not found")) == .disabled)
        #expect(SupabaseAIGateway.map(http(500, "")) == .unavailable)
        #expect(SupabaseAIGateway.map(URLError(.notConnectedToInternet)) == .offline)
        #expect(SupabaseAIGateway.map(URLError(.timedOut)) == .timeout)
        #expect(SupabaseAIGateway.map(CancellationError()) == .cancelled)
    }

    @Test("The request body carries no user id and decodes the gateway's answer")
    func wire() throws {
        let request = AIGatewayRequest(task: .goalsGenerate, message: "I want to run", context: AIContextPayload())
        let json = try String(decoding: JSONEncoder().encode(request), as: UTF8.self)
        #expect(json.contains(#""task":"goals.generate""#))
        #expect(!json.lowercased().contains("user"))
        let answer = #"""
        {"ok":true,"task":"goals.generate","requestId":"\#(request.requestId.uuidString.lowercased())","source":"model",
         "reply":"Here's a start.","goal":{"title":"Run","category":"fitness","metric":"count","unit":"runs","target":3,
         "cadence":"weekly","difficulty":"gentle","explanation":"Easy."},"model":"gemini-3.5-flash-lite",
         "usage":{"inputTokens":800,"outputTokens":120,"costMicros":540}}
        """#
        let response = try JSONDecoder().decode(AIGatewayResponse.self, from: Data(answer.utf8))
        #expect(response.requestId == request.requestId)
        #expect(response.goal?.target == 3)
        #expect(response.usage.costMicros == 540)
    }

    @Test("Settings and memories map to their rows and back")
    func rows() {
        let user = UserID()
        let settings = AISettings(externalProcessing: true, memoryEnabled: true, accountabilityStyle: .gentle)
        let row = SupabaseAISettingsStore.row(settings, user: user)
        #expect(row.user_id == user.description.lowercased())
        #expect(SupabaseAISettingsStore.settings(row) == settings)
        let memory = MiloMemory(
            ownerID: user,
            kind: .goalContext,
            content: "Training for a 5K",
            source: .userStated,
            consent: .approved,
            createdAt: Date(timeIntervalSince1970: 1_800_000_000)
        )
        #expect(SupabaseMiloMemoryRepository.memory(SupabaseMiloMemoryRepository.row(memory)) == memory)
        #expect(SupabaseMiloMemoryRepository.row(memory).kind == "goal_context")
    }
}
