#if DEBUG
    import Foundation
    import InItCore
    import InItFixtures
    import Testing

    /// The DEBUG-only HealthKit stand-in used by the end-to-end UI flow. It replaces only the HealthKit read.
    @Suite("UI-test device Health stand-in")
    struct UITestDeviceHealthProviderTests {
        private var calendar: Calendar {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
            return calendar
        }

        private var now: Date {
            // 2026-12-02 15:30 Berlin
            calendar.date(from: DateComponents(year: 2026, month: 12, day: 2, hour: 15, minute: 30))!
        }

        @Test func emitsNonSampleDeviceCorroboratedDayEventsWithTheRealKeyFormat() async throws {
            let provider = try #require(UITestDeviceHealthProvider.parse(#"{"steps":{"0":9100,"-1":8200,"-2":7600}}"#, calendar: calendar))
            let batch = try await provider.events(for: .healthSteps, since: nil, now: now)
            #expect(batch.events.count == 3)
            let keys = Set(batch.events.map(\.dedupKey))
            #expect(keys == ["day-2026-12-02", "day-2026-12-01", "day-2026-11-30"])
            for event in batch.events {
                #expect(!event.isSample)
                #expect(event.evidence == .deviceCorroborated)
                #expect(event.unit == .steps)
                #expect(event.sourceID == .healthSteps)
                #expect(event.dedupKey == TrackingEvent.dayDedupKey(dayStart: event.periodStart, calendar: calendar))
                #expect(event.id == StableID.uuid("\(TrackingSourceID.healthSteps.rawValue)|\(event.dedupKey)"))
                #expect(event.periodEnd == calendar.date(byAdding: .day, value: 1, to: event.periodStart))
                #expect(event.timestamp == TrackingEvent.dayStamp(event.periodStart, now: now))
            }
            let today = try #require(batch.events.first { $0.dedupKey == "day-2026-12-02" })
            #expect(today.measurement == 9100)
        }

        @Test func readingTwiceGivesTheSameIdentities() async throws {
            let provider = try #require(UITestDeviceHealthProvider.parse(#"{"steps":{"0":5000,"-1":6000}}"#, calendar: calendar))
            let first = try await provider.events(for: .healthSteps, since: nil, now: now).events
            let second = try await provider.events(for: .healthSteps, since: nil, now: now.addingTimeInterval(600)).events
            #expect(first.map(\.id) == second.map(\.id))
        }

        @Test func authorizationDefaultsToRequestedAndCanStartUndetermined() async throws {
            let allowed = try #require(UITestDeviceHealthProvider.parse(#"{"steps":{"0":1}}"#, calendar: calendar))
            #expect(await allowed.healthAuthorizationStatus() == .requested)
            #expect(await allowed.availability(for: .healthSteps).isAvailable)
            let asked = try #require(UITestDeviceHealthProvider.parse(
                #"{"steps":{"0":1},"authorization":"notDetermined"}"#,
                calendar: calendar
            ))
            #expect(await asked.healthAuthorizationStatus() == .notDetermined)
            _ = await asked.requestHealthAuthorization(for: [.healthSteps])
            #expect(await asked.healthAuthorizationStatus() == .requested)
            #expect(await asked.requestedSources == [[.healthSteps]])
        }

        @Test func onlyStepsAreProvided() async throws {
            let provider = try #require(UITestDeviceHealthProvider.parse(#"{"steps":{"0":1}}"#, calendar: calendar))
            #expect(provider.sourceIDs == [.healthSteps])
            await #expect(throws: TrackingError.self) {
                _ = try await provider.events(for: .healthSleep, since: nil, now: now)
            }
        }

        @Test func aBadScriptIsRefusedRatherThanIgnored() {
            #expect(UITestDeviceHealthProvider.parse("not json", calendar: calendar) == nil)
            #expect(UITestDeviceHealthProvider.parse(#"{"steps":{"1":9000}}"#, calendar: calendar) == nil) // future day
            #expect(UITestDeviceHealthProvider.parse(#"{"steps":{"0":-5}}"#, calendar: calendar) == nil)
            #expect(UITestDeviceHealthProvider.parse(#"{"steps":{"x":5}}"#, calendar: calendar) == nil)
        }

        @Test func installsOnlyWithTheLaunchArgumentAndTheScript() {
            let script = #"{"steps":{"0":1}}"#
            #expect(UITestDeviceHealthProvider
                .fromLaunch(arguments: [], environment: [UITestDeviceHealthProvider.environmentKey: script]) == nil)
            #expect(UITestDeviceHealthProvider.fromLaunch(arguments: ["--ui-test-device-health"], environment: [:]) == nil)
            #expect(UITestDeviceHealthProvider.fromLaunch(
                arguments: ["--ui-test-device-health"], environment: [UITestDeviceHealthProvider.environmentKey: script]
            ) != nil)
        }
    }
#endif
