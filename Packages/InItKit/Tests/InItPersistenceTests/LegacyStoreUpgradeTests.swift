import Foundation
import InItCore
import InItPersistence
import Testing

/// Req 20 (app side): an update reads the local store an older build left on the phone without losing anything.
/// The files below were written by the shipped builds' own code, not typed by hand: `release/accountability-rc1`
/// (02078bd) and `release/alpha-1` (30027c9) InItCore + InItPersistence, built from `git archive`, writing through their
/// own LocalGoalRepository, LocalProfileRepository and LocalDashboardStore. They lack what was added since (for example
/// `matchingConsent` in rc1, the dashboard's section order, hidden sections and priority goals in both). The avatar is a
/// file URL into the old app container, which iOS moves on update.
@Suite("Req 20: an update reads an older local store without loss")
struct LegacyStoreUpgradeTests {
    private let me = UserID(UUID(uuidString: "11111111-1111-4111-8111-111111111111")!)
    private let run = GoalID(UUID(uuidString: "22222222-2222-4222-8222-222222222201")!)
    private let read = GoalID(UUID(uuidString: "22222222-2222-4222-8222-222222222202")!)
    private let meditate = GoalID(UUID(uuidString: "22222222-2222-4222-8222-222222222203")!)
    private let start = Date(timeIntervalSince1970: 1_793_520_000) // 2026-11-01T08:00:00Z
    private let day: TimeInterval = 86_400

    /// A store directory holding the given files, as the older build left them.
    private func store(_ files: [String: String]) throws -> (LocalStore, URL) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("legacy-store-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for (key, contents) in files {
            try Data(contents.utf8).write(to: directory.appendingPathComponent("\(key).json"))
        }
        return (LocalStore(directory: directory), directory)
    }

    private func checkGoals(_ goals: LocalGoalRepository) async throws {
        let active = try await goals.goals(ownedBy: me).sorted { $0.title < $1.title }
        #expect(active.map(\.id) == [read, run])
        let running = try #require(active.first { $0.id == run })
        #expect(running.title == "Run 3 times a week" && running.detail == "Easy pace")
        #expect(running.category == .fitness && running.visibility == .private && running.tracking == .manual)
        #expect(running.target == GoalTarget(metric: .count(unitLabel: "runs"), value: 3, cadence: .weekly))
        #expect(running.createdAt == start && running.startDate == start)
        #expect(running.schedule?.weekdays == [2, 4, 6])
        #expect(running.schedule?.reminders == [ReminderTime(hour: 7, minute: 30)])
        #expect(running.schedule?.timeZoneIdentifier == "Europe/Berlin")
        #expect(running.matchingConsent == .unset && !running.sharesProgress && running.sharedWith.isEmpty)
        #expect(running.healthKind == nil && running.objectiveID == nil)
        let reading = try #require(active.first { $0.id == read })
        #expect(reading.target == GoalTarget(metric: .count(unitLabel: "pages"), value: 20, cadence: .daily))
        #expect(reading.schedule == nil)
        #expect(await goals.archivedGoals(ownedBy: me).map(\.id) == [meditate], "the archived goal is kept, still archived")

        let runs = try await goals.entries(for: run).sorted { $0.recordedAt < $1.recordedAt }
        #expect(runs.map(\.value) == [1, 1])
        #expect(runs.map(\.recordedAt) == [start.addingTimeInterval(day), start.addingTimeInterval(3 * day)])
        #expect(runs.map(\.source) == [.manual, .timer])
        #expect(runs.map(\.evidence) == [.selfReported, .deviceCorroborated])
        #expect(runs.first?.note == "Felt good")
        let pages = try await goals.entries(for: read)
        #expect(pages.map(\.value) == [25] && pages.first?.recordedAt == start.addingTimeInterval(2 * day))
    }

    @Test("Goals and check-ins from rc1 and alpha-1 are all read, field by field, and nothing is set aside")
    func goalsAndCheckIns() async throws {
        for legacy in [LegacyStore.rc1Goals, LegacyStore.alpha1Goals] {
            let (store, directory) = try store(["goals": legacy])
            defer { try? FileManager.default.removeItem(at: directory) }
            try await checkGoals(LocalGoalRepository(store: store))
            #expect(await store.quarantined(key: "goals").isEmpty, "the old file was read, not quarantined")
        }
    }

    @Test("The first save after the update rewrites the store in the new shape and loses nothing")
    func firstSaveKeepsEverything() async throws {
        let (store, directory) = try store(["goals": LegacyStore.rc1Goals])
        defer { try? FileManager.default.removeItem(at: directory) }
        let goals = LocalGoalRepository(store: store)
        try await goals.record(ProgressEntry(goalID: run, value: 1, recordedAt: start.addingTimeInterval(5 * day)))
        // A new launch: a fresh repository reads the rewritten file.
        let relaunched = LocalGoalRepository(store: LocalStore(directory: directory))
        #expect(try await relaunched.entries(for: run).count == 3)
        #expect(try await relaunched.goals(ownedBy: me).count == 2)
        #expect(await relaunched.archivedGoals(ownedBy: me).count == 1)
        #expect(await store.quarantined(key: "goals").isEmpty)
    }

    @Test("The profile from rc1 is read whole, and its photo is found in the app's new container")
    func profile() async throws {
        let (store, directory) = try store(["profiles": LegacyStore.rc1Profiles])
        defer { try? FileManager.default.removeItem(at: directory) }
        let profile = try await LocalProfileRepository(store: store).profile(for: me)
        #expect(profile.handle == "sam_reads" && profile.displayName == "Sam" && profile.bio == "Trying to read more")
        #expect(profile.themeID == "matcha" && profile.interests == [.reading, .fitness] && profile.participation == .withFriends)
        #expect(profile.onboardingCompletedAt == start && profile.joinedAt == start)
        #expect(profile.miloAppearance?.colorID == "peach" && profile.miloAppearance?.hatID == "beanie")
        #expect(profile.showsMiloToOthers == false && !profile.sharesMilo)
        #expect(
            profile.avatarURL == store.mediaDirectory.appendingPathComponent("avatar-1.jpg"),
            "the photo URL points into this install's media folder, not the old container"
        )
        #expect(profile.bannerURL == nil)
        #expect(await store.quarantined(key: "profiles").isEmpty)
    }

    @Test("The arranged Today dashboard from rc1 is kept, with today's sections in their default order")
    func dashboard() async throws {
        let (store, directory) = try store(["dashboards": LegacyStore.rc1Dashboards])
        defer { try? FileManager.default.removeItem(at: directory) }
        let configuration = try #require(await LocalDashboardStore(store: store).configuration(for: me))
        #expect(configuration.modules == [
            DashboardModule(.reading),
            DashboardModule(.customMeasurement, goalID: run),
            DashboardModule(.water)
        ])
        #expect(configuration.isCustomized)
        #expect(configuration.sections == TodaySection.defaultOrder)
        #expect(configuration.hiddenSections.isEmpty && configuration.priorityGoals.isEmpty)
        #expect(await store.quarantined(key: "dashboards").isEmpty)
    }
}

/// The files, verbatim (except that SwiftFormat trimmed the whitespace-only lines inside empty JSON objects and arrays).
/// Generated by running the release branches' own repositories (see the suite's comment).
private enum LegacyStore {
    /// `goals.json` as written by release/accountability-rc1 (02078bd).
    static let rc1Goals = #"""
    {
      "entries" : [
        {
          "evidence" : "selfReported",
          "goalID" : "22222222-2222-4222-8222-222222222201",
          "id" : "33333333-3333-4333-8333-333333333301",
          "note" : "Felt good",
          "recordedAt" : "2026-11-02T08:00:00Z",
          "source" : {
            "manual" : {

            }
          },
          "value" : 1
        },
        {
          "evidence" : "deviceCorroborated",
          "goalID" : "22222222-2222-4222-8222-222222222201",
          "id" : "33333333-3333-4333-8333-333333333302",
          "recordedAt" : "2026-11-04T08:00:00Z",
          "source" : {
            "timer" : {

            }
          },
          "value" : 1
        },
        {
          "evidence" : "selfReported",
          "goalID" : "22222222-2222-4222-8222-222222222202",
          "id" : "33333333-3333-4333-8333-333333333303",
          "recordedAt" : "2026-11-03T08:00:00Z",
          "source" : {
            "manual" : {

            }
          },
          "value" : 25
        }
      ],
      "goals" : [
        {
          "category" : "fitness",
          "createdAt" : "2026-11-01T08:00:00Z",
          "detail" : "Easy pace",
          "id" : "22222222-2222-4222-8222-222222222201",
          "isArchived" : false,
          "ownerID" : "11111111-1111-4111-8111-111111111111",
          "schedule" : {
            "reminders" : [
              {
                "hour" : 7,
                "minute" : 30
              }
            ],
            "timeZoneIdentifier" : "Europe\/Berlin",
            "weekdays" : [
              6,
              2,
              4
            ]
          },
          "sharedWith" : [

          ],
          "sharesProgress" : false,
          "startDate" : "2026-11-01T08:00:00Z",
          "target" : {
            "bound" : "atLeast",
            "cadence" : {
              "weekly" : {

              }
            },
            "metric" : {
              "count" : {
                "unitLabel" : "runs"
              }
            },
            "value" : 3
          },
          "title" : "Run 3 times a week",
          "tracking" : "manual",
          "visibility" : "private"
        },
        {
          "category" : "reading",
          "createdAt" : "2026-11-02T08:00:00Z",
          "id" : "22222222-2222-4222-8222-222222222202",
          "isArchived" : false,
          "ownerID" : "11111111-1111-4111-8111-111111111111",
          "sharedWith" : [

          ],
          "sharesProgress" : false,
          "startDate" : "2026-11-02T08:00:00Z",
          "target" : {
            "bound" : "atLeast",
            "cadence" : {
              "daily" : {

              }
            },
            "metric" : {
              "count" : {
                "unitLabel" : "pages"
              }
            },
            "value" : 20
          },
          "title" : "Read 20 pages",
          "tracking" : "manual",
          "visibility" : "private"
        },
        {
          "category" : "wellness",
          "createdAt" : "2026-11-01T08:00:00Z",
          "id" : "22222222-2222-4222-8222-222222222203",
          "isArchived" : true,
          "ownerID" : "11111111-1111-4111-8111-111111111111",
          "sharedWith" : [

          ],
          "sharesProgress" : false,
          "startDate" : "2026-11-01T08:00:00Z",
          "target" : {
            "bound" : "atLeast",
            "cadence" : {
              "daily" : {

              }
            },
            "metric" : {
              "duration" : {

              }
            },
            "value" : 600
          },
          "title" : "Meditate",
          "tracking" : "manual",
          "visibility" : "private"
        }
      ]
    }
    """#

    /// `profiles.json` as written by release/accountability-rc1 (02078bd).
    static let rc1Profiles = #"""
    [
      {
        "avatarURL" : "file:\/\/\/private\/var\/mobile\/Containers\/Data\/Application\/0A1B2C3D-OLD\/Library\/Application%20Support\/InIt\/development\/media\/avatar-1.jpg",
        "bio" : "Trying to read more",
        "displayName" : "Sam",
        "handle" : "sam_reads",
        "id" : "11111111-1111-4111-8111-111111111111",
        "interests" : [
          "reading",
          "fitness"
        ],
        "joinedAt" : "2026-11-01T08:00:00Z",
        "miloAppearance" : {
          "accessoryID" : "none",
          "backgroundID" : "none",
          "colorID" : "peach",
          "decorationID" : "none",
          "expressionID" : "auto",
          "hatID" : "beanie",
          "headLeafID" : "none",
          "outfitID" : "classic",
          "shoesID" : "none",
          "version" : 2
        },
        "onboardingCompletedAt" : "2026-11-01T08:00:00Z",
        "participation" : "withFriends",
        "showsMiloToOthers" : false,
        "themeID" : "matcha"
      }
    ]
    """#

    /// `dashboards.json` as written by release/accountability-rc1 (02078bd).
    static let rc1Dashboards = #"""
    {
      "11111111-1111-4111-8111-111111111111" : {
        "isCustomized" : true,
        "modules" : [
          {
            "kind" : "reading"
          },
          {
            "goalID" : "22222222-2222-4222-8222-222222222201",
            "kind" : "customMeasurement"
          },
          {
            "kind" : "water"
          }
        ]
      }
    }
    """#

    /// `goals.json` as written by release/alpha-1 (30027c9): rc1's shape plus `matchingConsent`.
    static let alpha1Goals = #"""
    {
      "entries" : [
        {
          "evidence" : "selfReported",
          "goalID" : "22222222-2222-4222-8222-222222222201",
          "id" : "33333333-3333-4333-8333-333333333301",
          "note" : "Felt good",
          "recordedAt" : "2026-11-02T08:00:00Z",
          "source" : {
            "manual" : {

            }
          },
          "value" : 1
        },
        {
          "evidence" : "deviceCorroborated",
          "goalID" : "22222222-2222-4222-8222-222222222201",
          "id" : "33333333-3333-4333-8333-333333333302",
          "recordedAt" : "2026-11-04T08:00:00Z",
          "source" : {
            "timer" : {

            }
          },
          "value" : 1
        },
        {
          "evidence" : "selfReported",
          "goalID" : "22222222-2222-4222-8222-222222222202",
          "id" : "33333333-3333-4333-8333-333333333303",
          "recordedAt" : "2026-11-03T08:00:00Z",
          "source" : {
            "manual" : {

            }
          },
          "value" : 25
        }
      ],
      "goals" : [
        {
          "category" : "fitness",
          "createdAt" : "2026-11-01T08:00:00Z",
          "detail" : "Easy pace",
          "id" : "22222222-2222-4222-8222-222222222201",
          "isArchived" : false,
          "matchingConsent" : "unset",
          "ownerID" : "11111111-1111-4111-8111-111111111111",
          "schedule" : {
            "reminders" : [
              {
                "hour" : 7,
                "minute" : 30
              }
            ],
            "timeZoneIdentifier" : "Europe\/Berlin",
            "weekdays" : [
              4,
              6,
              2
            ]
          },
          "sharedWith" : [

          ],
          "sharesProgress" : false,
          "startDate" : "2026-11-01T08:00:00Z",
          "target" : {
            "bound" : "atLeast",
            "cadence" : {
              "weekly" : {

              }
            },
            "metric" : {
              "count" : {
                "unitLabel" : "runs"
              }
            },
            "value" : 3
          },
          "title" : "Run 3 times a week",
          "tracking" : "manual",
          "visibility" : "private"
        },
        {
          "category" : "reading",
          "createdAt" : "2026-11-02T08:00:00Z",
          "id" : "22222222-2222-4222-8222-222222222202",
          "isArchived" : false,
          "matchingConsent" : "unset",
          "ownerID" : "11111111-1111-4111-8111-111111111111",
          "sharedWith" : [

          ],
          "sharesProgress" : false,
          "startDate" : "2026-11-02T08:00:00Z",
          "target" : {
            "bound" : "atLeast",
            "cadence" : {
              "daily" : {

              }
            },
            "metric" : {
              "count" : {
                "unitLabel" : "pages"
              }
            },
            "value" : 20
          },
          "title" : "Read 20 pages",
          "tracking" : "manual",
          "visibility" : "private"
        },
        {
          "category" : "wellness",
          "createdAt" : "2026-11-01T08:00:00Z",
          "id" : "22222222-2222-4222-8222-222222222203",
          "isArchived" : true,
          "matchingConsent" : "unset",
          "ownerID" : "11111111-1111-4111-8111-111111111111",
          "sharedWith" : [

          ],
          "sharesProgress" : false,
          "startDate" : "2026-11-01T08:00:00Z",
          "target" : {
            "bound" : "atLeast",
            "cadence" : {
              "daily" : {

              }
            },
            "metric" : {
              "duration" : {

              }
            },
            "value" : 600
          },
          "title" : "Meditate",
          "tracking" : "manual",
          "visibility" : "private"
        }
      ]
    }
    """#
}
