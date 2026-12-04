import Foundation
import InItCore
import InItDesignSystem
import Observation

/// One person's profile as the viewer may see it. An accepted friend shows their banner, Milo (when they allow it), what
/// you share, the achievements they show friends and the goals they shared with a circle you are both in. Anyone else,
/// a request in either direction included, shows only name, handle, bio and picture, and nothing at all across a block.
@MainActor
@Observable
final class FriendProfileViewModel {
    enum LoadState: Equatable {
        case idle
        case loading
        case loaded
        /// The extra parts couldn't be loaded. The basic profile still shows.
        case failed
    }

    /// What is drawn across the top.
    enum BannerChoice: Equatable {
        case photo(URL)
        case reward(String)
        case pattern
    }

    let person: FriendProfile
    private(set) var status: FriendConnection.Status?
    private(set) var state: LoadState = .idle
    private(set) var isBlocked = false
    private var details: FriendProfileDetails?
    private var viewerCircles: [CircleID: Circle] = [:]
    private let repository: (any FriendProfileDetailsRepository)?
    private let blocks: any BlockRepository
    private let circles: (any CircleRepository)?
    private let viewer: UserID

    init(
        person: FriendProfile,
        status: FriendConnection.Status?,
        repository: (any FriendProfileDetailsRepository)?,
        blocks: any BlockRepository,
        circles: (any CircleRepository)?,
        viewer: UserID
    ) {
        self.person = person
        self.status = status
        self.repository = repository
        self.blocks = blocks
        self.circles = circles
        self.viewer = viewer
    }

    /// An accepted friend, not blocked either way. Everything beyond the basic profile depends on this.
    var isFriend: Bool {
        status == .friends && !isBlocked && person.id != viewer
    }

    /// The same order as the owner's own Profile (ADR 0036): an earned banner they wear, then their banner photo (only a
    /// picture in their own folder, never an arbitrary link), then the default pattern. Only for an accepted friend.
    var banner: BannerChoice {
        guard isFriend else { return .pattern }
        if let reward = person.equippedBannerID, ProfileBannerStyle(rewardID: reward) != nil {
            return .reward(reward)
        }
        if let url = person.shownPicture(.banner) {
            return .photo(url)
        }
        return .pattern
    }

    /// Their profile photo, only a picture in their own folder.
    var avatar: URL? {
        person.shownPicture(.avatar)
    }

    /// Their Milo in the look they wear, only when they let others see it. `nil`: no Milo section.
    var milo: MiloAppearance? {
        guard isFriend, person.showsMilo else { return nil }
        return person.miloAppearance ?? MiloAppearance()
    }

    /// The parts that need a friendship; `nil` for anyone else, across a block, or before they load.
    var shared: FriendProfileDetails? {
        isFriend ? details : nil
    }

    /// Only unlocks they showed friends, never a health-derived one, newest first, that this build knows how to draw.
    var achievements: [AchievementDefinition] {
        (shared?.achievements ?? [])
            .filter(FriendProfileRules.isShownToFriends)
            .compactMap { AchievementCatalog.definition(AchievementID($0.achievementID)) }
    }

    var sharedGoals: [FriendSharedGoal] {
        shared?.sharedGoals ?? []
    }

    /// The circle to open for a shared one, when this device knows it.
    func circle(_ shared: FriendSharedCircle) -> Circle? {
        viewerCircles[shared.id]
    }

    func update(status: FriendConnection.Status?) {
        self.status = status
        if status != .friends {
            details = nil
        }
    }

    /// After an action on this screen (remove, accept, block): where the viewer now stands, so what needs a friendship
    /// disappears or appears at once, without waiting for the list behind this screen.
    func changed(to status: FriendConnection.Status?) async {
        update(status: status)
        await load()
    }

    func load() async {
        isBlocked = await blocks.hidden(from: viewer).contains(person.id)
        guard isFriend, let repository else {
            details = nil
            state = .loaded
            return
        }
        state = .loading
        do {
            let loaded = try await repository.details(of: person.id, viewer: viewer)
            guard !Task.isCancelled else { return }
            details = loaded
            if let circles, let loaded, !loaded.sharedCircles.isEmpty {
                let mine = await (try? circles.circles(containing: viewer)) ?? []
                viewerCircles = Dictionary(mine.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            }
            state = .loaded
        } catch {
            guard !Task.isCancelled else { return }
            state = .failed
        }
    }
}
