import Foundation
import InItCore
import InItFixtures
import Testing
@testable import InItFeatures

/// Serves fixed details for one friend and records whether it was asked at all.
private actor StubDetails: FriendProfileDetailsRepository {
    let details: FriendProfileDetails?
    private(set) var calls = 0

    init(_ details: FriendProfileDetails?) {
        self.details = details
    }

    func details(of _: UserID, viewer _: UserID) async throws -> FriendProfileDetails? {
        calls += 1
        return details
    }
}

@MainActor
@Suite("Friend profile view model")
struct FriendProfileViewModelTests {
    private let viewer = UserID()

    private var sample: FriendProfileDetails {
        FriendProfileDetails(
            sharedCircles: [FriendSharedCircle(id: CircleID(), name: "Runners")],
            mutualFriends: [FriendProfile(id: UserID(), handle: "ann", displayName: "Ann")],
            achievements: [
                FriendAchievement(achievementID: AchievementID.dayOne.rawValue, visibility: .friends),
                FriendAchievement(achievementID: AchievementID.firstPod.rawValue, visibility: .privateOnly),
                FriendAchievement(achievementID: AchievementID.roadRunner.rawValue, visibility: .friends),
            ],
            sharedGoals: [FriendSharedGoal(
                id: GoalID(),
                title: "Read",
                circleNames: ["Runners"],
                period: .week,
                fraction: 0.5,
                isComplete: false
            )]
        )
    }

    private func model(
        _ person: FriendProfile, status: FriendConnection.Status?, details: FriendProfileDetails?,
        blocks: InMemoryBlockRepository = InMemoryBlockRepository()
    ) -> (FriendProfileViewModel, StubDetails) {
        let stub = StubDetails(details)
        return (
            FriendProfileViewModel(person: person, status: status, repository: stub, blocks: blocks, circles: nil, viewer: viewer),
            stub
        )
    }

    private func person(showsMilo: Bool, banner: URL? = nil, reward: String? = nil) -> FriendProfile {
        FriendProfile(
            id: UserID(), handle: "maya", displayName: "Maya", equippedBannerID: reward, bannerURL: banner,
            showsMilo: showsMilo, miloAppearance: MiloAppearance(colorID: "peach")
        )
    }

    @Test("A friend's Milo shows in their look when they allow it, and not otherwise")
    func milo() async {
        let (shown, _) = model(person(showsMilo: true), status: .friends, details: sample)
        await shown.load()
        #expect(shown.milo?.colorID == "peach")
        let (hidden, _) = model(person(showsMilo: false), status: .friends, details: sample)
        await hidden.load()
        #expect(hidden.milo == nil)
    }

    @Test("Only achievements shown to friends, never a health-derived one")
    func achievements() async {
        let (viewModel, _) = model(person(showsMilo: true), status: .friends, details: sample)
        await viewModel.load()
        #expect(viewModel.achievements.map(\.id) == [AchievementID.dayOne])
        #expect(viewModel.shared?.sharedCircles.map(\.name) == ["Runners"])
        #expect(viewModel.sharedGoals.map(\.title) == ["Read"])
    }

    @Test("Requests and strangers: no Milo, nothing shared, nothing asked of the server, the plain banner")
    func notFriends() async {
        for status: FriendConnection.Status? in [nil, .incoming, .outgoing] {
            let (viewModel, stub) = model(
                person(showsMilo: true, banner: URL(string: "https://example.invalid/b.jpg")),
                status: status,
                details: sample
            )
            await viewModel.load()
            #expect(!viewModel.isFriend)
            #expect(viewModel.milo == nil)
            #expect(viewModel.shared == nil)
            #expect(viewModel.achievements.isEmpty)
            #expect(viewModel.sharedGoals.isEmpty)
            #expect(viewModel.banner == .pattern)
            #expect(await stub.calls == 0)
        }
    }

    @Test("Across a block there is nothing beyond the basic profile, even for a friend")
    func blocked() async {
        let friend = person(showsMilo: true)
        let blocks = InMemoryBlockRepository()
        await blocks.setBlocked(true, user: viewer, by: friend.id)
        let (viewModel, stub) = model(friend, status: .friends, details: sample, blocks: blocks)
        await viewModel.load()
        #expect(!viewModel.isFriend)
        #expect(viewModel.milo == nil)
        #expect(viewModel.shared == nil)
        #expect(await stub.calls == 0)
    }

    @Test("Banner: the photo first, then the banner they wear, then the default pattern")
    func banner() throws {
        let photo = try #require(URL(string: "https://example.invalid/b.jpg"))
        let (both, _) = model(person(showsMilo: false, banner: photo, reward: "profilebanner:meadow"), status: .friends, details: nil)
        #expect(both.banner == .photo(photo))
        let (reward, _) = model(person(showsMilo: false, reward: "profilebanner:meadow"), status: .friends, details: nil)
        #expect(reward.banner == .reward("profilebanner:meadow"))
        let (plain, _) = model(person(showsMilo: false), status: .friends, details: nil)
        #expect(plain.banner == .pattern)
    }

    @Test("Removing the friendship drops what was shared")
    func unfriend() async {
        let (viewModel, _) = model(person(showsMilo: true), status: .friends, details: sample)
        await viewModel.load()
        #expect(viewModel.shared != nil)
        viewModel.update(status: nil)
        await viewModel.load()
        #expect(viewModel.shared == nil)
        #expect(viewModel.milo == nil)
    }

    @Test("Nothing to show: the server's nil leaves every section empty")
    func nothing() async {
        let (viewModel, _) = model(person(showsMilo: false), status: .friends, details: nil)
        await viewModel.load()
        #expect(viewModel.state == .loaded)
        #expect(viewModel.shared == nil)
        #expect(viewModel.sharedGoals.isEmpty)
    }
}
