import Foundation
import Testing
@testable import InItDesignSystem

@Suite("The finale's year starts in today's season")
struct FinaleSeasonTests {
    private func date(month: Int) throws -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
        return try #require(calendar.date(from: DateComponents(year: 2026, month: month, day: 15)))
    }

    @Test("Months map to seasons, flipped south of the equator")
    func seasonsByMonth() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
        let north: [Int: Season] = [12: .winter, 1: .winter, 3: .spring, 6: .summer, 9: .autumn, 11: .autumn]
        for (month, season) in north {
            #expect(try Season.of(date(month: month), calendar: calendar) == season)
        }
        #expect(try Season.of(date(month: 12), calendar: calendar, southern: true) == .summer)
        #expect(try Season.of(date(month: 6), calendar: calendar, southern: true) == .winter)
    }

    @Test("A December year goes winter, spring, summer, autumn, and back to winter")
    func decemberYear() {
        let names = stride(from: 0.0, through: 6.0, by: 0.05).map { TimelapseTimeline.season(atAge: $0, starting: .winter) }
        var order: [String] = []
        for name in names where order.last != name {
            order.append(name)
        }
        #expect(order == ["Winter", "Spring", "Summer", "Autumn", "Winter again"])
    }

    @Test("Every starting season ends where it started")
    func comesRound() {
        for start in Season.allCases {
            #expect(TimelapseTimeline.season(atAge: 0.5, starting: start) == start.name)
            #expect(TimelapseTimeline.season(atAge: 6, starting: start) == start.name + " again")
        }
    }

    @Test("Winter keeps its leaves and is dressed for the holidays; no other season is")
    func winterIsFestive() {
        #expect(YearLook.look(.winter).festive == 1)
        #expect(YearLook.look(.winter).bare == 0)
        for season in [Season.spring, .summer, .autumn] {
            #expect(YearLook.look(season).festive == 0)
        }
        #expect(YearLook.at(progress: 1, starting: .winter).festive == 1)
        #expect(YearLook.at(progress: 1, starting: .summer).festive == 0)
    }
}
