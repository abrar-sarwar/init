import Foundation
import InItCore
import InItDesignSystem
import InItFeatures
import InItFixtures
import Testing

@Suite("Wardrobe")
@MainActor
struct WardrobeTests {
    private func makeModel(_ deps: AppDependencies = .preview) -> (WardrobeViewModel, MiloLookModel) {
        let look = MiloLookModel(dependencies: deps)
        return (WardrobeViewModel(dependencies: deps, look: look), look)
    }

    private func entry(_ model: WardrobeViewModel, _ slot: CosmeticSlot, _ id: String) throws -> WardrobeViewModel.Entry {
        try #require(model.entries(in: slot).first { $0.item.id == id })
    }

    @Test("Every catalog id is something the mascot can actually draw")
    func catalogMatchesRenderer() {
        for item in CosmeticCatalog.standard.items {
            let known: Bool = switch item.slot {
            case .bodyColor: MiloStyle.bodyColors.contains { $0.id == item.id }
            case .outfit: MiloStyle.Outfit(rawValue: item.id) != nil
            case .hat: MiloStyle.Hat(rawValue: item.id) != nil
            case .accessory: MiloStyle.Accessory(rawValue: item.id) != nil
            case .shoes: MiloStyle.Shoes(rawValue: item.id) != nil
            case .background: MiloStyle.Backdrop(rawValue: item.id) != nil
            case .decoration: MiloStyle.Decoration(rawValue: item.id) != nil
            case .expression: item.id == "auto" || MiloAnimationState(rawValue: item.id) != nil
            // The leaf is drawn by the renderer when `headLeafID` is "firstLeaf", and omitted otherwise.
            case .headLeaf: ["none", "firstLeaf"].contains(item.id)
            }
            #expect(known, "\(item.ref) has no drawing")
        }
        #expect(MiloStyle.Outfit.allCases.count >= 12)
    }

    @Test("Choices show immediately, and only Save makes them stick")
    func previewThenSave() async throws {
        let deps = AppDependencies.preview
        let (model, look) = makeModel(deps)
        await model.load()
        try model.select(entry(model, .bodyColor, "peach"))
        try model.select(entry(model, .outfit, "gamer"))
        try model.select(entry(model, .accessory, "star"))
        #expect(model.style.outfit == .gamer && model.style.body.id == "peach", "the preview follows the draft")
        #expect(model.hasChanges)
        #expect(look.appearance == .default, "nothing is saved yet")
        #expect(await model.save())
        #expect(look.appearance == MiloAppearance(colorID: "peach", outfitID: "gamer", accessoryID: "star"))
        // A fresh model over the same profile store sees the saved look: this is what relaunch does.
        let relaunched = MiloLookModel(dependencies: deps)
        await relaunched.load()
        #expect(relaunched.appearance.outfitID == "gamer")
        #expect(relaunched.style.accessory == .star)
    }

    @Test("Locked pieces can't be worn and say why; reset returns to Default Milo")
    func lockedAndReset() async throws {
        let (model, _) = makeModel()
        await model.load()
        let cowboy = try entry(model, .outfit, "cowboy")
        #expect(!cowboy.state.isSelectable)
        model.select(cowboy)
        #expect(model.draft.outfitID == "classic")
        #expect(model.notice?.contains("Game on") == true)
        try model.select(entry(model, .hat, "cap"))
        try model.select(entry(model, .shoes, "boots"))
        model.reset()
        #expect(model.draft == .default && model.isDefault)
    }

    @Test("Outfits are removable and clashing pieces are taken off with an explanation")
    func removable() async throws {
        let (model, _) = makeModel()
        await model.load()
        try model.select(entry(model, .hat, "beanie"))
        try model.select(entry(model, .outfit, "gamer"))
        #expect(model.draft.hatID == "none")
        #expect(model.notice?.contains("Beanie") == true)
        try model.select(entry(model, .outfit, "gamer"))
        #expect(model.draft.outfitID == "classic", "tapping the worn outfit takes it off")
    }

    @Test("A focus achievement preserves previously granted developer outfits and leaves new ones locked")
    func unlockThroughAchievement() async throws {
        let deps = AppDependencies.preview
        let (model, _) = makeModel(deps)
        await model.load()
        #expect(try !entry(model, .outfit, "programmer").state.isSelectable)
        try await deps.goals.record(ProgressEntry(
            goalID: DevelopmentFixtures.spanishGoal.id,
            value: 1500,
            recordedAt: DevelopmentFixtures.referenceDate.addingTimeInterval(-600),
            source: .timer
        ))
        let summary = await AchievementCenter(dependencies: deps).refresh()
        #expect(summary.newlyEarned.contains { $0.id == .firstFocusSession })
        #expect(await AchievementCenter(dependencies: deps).refresh().newlyEarned.isEmpty, "celebrated once")
        await model.load()
        #expect(try !entry(model, .outfit, "programmer").state.isSelectable)
        await deps.achievements.grant([CosmeticRef(.outfit, "programmer")], to: deps.currentUserID)
        await model.load()
        let programmer = try entry(model, .outfit, "programmer")
        #expect(programmer.state == .owned)
        model.select(programmer)
        #expect(await model.save())
        #expect(model.saved.outfitID == "programmer")
    }

    @Test("The look writer refuses locked pieces and profile edits never roll a look back")
    func writerIsTheBoundary() async throws {
        let deps = AppDependencies.preview
        let look = MiloLookModel(dependencies: deps)
        await look.load()
        #expect(await look.save(MiloAppearance(colorID: "sky", outfitID: "astronaut", hatID: "crown")))
        #expect(look.appearance == MiloAppearance(colorID: "sky"), "unearned pieces are dropped, not stored")

        // A profile editor opened before the wardrobe save must not restore the old look.
        let stale = try await deps.profiles.profile(for: deps.currentUserID)
        #expect(await look.save(MiloAppearance(colorID: "berry", outfitID: "gamer")))
        let editor = ProfileEditorViewModel(profile: stale, dependencies: deps)
        editor.bio = "New bio"
        #expect(await editor.save() != nil)
        let stored = try await deps.profiles.profile(for: deps.currentUserID)
        #expect(stored.bio == "New bio")
        #expect(stored.miloAppearance?.outfitID == "gamer")
    }

    @Test("Nothing can be saved before the wardrobe has loaded")
    func noSaveBeforeLoad() async {
        let deps = AppDependencies.preview
        let look = MiloLookModel(dependencies: deps)
        await look.load()
        #expect(await look.save(MiloAppearance(colorID: "peach")))
        let model = WardrobeViewModel(dependencies: deps, look: MiloLookModel(dependencies: deps))
        #expect(await model.save() == false)
        let again = MiloLookModel(dependencies: deps)
        await again.load()
        #expect(again.appearance.colorID == "peach")
    }
}
