import InItCore
import InItDesignSystem
import SwiftUI

/// "Things we have in common" inside a circle: areas where at least two members chose to make their goals discoverable.
/// Only counts people who opted in, never shows an area for one person, and never hints at goals nobody made discoverable.
@MainActor
struct CircleCommonGroundSection: View {
    let circle: InItCore.Circle
    let dependencies: AppDependencies
    @State private var grounds: [CircleCommonGround] = []
    @State private var selected: CircleCommonGround?
    @Environment(\.colors) private var colors

    var body: some View {
        Group {
            if !grounds.isEmpty {
                VStack(alignment: .leading, spacing: Spacing.sm) {
                    Text("Things we have in common").font(Typography.headline).foregroundStyle(colors.textPrimary)
                    ForEach(grounds) { ground in
                        Button { selected = ground } label: {
                            HStack(spacing: Spacing.md) {
                                Image(systemName: Self.symbol(ground.domain)).foregroundStyle(colors.accentStrong).frame(width: 28)
                                Text(Self.sentence(ground)).font(Typography.subheadline).foregroundStyle(colors.textPrimary)
                                    .multilineTextAlignment(.leading)
                                Spacer()
                                Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(colors.textTertiary)
                            }
                            .padding(.vertical, Spacing.sm)
                            .frame(minHeight: Size.minimumTouchTarget)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("circle.common.\(ground.domain.rawValue)")
                    }
                }
                .accessibilityIdentifier("circle.commonGround")
            }
        }
        .task { grounds = await GoalMatchingService(dependencies: dependencies).commonGround(in: circle) }
        .sheet(item: $selected) { ground in
            CommonGroundSheet(circle: circle, ground: ground, dependencies: dependencies)
        }
    }

    static func sentence(_ ground: CircleCommonGround) -> String {
        let n = ["Zero", "One", "Two", "Three", "Four", "Five", "Six", "Seven", "Eight", "Nine"]
        let count = ground.count < 10 ? n[ground.count] : "\(ground.count)"
        switch ground.domain {
        case .study: return "\(count) members are studying regularly"
        case .programming: return "\(count) members are learning programming"
        case .reading: return "\(count) members are reading regularly"
        default: return "\(count) members are working on \(ground.domain.title)"
        }
    }

    static func symbol(_ domain: ActivityDomain) -> String {
        switch domain {
        case .fitness: "figure.run"
        case .study: "book"
        case .programming: "chevron.left.forwardslash.chevron.right"
        case .reading: "books.vertical"
        case .writing: "pencil"
        case .music: "music.note"
        case .art: "paintpalette"
        case .career: "briefcase"
        case .mindfulness: "leaf"
        case .finance: "banknote"
        case .general: "sparkles"
        }
    }
}

@MainActor
private struct CommonGroundSheet: View {
    let circle: InItCore.Circle
    let ground: CircleCommonGround
    let dependencies: AppDependencies
    @State private var people: [(profile: UserProfile, label: String)] = []
    @State private var goals: [Goal] = []
    @State private var goalID: GoalID?
    @State private var selected: Set<UserID> = []
    @State private var days = 30
    @State private var result: String?
    @State private var sending = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colors) private var colors

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.lg) {
                    Text(CircleCommonGroundSection.sentence(ground)).font(Typography.title3)
                    Text("Only people who chose to make these goals discoverable are shown.").font(Typography.caption)
                        .foregroundStyle(colors.textSecondary)
                    ForEach(people, id: \.profile.id) { person in
                        Toggle(isOn: Binding(get: { selected.contains(person.profile.id) }, set: { on in
                            if on {
                                selected.insert(person.profile.id)
                            } else {
                                selected.remove(person.profile.id)
                            }
                        })) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(person.profile.displayName).font(Typography.bodyEmphasis)
                                Text(person.label).font(Typography.caption).foregroundStyle(colors.textSecondary)
                            }
                        }
                        .tint(colors.accentStrong)
                    }
                    if goals.isEmpty {
                        Text("Make one of your goals discoverable to start something together.").font(Typography.subheadline)
                            .foregroundStyle(colors.textSecondary)
                    } else {
                        Picker("Your goal", selection: $goalID) {
                            ForEach(goals) { Text($0.title).tag(Optional($0.id)) }
                        }
                        Picker("Days", selection: $days) {
                            ForEach(GoalMatchingService.Draft.durations, id: \.self) { Text("\($0) days").tag($0) }
                        }
                        .pickerStyle(.segmented)
                        Button {
                            Task { await start() }
                        } label: {
                            HStack {
                                if sending {
                                    ProgressView().tint(colors.textOnAccent)
                                }
                                Text("Invite \(selected.count) to a shared commitment")
                            }
                        }
                        .buttonStyle(.inIt(.primary, fullWidth: true))
                        .disabled(selected.isEmpty || sending || goalID == nil)
                        .accessibilityIdentifier("circle.common.invite")
                    }
                    if let result {
                        Text(result).font(Typography.subheadline).foregroundStyle(colors.textSecondary)
                    }
                }
                .padding(Spacing.screenMargin)
            }
            .background(colors.background)
            .navigationTitle("In common")
            .inlineTitle()
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .task { await load() }
        }
    }

    private func load() async {
        let service = GoalMatchingService(dependencies: dependencies)
        people = await service.participants(in: ground, circle: circle)
        selected = Set(people.map(\.profile.id))
        let mine = await (try? dependencies.goals.goals(ownedBy: dependencies.currentUserID)) ?? []
        goals = mine
            .filter { $0.matchingConsent == .allowed && !$0.isArchived && GoalFeatureExtractor.features(for: $0).domain == ground.domain }
        goalID = goals.first?.id
    }

    private func start() async {
        guard let goal = goals.first(where: { $0.id == goalID }) else { return }
        sending = true
        defer { sending = false }
        let service = GoalMatchingService(dependencies: dependencies)
        var draft = service.draft(for: goal, inviting: [])
        draft.invitees = people.map(\.profile.id).filter { selected.contains($0) }
        draft.days = days
        draft.sharedTarget = draft.dailyTarget * Double(days) * Double(draft.invitees.count + 1)
        do {
            let made = try await service.create(draft, from: goal)
            result = "Invitations sent for \(made.title)."
        } catch {
            result = (error as? LocalizedError)?.errorDescription ?? "Couldn't send the invitations."
        }
    }
}
