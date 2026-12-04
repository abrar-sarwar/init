import Foundation

/// Milo's line for the Today screen, from InIt AI when the person allows it, otherwise the
/// built-in line. Today never waits on it: the built-in line shows first and this replaces it
/// only if a valid answer arrives.
public struct DailyCheckIn: Sendable, Hashable {
    public enum Source: Sendable, Hashable { case live, builtIn }
    public let line: String
    public let source: Source

    public init(line: String, source: Source) {
        self.line = line
        self.source = source
    }
}

/// Fetches and caches the daily check-in.
///
/// - At most one request per (day, context fingerprint): opening Today again, switching tabs or
///   re-rendering costs nothing. A check-in, a new goal or a new day changes the fingerprint.
/// - Concurrent callers share one in-flight request.
/// - After a failure, the same fingerprint is not retried for `failureBackoff`.
/// - With no eligible goals there is nothing specific to say, so no request is made.
public actor DailyCheckInService {
    private let gateway: any AIGatewayClient
    private let settings: any AISettingsStore
    private let builder: AIContextBuilder
    private let now: @Sendable () -> Date
    private var cache: [String: DailyCheckIn] = [:]
    private var failures: [String: Date] = [:]
    private var inFlight: [String: Task<DailyCheckIn?, Never>] = [:]
    public private(set) var requestCount = 0
    public static let failureBackoff: TimeInterval = 15 * 60

    public init(
        gateway: any AIGatewayClient,
        settings: any AISettingsStore,
        builder: AIContextBuilder = AIContextBuilder(),
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.gateway = gateway
        self.settings = settings
        self.builder = builder
        self.now = now
    }

    /// The cache key: the day plus everything the line would be written from.
    nonisolated func fingerprint(_ payload: AIContextPayload) -> String {
        var stable = payload
        stable.localHour = stable.localHour.map { $0 / 6 } // morning, midday, evening, night
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let data = (try? encoder.encode(stable)) ?? Data()
        return "\(payload.localDate ?? "")|\(data.base64EncodedString())"
    }

    /// The AI line, or nil when the built-in line should stay.
    public func line(for context: MiloContext, user: UserID) async -> DailyCheckIn? {
        guard let current = try? await settings.settings(for: user), current.externalProcessing else { return nil }
        let payload = builder.payload(for: .dailyCheckIn, context: context, settings: current, dueToday: context.dueToday)
        guard !(payload.goals ?? []).isEmpty else { return nil }
        let key = "\(user.description)|\(fingerprint(payload))"
        if let cached = cache[key] {
            return cached
        }
        if let failed = failures[key], now().timeIntervalSince(failed) < Self.failureBackoff {
            return nil
        }
        if let running = inFlight[key] {
            return await running.value
        }
        requestCount += 1
        let gateway = gateway
        let task = Task<DailyCheckIn?, Never> {
            guard let response = try? await gateway.perform(AIGatewayRequest(task: .dailyCheckIn, context: payload)),
                  let line = response.line?.trimmingCharacters(in: .whitespacesAndNewlines), !line.isEmpty,
                  line.count <= 180 else { return nil }
            return DailyCheckIn(line: line, source: .live)
        }
        inFlight[key] = task
        let result = await task.value
        inFlight[key] = nil
        if let result {
            cache = [key: result] // only today's current line is worth keeping
        } else {
            failures[key] = now()
        }
        return result
    }

    public func clear() {
        cache = [:]
        failures = [:]
    }
}
