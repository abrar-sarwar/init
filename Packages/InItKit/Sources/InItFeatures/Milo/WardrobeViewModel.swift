import Foundation
import InItCore
import InItDesignSystem
import Observation

@MainActor
@Observable
public final class WardrobeViewModel {
    public struct Entry: Identifiable, Sendable, Hashable {
        public let item: CosmeticItem
        public let state: CosmeticState
        /// Owned, and not opened in the wardrobe yet. Never set for history that was replayed quietly.
        public var isNew = false
        /// The reward behind it (rarity, preview copy, how it is earned), when it is an earned item.
        public var reward: RewardDefinition?
        public var id: CosmeticRef {
            item.ref
        }
    }

    /// A profile frame or banner: collected here, owned or not.
    public struct ProfileEntry: Identifiable, Sendable, Hashable {
        public let reward: RewardDefinition
        public let isOwned: Bool
        public var isNew = false
        public var id: String {
            reward.id
        }
    }

    public private(set) var draft: MiloAppearance
    public private(set) var saved: MiloAppearance
    public private(set) var notice: String?
    public private(set) var isSaving = false
    public private(set) var isLoaded = false
    public private(set) var costumeProgress: [CostumeProgress] = []
    public private(set) var previewState: MiloAnimationState = .waving
    /// What Milo says about the look he's trying on.
    public private(set) var comment = "Try something on. Everything here is free."
    /// The little move that goes with the latest change (a spin for an outfit, a dip under a hat).
    public private(set) var flourish: MiloFlourish?
    public private(set) var flourishCount = 0
    private var previewedLockedItem: CosmeticItem?
    private var engine = MiloInteractionEngine()
    private var owned: Set<CosmeticRef> = []
    /// Reward ids owned and not yet opened.
    public private(set) var newRewardIDs: Set<String> = []
    private var ownedRewardIDs: Set<String> = []
    private var earned: Set<AchievementID> = []
    private let dependencies: AppDependencies
    private let look: MiloLookModel

    public init(dependencies: AppDependencies, look: MiloLookModel) {
        self.dependencies = dependencies
        self.look = look
        draft = look.appearance
        saved = look.appearance
    }

    private var catalog: CosmeticCatalog {
        dependencies.cosmetics
    }

    public var style: MiloStyle {
        MiloStyle(draft)
    }

    var previewStyle: MiloStyle {
        guard let previewedLockedItem else { return style }
        var proposed = draft
        _ = catalog.equip(previewedLockedItem, on: &proposed)
        return MiloStyle(proposed)
    }

    func stopPreviewingLockedOutfit() {
        if previewedLockedItem != nil {
            previewedLockedItem = nil
            notice = nil
        }
    }

    public var hasChanges: Bool {
        draft != saved
    }

    public var isDefault: Bool {
        draft == .default
    }

    public var slots: [CosmeticSlot] {
        CosmeticSlot.allCases
    }

    public func load() async {
        // Pick up anything earned since the last visit before deciding what is locked.
        let summary = await AchievementCenter(dependencies: dependencies).refresh()
        earned = Set(summary.earned.map(\.achievementID))
        await look.load()
        costumeProgress = await RewardCenter(dependencies: dependencies).current().progress
        owned = await dependencies.achievements.ownedCosmetics(for: dependencies.currentUserID)
        let grants = dependencies.rewardGrants
        await grants.adoptLegacyOwnership(for: dependencies.currentUserID, now: dependencies.dateProvider.now())
        newRewardIDs = await grants.newRewardIDs(for: dependencies.currentUserID)
        ownedRewardIDs = await grants.owned(for: dependencies.currentUserID)
        if !hasChanges {
            draft = look.appearance
        }
        saved = look.appearance
        isLoaded = true
    }

    public func entries(in slot: CosmeticSlot) -> [Entry] {
        let now = dependencies.dateProvider.now()
        return catalog.items(in: slot).map {
            let state = catalog.state(of: $0, owned: owned, earned: earned, now: now, calendar: dependencies.engine.calendar)
            return Entry(
                item: $0, state: state, isNew: state == .owned && newRewardIDs.contains($0.ref.description),
                reward: dependencies.rewardCatalog.definition(for: $0.ref)
            )
        }
    }

    /// Profile frames and banners, in catalog order.
    public var profileEntries: [ProfileEntry] {
        dependencies.rewardCatalog.profileRewards.map {
            ProfileEntry(reward: $0, isOwned: ownedRewardIDs.contains($0.id), isNew: newRewardIDs.contains($0.id))
        }
    }

    /// How many owned items are still waiting to be opened, for a badge on the entry point.
    public var newCount: Int {
        newRewardIDs.count
    }

    /// The person looked at these: they are no longer new. Called when a category is left and when the
    /// wardrobe closes, so an item stays marked while it is on screen.
    public func markViewed(slot: CosmeticSlot?) async {
        let viewed: Set<String>
        if let slot {
            viewed = Set(entries(in: slot).filter(\.isNew).map { $0.item.ref.description })
        } else {
            viewed = Set(profileEntries.filter(\.isNew).map(\.id))
        }
        await markSeen(viewed)
    }

    private func markSeen(_ ids: Set<String>) async {
        guard !ids.isEmpty else { return }
        newRewardIDs.subtract(ids)
        await dependencies.rewardGrants.markSeen(ids, for: dependencies.currentUserID, now: dependencies.dateProvider.now())
    }

    public func isSelected(_ item: CosmeticItem) -> Bool {
        draft[item.slot] == item.id
    }

    /// What Milo would look like wearing only this piece, for the picker tile.
    public func tileStyle(for item: CosmeticItem) -> MiloStyle {
        var appearance = MiloAppearance(colorID: draft.colorID)
        appearance[item.slot] = item.id
        return MiloStyle(appearance)
    }

    public func select(_ entry: Entry) {
        stopPreviewingLockedOutfit()
        guard entry.state.isSelectable else {
            previewedLockedItem = entry.item
            if case let .locked(requirement) = entry.state {
                if let progress = costumeProgress.first(where: { entry.item.unlock == .consistency($0.track.id) }) {
                    notice = "\(entry.item.name) is locked. \(progress.countLine). \(requirement)"
                } else {
                    notice = "\(entry.item.name) is locked. \(requirement)"
                }
            }
            previewState = .curious
            if let reward = entry.reward, !reward.previewCopy.isEmpty {
                comment = "\(reward.previewCopy) It's \(reward.rarity.title.lowercased()), and earned, never bought."
            } else {
                comment = "That one isn't mine yet. It's earned, never bought."
            }
            return
        }
        // Tapping what's already on takes it off (except colour and face, which always have a value).
        if isSelected(entry.item), !entry.item.isDefault, entry.item.slot != .bodyColor {
            draft[entry.item.slot] = entry.item.slot.defaultID
            notice = nil
            previewState = .happy
            react(to: entry.item.slot, id: entry.item.slot.defaultID, name: entry.item.name)
            return
        }
        if entry.isNew {
            let id = entry.item.ref.description
            newRewardIDs.remove(id)
            let grants = dependencies.rewardGrants
            let user = dependencies.currentUserID
            let now = dependencies.dateProvider.now()
            Task { await grants.markSeen([id], for: user, now: now) }
        }
        let removed = catalog.equip(entry.item, on: &draft)
        notice = removed.isEmpty ? nil : "Took off \(removed.map(\.name).joined(separator: " and ")) to make room for \(entry.item.name)."
        previewState = entry.item.slot == .expression ? .idle : .excited
        react(to: entry.item.slot, id: entry.item.id, name: entry.item.name)
    }

    /// Milo's line and flourish for a change of look, from the same engine onboarding uses.
    private func react(to slot: CosmeticSlot, id: String, name: String) {
        let reaction = engine.handle(.cosmeticEquipped(slot: slot, id: id, name: name))
        if let line = reaction.line {
            comment = line
        }
        flourish = reaction.flourish
        flourishCount += 1
    }

    public func reset() {
        stopPreviewingLockedOutfit()
        draft = .default
        notice = nil
        previewState = .waving
        comment = "Back to basics. A classic."
    }

    public func cyclePreview() {
        let all = MiloAnimationState.allCases
        let index = all.firstIndex(of: previewState) ?? 0
        previewState = all[(index + 1) % all.count]
    }

    /// Persists the look. In-season pieces being worn become the user's to keep.
    public func save() async -> Bool {
        // Before loading finishes the draft may still be the placeholder default; never write that.
        guard isLoaded, !isSaving else { return false }
        isSaving = true
        defer { isSaving = false }
        let now = dependencies.dateProvider.now()
        let calendar = dependencies.engine.calendar
        var claimed: Set<CosmeticRef> = []
        for slot in CosmeticSlot.allCases {
            guard let item = catalog.item(slot, draft[slot]) else { continue }
            if case .available = catalog.state(of: item, owned: owned, earned: earned, now: now, calendar: calendar) {
                claimed.insert(item.ref)
            }
        }
        if !claimed.isEmpty {
            await dependencies.achievements.grant(claimed, to: dependencies.currentUserID)
            // Through the grant service too, so an in-season pickup is one idempotent inventory entry.
            await dependencies.rewardGrants.grant(
                claimed.map { .seasonalPickup($0) }, for: dependencies.currentUserID, now: now, quiet: true
            )
            owned.formUnion(claimed)
        }
        guard await look.save(draft) else {
            notice = "Couldn't save Milo's look. Your changes are still here; try again."
            return false
        }
        // The look model strips anything not owned; show exactly what was stored.
        draft = look.appearance
        saved = look.appearance
        notice = nil
        previewState = .celebrating
        return true
    }
}
