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
        public var id: CosmeticRef {
            item.ref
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
        if !hasChanges {
            draft = look.appearance
        }
        saved = look.appearance
        isLoaded = true
    }

    public func entries(in slot: CosmeticSlot) -> [Entry] {
        let now = dependencies.dateProvider.now()
        return catalog.items(in: slot).map {
            Entry(item: $0, state: catalog.state(of: $0, owned: owned, earned: earned, now: now, calendar: dependencies.engine.calendar))
        }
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
            comment = "That one isn't mine yet. It's earned, never bought."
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
