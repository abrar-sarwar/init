import Foundation
import InItCore

#if DEBUG
    /// DEBUG-ONLY stand-in for HealthKit itself, for the end-to-end UI flow on a simulator whose Health
    /// store is empty. It exists only in Debug builds and the composition root installs it only when the
    /// app is launched with `--ui-test-device-health` and `INIT_UITEST_HEALTH_DAYS` is set.
    ///
    /// What it replaces: only the HealthKit read. Its events look like the real provider's: not sample,
    /// device-corroborated, `day-yyyy-MM-dd` dedup keys from the calendar day, stable ids, noon stamps
    /// (`TrackingEvent.dayStamp`), whole-day periods. Everything after the provider (coordinator,
    /// store, group link planner, outbox, consent, `record_commitment_contribution`) is the production
    /// path. It proves NOTHING about real HealthKit: that stays unverified until the device checklist runs.
    ///
    /// Script: `{"steps":{"0":9100,"-1":8200},"authorization":"requested"}`. Keys of `steps` are day
    /// offsets from today in the device calendar (0 = today, -1 = yesterday). `authorization` is
    /// `requested` (default: reading is allowed straight away, which also survives a relaunch) or
    /// `notDetermined` (the person is asked, as on a fresh install).
    public actor UITestDeviceHealthProvider: AppleHealthAuthorizing {
        public static let launchArgument = "--ui-test-device-health"
        public static let environmentKey = "INIT_UITEST_HEALTH_DAYS"

        public nonisolated let sourceIDs = [TrackingSourceID.healthSteps]
        public nonisolated let isFixture = true
        public private(set) var requestedSources: [[TrackingSourceID]] = []
        private var status: TrackingAuthorization
        private let steps: [Int: Double]
        private let calendar: Calendar

        public init(steps: [Int: Double], status: TrackingAuthorization = .requested, calendar: Calendar = .autoupdatingCurrent) {
            self.steps = steps
            self.status = status
            self.calendar = calendar
        }

        /// Builds the provider from the launch arguments and environment, or nil when either is missing or
        /// the script does not parse (a bad script must not silently fall back to anything else).
        public static func fromLaunch(
            arguments: [String] = ProcessInfo.processInfo.arguments,
            environment: [String: String] = ProcessInfo.processInfo.environment,
            calendar: Calendar = .autoupdatingCurrent
        ) -> UITestDeviceHealthProvider? {
            guard arguments.contains(launchArgument), let json = environment[environmentKey] else { return nil }
            return parse(json, calendar: calendar)
        }

        public static func parse(_ json: String, calendar: Calendar = .autoupdatingCurrent) -> UITestDeviceHealthProvider? {
            guard let data = json.data(using: .utf8),
                  let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let raw = root["steps"] as? [String: Any] else { return nil }
            var steps: [Int: Double] = [:]
            for (key, value) in raw {
                guard let offset = Int(key), offset <= 0, let number = value as? NSNumber, number.doubleValue > 0 else { return nil }
                steps[offset] = number.doubleValue
            }
            let status: TrackingAuthorization = (root["authorization"] as? String) == "notDetermined" ? .notDetermined : .requested
            return UITestDeviceHealthProvider(steps: steps, status: status, calendar: calendar)
        }

        public func healthAuthorizationStatus() async -> TrackingAuthorization {
            status
        }

        public func requestHealthAuthorization() async -> TrackingAuthorization {
            status = .requested
            return status
        }

        public func requestHealthAuthorization(for sources: [TrackingSourceID]) async -> TrackingAuthorization {
            requestedSources.append(sources)
            guard !sources.isEmpty else { return status }
            return await requestHealthAuthorization()
        }

        public func availability(for source: TrackingSourceID) async -> TrackingAvailability {
            .available
        }

        public func authorization(for source: TrackingSourceID) async -> TrackingAuthorization {
            status
        }

        public func requestAuthorization(for source: TrackingSourceID) async -> TrackingAuthorization {
            await requestHealthAuthorization()
        }

        public func events(for source: TrackingSourceID, since anchor: TrackingAnchor?, now: Date) async throws -> TrackingBatch {
            guard source == .healthSteps else { throw TrackingError.unsupportedSource }
            let today = calendar.startOfDay(for: now)
            var events: [TrackingEvent] = []
            for (offset, value) in steps.sorted(by: { $0.key < $1.key }) {
                guard let day = calendar.date(byAdding: .day, value: offset, to: today),
                      let next = calendar.date(byAdding: .day, value: 1, to: day) else { continue }
                let key = TrackingEvent.dayDedupKey(dayStart: day, calendar: calendar)
                events.append(TrackingEvent(
                    id: StableID.uuid("\(source.rawValue)|\(key)"), sourceID: source, dedupKey: key, measurement: value.rounded(),
                    unit: .steps, timestamp: TrackingEvent.dayStamp(day, now: now), periodStart: day, periodEnd: next,
                    evidence: .deviceCorroborated
                ))
            }
            return TrackingBatch(events: events, anchor: TrackingAnchor(lastSync: now))
        }
    }
#endif
