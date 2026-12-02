import Foundation

public extension AchievementID {
    static let focusFiveHours = AchievementID("focus-five-hours")
    static let deepWork = AchievementID("deep-work")
    static let focusDays = AchievementID("focus-days")
    static let academicComeback = AchievementID("academic-comeback")
    static let focusTogether = AchievementID("focus-together")
    static let studyBuddies = AchievementID("study-buddies")
    static let lockedInTogether = AchievementID("locked-in-together")
    static let wholePod = AchievementID("whole-pod")
    static let libraryLegends = AchievementID("library-legends")
    static let lockedIn = AchievementID("locked-in")
    static let unstoppable = AchievementID("unstoppable")
    static let centuryClub = AchievementID("century-club")
    static let stillGrowing = AchievementID("still-growing")
    static let growingTogether = AchievementID("growing-together")
    static let podPower = AchievementID("pod-power")
    static let betterTogether = AchievementID("better-together")
    static let dayOneCrew = AchievementID("day-one-crew")
    static let theEncourager = AchievementID("the-encourager")
    static let roadRunner = AchievementID("road-runner")
    static let theLongWay = AchievementID("the-long-way")
    static let gymRegular = AchievementID("gym-regular")
    static let aboveAndBeyond = AchievementID("above-and-beyond")
    static let atPeace = AchievementID("at-peace")
    static let lockedZone = AchievementID("locked-zone")
    static let academicWeapon = AchievementID("academic-weapon")
    static let earlyBird = AchievementID("early-bird")
    static let comebackSeason = AchievementID("comeback-season")
    static let dayOne = AchievementID("day-one")
    static let firstPod = AchievementID("first-pod")
    static let milosBestFriend = AchievementID("milos-best-friend")
    static let winterSprout = AchievementID("season-winter-2026")
    static let springBloom = AchievementID("season-spring-2027")
    static let summerSprint = AchievementID("season-summer-2027")
    static let autumnHarvest = AchievementID("season-autumn-2027")
    static let yearOfTheGarden = AchievementID("year-2027")
}

/// Windows are UTC midnight boundaries; they are catalog data, so a new season is a new row.
public enum AchievementSeason {
    public static func utc(_ year: Int, _ month: Int, _ day: Int) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        return calendar.date(from: DateComponents(year: year, month: month, day: day)) ?? Date(timeIntervalSince1970: 0)
    }

    /// ⚠️ Provisional: the first six weeks from the day this system shipped in development. Set it to
    /// the real store release window when that date is fixed (a catalog row change, version bump).
    public static let launch = AchievementWindow(start: utc(2026, 12, 1), end: utc(2027, 1, 15))
    public static let winter2026 = AchievementWindow(start: utc(2026, 12, 1), end: utc(2027, 3, 1))
    public static let spring2027 = AchievementWindow(start: utc(2027, 3, 1), end: utc(2027, 6, 1))
    public static let summer2027 = AchievementWindow(start: utc(2027, 6, 1), end: utc(2027, 9, 1))
    public static let autumn2027 = AchievementWindow(start: utc(2027, 9, 1), end: utc(2027, 12, 1))
    public static let year2027 = AchievementWindow(start: utc(2027, 1, 1), end: utc(2028, 1, 1))
}

public extension AchievementCatalog {
    /// Every achievement, with the exact condition each one uses. The conditions are tested at the
    /// boundary (target - 1 does not unlock, target does) in `AchievementCatalogTests`.
    static let definitions: [AchievementDefinition] = baseDefinitions + focusDefinitions

    /// Focus Mode 2.0: personal and shared focus milestones. Seeded by migration 0030. None of them ever takes anything away.
    static let focusDefinitions: [AchievementDefinition] = [
        AchievementDefinition(
            id: .focusFiveHours, title: "Five Hours In", detail: "Focus for 5 hours in total.",
            artworkID: "hourglass-pod", symbolName: "timer", category: .productivity, rarity: .common,
            target: 300, rule: .sum(.focusMinutes), miloLine: "Five quiet hours."
        ),
        AchievementDefinition(
            id: .deepWork, title: "Deep Work", detail: "Finish one focus session of 90 minutes or more.",
            artworkID: "owl-book", symbolName: "moon.stars.fill", category: .productivity, rarity: .uncommon,
            target: 1, rule: .count(.deepFocusSessions), miloLine: "Ninety minutes, undisturbed."
        ),
        AchievementDefinition(
            id: .focusDays, title: "Showing Up to Focus", detail: "Focus on seven different days.",
            artworkID: "vine-ladder", symbolName: "calendar", category: .productivity, rarity: .uncommon,
            target: 7, rule: .count(.focusDays), miloLine: "Seven days of sitting down to it."
        ),
        AchievementDefinition(
            id: .academicComeback, title: "Academic Comeback", detail: "Focus for 25 hours on study.",
            artworkID: "owl-book", symbolName: "graduationcap.fill", category: .productivity, rarity: .uncommon,
            target: 1500, rule: .sum(.studyFocusMinutes), miloLine: "Twenty-five hours of studying. Look at you."
        ),
        AchievementDefinition(
            id: .focusTogether, title: "Focus Together", detail: "Finish your first focus session with a friend.",
            artworkID: "pod-row", symbolName: "person.2.fill", category: .social, rarity: .common,
            target: 1, rule: .count(.sharedFocusSessions), miloLine: "Better with company."
        ),
        AchievementDefinition(
            id: .studyBuddies, title: "Study Buddies", detail: "Finish five focus sessions with the same friend.",
            artworkID: "pod-row", symbolName: "book.pages", category: .social, rarity: .uncommon,
            target: 5, rule: .partnerSessions, miloLine: "Five sessions side by side."
        ),
        AchievementDefinition(
            id: .lockedInTogether, title: "Locked In Together", detail: "Focus for 10 hours with friends.",
            artworkID: "hourglass-pod", symbolName: "lock.fill", category: .social, rarity: .uncommon,
            target: 600, rule: .sum(.sharedFocusMinutes), miloLine: "Ten hours of quiet, together."
        ),
        AchievementDefinition(
            id: .wholePod, title: "The Whole Pod", detail: "Finish a focus session with every circle member who joined it.",
            artworkID: "pod-row", symbolName: "person.3.fill", category: .circle, rarity: .uncommon,
            target: 1, rule: .count(.wholeCircleFocusSessions), miloLine: "Everyone in the pod, at once."
        ),
        AchievementDefinition(
            id: .libraryLegends, title: "Library Legends", detail: "Study for 100 hours together with friends.",
            artworkID: "owl-book", symbolName: "building.columns.fill", category: .social, rarity: .uncommon,
            target: 6000, rule: .sum(.sharedStudyFocusMinutes), miloLine: "A hundred hours of studying, together."
        ),
    ]

    static let baseDefinitions: [AchievementDefinition] = [
        // MARK: The original nine. Same ids; the rules now read events.

        // Unlocks when the first commitment is created.
        AchievementDefinition(
            id: .firstGoal, title: "First step", detail: "Create your first commitment.",
            artworkID: "seedling", symbolName: "flag.fill", category: .personal, rarity: .common,
            target: 1, rule: .count(.goalsCreated), miloLine: "Every pod starts with one seed."
        ),
        // Unlocks when one commitment period is completed.
        AchievementDefinition(
            id: .firstCommitment, title: "Showed up", detail: "Meet a commitment for the first time.",
            artworkID: "sprout", symbolName: "checkmark.seal.fill", category: .consistency, rarity: .common,
            target: 1, rule: .count(.commitmentsCompleted), rewardID: "hat:crown", miloLine: "That counts. It always counts."
        ),
        // Unlocks on the first focus session of at least a minute.
        AchievementDefinition(
            id: .firstFocusSession, title: "Deep focus", detail: "Finish a focus session with the timer.",
            artworkID: "hourglass-leaf", symbolName: "timer", category: .productivity, rarity: .common,
            target: 1, rule: .count(.focusSessions), rewardID: "hat:party", miloLine: "Quiet work is still work."
        ),
        // Unlocks on the 7th distinct calendar day with progress. Days do not need to be in a row.
        AchievementDefinition(
            id: .sevenDays, title: "Seven days in", detail: "Make progress on seven different days. They don't need to be in a row.",
            artworkID: "seven-leaves", symbolName: "calendar", category: .consistency, rarity: .common,
            target: 7, rule: .count(.activeDays), rewardID: "outfit:astronaut", miloLine: "Seven days of showing up."
        ),
        // Unlocks on the first circle joined or created.
        AchievementDefinition(
            id: .firstCircle, title: "Found your people", detail: "Join or start a circle.",
            artworkID: "pod-open", symbolName: "person.3.fill", category: .circle, rarity: .common,
            target: 1, rule: .count(.circlesJoinedOrCreated), rewardID: "accessory:sunglasses", serverEligible: true,
            miloLine: "Better in a pod."
        ),
        // Unlocks on the first challenge joined.
        AchievementDefinition(
            id: .firstChallenge, title: "Game on", detail: "Join your first challenge.",
            artworkID: "vine-flag", symbolName: "trophy.fill", category: .social, rarity: .common,
            target: 1, rule: .count(.challengesJoined), rewardID: "outfit:cowboy", miloLine: "Let's go."
        ),
        // Unlocks on the first contribution to a shared challenge total.
        AchievementDefinition(
            id: .firstContribution, title: "Team player", detail: "Add progress to a shared challenge.",
            artworkID: "pod-hands", symbolName: "hands.clap.fill", category: .social, rarity: .common,
            target: 1, rule: .count(.challengeContributions), rewardID: "accessory:medal", miloLine: "You moved the whole pod."
        ),
        // Unlocks on the first challenge finished (ended with progress, or a shared target reached).
        AchievementDefinition(
            id: .challengeFinisher, title: "Finisher", detail: "See a challenge through to the end.",
            artworkID: "laurel", symbolName: "medal.fill", category: .social, rarity: .uncommon,
            target: 1, rule: .count(.challengesCompleted), rewardID: "background:night", serverEligible: true,
            miloLine: "You saw it through."
        ),
        // Unlocks on the first journey shared.
        AchievementDefinition(
            id: .firstSharedJourney, title: "Storyteller", detail: "Share part of your journey.",
            artworkID: "page-leaf", symbolName: "book.pages.fill", category: .social, rarity: .common,
            target: 1, rule: .count(.journeysShared), miloLine: "Thanks for letting us in."
        ),

        // MARK: Consistency

        // 7 consecutive scheduled days of one commitment. Rest days are skipped, never counted as a miss.
        AchievementDefinition(
            id: .lockedIn, title: "Locked In", detail: "Keep one commitment on seven scheduled days in a row. Rest days don't break it.",
            artworkID: "vine-ladder", symbolName: "lock.fill", category: .consistency, rarity: .uncommon,
            target: 7, rule: .streak, rewardID: "expression:proud", miloLine: "Seven in a row. Steady."
        ),
        // 30 consecutive scheduled days.
        AchievementDefinition(
            id: .unstoppable, title: "Unstoppable", detail: "Keep one commitment on thirty scheduled days in a row.",
            artworkID: "vine-tower", symbolName: "flame.fill", category: .consistency, rarity: .rare,
            target: 30, rule: .streak, rewardID: "accessory:ember", miloLine: "Thirty days. That's a habit now."
        ),
        // 100 commitment periods completed, across all commitments.
        AchievementDefinition(
            id: .centuryClub, title: "Century Club", detail: "Complete 100 commitments.",
            artworkID: "pod-hundred", symbolName: "100.circle.fill", category: .consistency, rarity: .rare,
            target: 100, rule: .count(.commitmentsCompleted), rewardID: "hat:laurel", miloLine: "A hundred pods and counting."
        ),
        // 365 commitment periods completed.
        AchievementDefinition(
            id: .stillGrowing, title: "Still Growing", detail: "Complete 365 commitments.",
            artworkID: "great-tree", symbolName: "tree.fill", category: .consistency, rarity: .legendary,
            target: 365, rule: .count(.commitmentsCompleted), rewardID: "hat:canopy", miloLine: "A whole year of showing up."
        ),

        // MARK: Circles and social

        // First completion of a commitment that is shared with a circle.
        AchievementDefinition(
            id: .growingTogether, title: "Growing Together", detail: "Complete a commitment you share with a circle.",
            artworkID: "twin-sprouts", symbolName: "leaf.fill", category: .circle, rarity: .common,
            target: 1, rule: .count(.circleCommitmentsCompleted), miloLine: "Your pod felt that."
        ),
        // 7 completions of circle-shared commitments.
        AchievementDefinition(
            id: .betterTogether, title: "Better Together", detail: "Complete seven commitments you share with a circle.",
            artworkID: "pod-row", symbolName: "person.2.fill", category: .circle, rarity: .uncommon,
            target: 7, rule: .count(.circleCommitmentsCompleted), miloLine: "Seven times, side by side."
        ),
        // A collective challenge the person took part in reached its shared target. Checked by the server.
        AchievementDefinition(
            id: .podPower, title: "Pod Power", detail: "Complete a collective challenge with your circle.",
            artworkID: "pod-burst", symbolName: "bolt.fill", category: .circle, rarity: .rare,
            target: 1, rule: .count(.collectiveChallengesCompleted), rewardID: "accessory:podpin", serverEligible: true,
            miloLine: "All of you, one finish line."
        ),
        // Was in a circle at the moment it was created (as its founder or among its first members).
        AchievementDefinition(
            id: .dayOneCrew, title: "Day One Crew", detail: "Be in a circle from the day it begins.",
            artworkID: "first-seeds", symbolName: "sparkles", category: .circle, rarity: .rare,
            target: 1, rule: .count(.circlesAtCreation), rewardID: "decoration:fireflies", serverEligible: true,
            miloLine: "You were there at the start."
        ),
        // Creates a circle.
        AchievementDefinition(
            id: .firstPod, title: "First Pod", detail: "Start your first circle.",
            artworkID: "pod-single", symbolName: "plus.circle.fill", category: .circle, rarity: .common,
            target: 1, rule: .count(.circlesCreated), serverEligible: true, miloLine: "You planted a pod."
        ),
        // 25 encouragements counted: at most 5 different people per day, each person once per day.
        AchievementDefinition(
            id: .theEncourager, title: "The Encourager", detail: "Cheer on friends. Up to five different people a day count.",
            artworkID: "heart-leaf", symbolName: "heart.fill", category: .social, rarity: .uncommon,
            target: 25, rule: .encouragement(dailyCap: 5), miloLine: "Kind words travel."
        ),

        // MARK: Movement (health-derived, evaluated on this phone only)

        // 100,000 steps in total. Each day counts once, at its highest total.
        AchievementDefinition(
            id: .roadRunner, title: "Road Runner", detail: "Walk 100,000 steps in total.",
            artworkID: "boots", symbolName: "shoeprints.fill", category: .activity, rarity: .uncommon,
            target: 100_000, rule: .sum(.steps), rewardID: "shoes:trailblazers", healthDerived: true, miloLine: "Those steps add up."
        ),
        // 100 km of walking and running in total.
        AchievementDefinition(
            id: .theLongWay, title: "The Long Way", detail: "Cover 100 km on foot.",
            artworkID: "winding-path", symbolName: "map.fill", category: .activity, rarity: .rare,
            target: 100_000, rule: .sum(.distanceMeters), rewardID: "shoes:hikers", healthDerived: true,
            miloLine: "The scenic route, a hundred km of it."
        ),
        // 50 days with a workout that a device corroborated (Health workout, or a detected gym visit).
        AchievementDefinition(
            id: .gymRegular, title: "Gym Regular", detail: "Work out on 50 days, confirmed by your phone or watch.",
            artworkID: "dumbbell-pod", symbolName: "dumbbell.fill", category: .activity, rarity: .rare,
            target: 50, rule: .count(.verifiedWorkoutDays), rewardID: "accessory:sweatband", healthDerived: true,
            miloLine: "Fifty days of work."
        ),
        // 1,000 flights of stairs climbed in total.
        AchievementDefinition(
            id: .aboveAndBeyond, title: "Above and Beyond", detail: "Climb 1,000 flights of stairs.",
            artworkID: "stair-vine", symbolName: "stairs", category: .activity, rarity: .rare,
            target: 1000, rule: .sum(.flightsClimbed), rewardID: "background:summit", healthDerived: true, miloLine: "Higher and higher."
        ),
        // 100 mindful minutes in total.
        AchievementDefinition(
            id: .atPeace, title: "At Peace", detail: "Spend 100 mindful minutes.",
            artworkID: "lotus", symbolName: "leaf.circle.fill", category: .personal, rarity: .common,
            target: 100, rule: .sum(.mindfulMinutes), healthDerived: true, miloLine: "Breathe. You earned it."
        ),

        // MARK: Focus

        // 10 hours of focus sessions (600 minutes).
        AchievementDefinition(
            id: .lockedZone, title: "Locked Zone", detail: "Focus for 10 hours in total.",
            artworkID: "hourglass-pod", symbolName: "scope", category: .productivity, rarity: .uncommon,
            target: 600, rule: .sum(.focusMinutes), miloLine: "Ten hours of quiet."
        ),
        // 100 hours of focus sessions (6,000 minutes).
        AchievementDefinition(
            id: .academicWeapon, title: "Academic Weapon", detail: "Focus for 100 hours in total.",
            artworkID: "owl-book", symbolName: "graduationcap.fill", category: .productivity, rarity: .epic,
            target: 6000, rule: .sum(.focusMinutes), rewardID: "hat:gradcap", miloLine: "A hundred hours. Remarkable."
        ),

        // MARK: Personal

        // Completions before 9 am on 14 different days.
        AchievementDefinition(
            id: .earlyBird, title: "Early Bird", detail: "Complete a commitment before 9 am on 14 different days.",
            artworkID: "sunrise", symbolName: "sunrise.fill", category: .personal, rarity: .uncommon,
            target: 14, rule: .count(.earlyMorningDays), miloLine: "The early light suits you."
        ),
        // A completion of a daily commitment after 7 or more days with none. Framed as a return.
        AchievementDefinition(
            id: .comebackSeason, title: "Comeback Season", detail: "Come back to a daily commitment after a week away. Restarting counts.",
            artworkID: "return-leaf", symbolName: "arrow.uturn.up.circle.fill", category: .personal, rarity: .uncommon,
            target: 1, rule: .comeback(gapDays: 7), rewardID: "expression:waving", miloLine: "Welcome back. I saved your seat."
        ),
        // Version 2: Milo reaches the Sapling growth stage (MiloGrowth, ADR 0018). Version 1 counted eight owned
        // cosmetics as a stand-in; unlocks earned that way stay valid (an unlock is kept at every version).
        AchievementDefinition(
            id: .milosBestFriend, version: 2, title: "Milo's Best Friend", detail: "Help Milo grow to the Sapling stage.",
            artworkID: "milo-badge", symbolName: "pawprint.fill", category: .personal, rarity: .rare,
            target: MiloGrowthStage.bestFriend, rule: .milo(.growthStage), rewardID: "accessory:charm",
            miloLine: "Best-dressed pea in the pod."
        ),

        // MARK: Special and seasonal (windows are data)

        // Any activity inside the launch window.
        AchievementDefinition(
            id: .dayOne, title: "Day One", detail: "Be here in the first weeks.",
            artworkID: "first-light", symbolName: "star.fill", category: .special, rarity: .epic,
            target: 1, rule: .count(.anyActivity), rewardID: "background:firstlight", window: AchievementSeason.launch,
            miloLine: "You were early. I remember."
        ),
        // 20 completions in the winter 2026-27 window.
        AchievementDefinition(
            id: .winterSprout, title: "Winter Sprout", detail: "Complete 20 commitments this winter (Dec 2026 to Feb 2027).",
            artworkID: "frost-sprout", symbolName: "snowflake", category: .seasonal, rarity: .rare,
            target: 20, rule: .count(.commitmentsCompleted), rewardID: "hat:frostcap", window: AchievementSeason.winter2026,
            miloLine: "Green in the cold."
        ),
        AchievementDefinition(
            id: .springBloom, title: "Spring Bloom", detail: "Complete 20 commitments this spring (Mar to May 2027).",
            artworkID: "blossom", symbolName: "camera.macro", category: .seasonal, rarity: .rare,
            target: 20, rule: .count(.commitmentsCompleted), rewardID: "hat:tulip", window: AchievementSeason.spring2027,
            miloLine: "Everything is blooming."
        ),
        AchievementDefinition(
            id: .summerSprint, title: "Summer Sprint", detail: "Complete 20 commitments this summer (Jun to Aug 2027).",
            artworkID: "sun-pod", symbolName: "sun.max.fill", category: .seasonal, rarity: .rare,
            target: 20, rule: .count(.commitmentsCompleted), rewardID: "accessory:lei", window: AchievementSeason.summer2027,
            miloLine: "Long days, good ones."
        ),
        AchievementDefinition(
            id: .autumnHarvest, title: "Autumn Harvest", detail: "Complete 20 commitments this autumn (Sep to Nov 2027).",
            artworkID: "harvest-leaf", symbolName: "leaf.fill", category: .seasonal, rarity: .rare,
            target: 20, rule: .count(.commitmentsCompleted), rewardID: "hat:acorn", window: AchievementSeason.autumn2027,
            miloLine: "Time to gather it in."
        ),
        // 200 completions in calendar year 2027.
        AchievementDefinition(
            id: .yearOfTheGarden, title: "Year of the Garden", detail: "Complete 200 commitments during 2027.",
            artworkID: "garden-year", symbolName: "calendar.badge.checkmark", category: .seasonal, rarity: .epic,
            target: 200, rule: .count(.commitmentsCompleted), rewardID: "background:garden", window: AchievementSeason.year2027,
            miloLine: "A full garden."
        ),
    ]

    static func definition(_ id: AchievementID) -> AchievementDefinition? {
        definitions.first { $0.id == id }
    }

    /// Title and detail for any achievement id, new or original.
    static func copy(for id: AchievementID) -> (title: String, detail: String)? {
        definition(id).map { ($0.title, $0.detail) } ?? achievement(id).map { ($0.title, $0.detail) }
    }
}
