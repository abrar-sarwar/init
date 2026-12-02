import InItCore
import InItDesignSystem
import SwiftUI

/// Optional, private nutrition: today's meals, a daily target and what is left of it.
/// Pushed from Today inside its navigation stack.
@MainActor
public struct NutritionView: View {
    private let dependencies: AppDependencies
    @State private var viewModel: NutritionViewModel
    @State private var mealDraft: MealDraft?
    @State private var showTarget = false
    @State private var favorites: [SavedMeal] = []
    @Environment(\.colors) private var colors

    public init(dependencies: AppDependencies) {
        self.dependencies = dependencies
        _viewModel = State(initialValue: NutritionViewModel(dependencies: dependencies))
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                daySwitcher
                LoadStateView(viewModel.state, retry: { await viewModel.load() }) { day in
                    VStack(alignment: .leading, spacing: Spacing.lg) {
                        summary
                        stats
                        Label(NutritionViewModel.privacyNote, systemImage: "lock")
                            .font(Typography.caption)
                            .foregroundStyle(colors.textSecondary)
                        if let message = viewModel.errorMessage {
                            NoticeBanner(message, kind: .error)
                        }
                        Button { mealDraft = viewModel.newDraft() } label: { Label("Log a meal", systemImage: "plus") }
                            .buttonStyle(.inIt(.primary, fullWidth: true))
                            .accessibilityIdentifier("nutrition.log")
                        if !favorites.isEmpty {
                            Menu {
                                ForEach(favorites) { meal in
                                    Button(meal.name) { mealDraft = viewModel.draft(for: meal) }
                                }
                            } label: {
                                Label("Saved meals", systemImage: "bookmark")
                            }
                            .accessibilityIdentifier("nutrition.favorites")
                        }
                        records(day)
                        health
                    }
                }
            }
            .padding(.horizontal, Spacing.screenMargin)
            .padding(.top, Spacing.sm)
            .padding(.bottom, Spacing.tabBarClearance)
        }
        .background(colors.background)
        .navigationTitle("Nutrition")
        .inlineTitle()
        .sheet(item: $mealDraft) { draft in
            MealEntrySheet(viewModel: viewModel, draft: draft)
        }
        .sheet(isPresented: $showTarget) {
            NutritionTargetSheet(viewModel: viewModel)
        }
        .task {
            await viewModel.load()
            favorites = await viewModel.savedMeals()
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("screen.nutrition")
    }

    // MARK: Day

    private var daySwitcher: some View {
        HStack(spacing: Spacing.md) {
            Button { Task { await viewModel.showPreviousDay() } } label: { Image(systemName: "chevron.left") }
                .buttonStyle(RoundIconButtonStyle(.soft))
                .accessibilityLabel("Previous day")
                .accessibilityIdentifier("nutrition.day.previous")
            VStack(spacing: Spacing.xxs) {
                Text(viewModel.dayTitle).font(Typography.title3).foregroundStyle(colors.textPrimary)
                Text(viewModel.daySubtitle).font(Typography.caption).foregroundStyle(colors.textSecondary)
            }
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Button { Task { await viewModel.showNextDay() } } label: { Image(systemName: "chevron.right") }
                .buttonStyle(RoundIconButtonStyle(.soft))
                .disabled(!viewModel.canShowNextDay)
                .accessibilityLabel("Next day")
                .accessibilityIdentifier("nutrition.day.next")
        }
    }

    // MARK: Summary

    private var summary: some View {
        Card(style: .tinted) {
            VStack(alignment: .leading, spacing: Spacing.md) {
                HStack(alignment: .top, spacing: Spacing.md) {
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        Text("CALORIES").eyebrowStyle().foregroundStyle(colors.textSecondary)
                        Text(viewModel.energyHeadline)
                            .font(Typography.title)
                            .foregroundStyle(colors.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("nutrition.remaining")
                    }
                    Spacer(minLength: 0)
                    Button(viewModel.hasEnergyTarget ? "Edit target" : "Set target") { showTarget = true }
                        .buttonStyle(.plain)
                        .font(Typography.bodyEmphasis)
                        .foregroundStyle(colors.accentStrong)
                        .frame(minHeight: Size.minimumTouchTarget, alignment: .top)
                        .contentShape(Rectangle())
                        .accessibilityIdentifier("nutrition.target.edit")
                }
                if let progress = viewModel.energyProgress {
                    ProgressBar(progress: progress)
                }
                Text(viewModel.energyDetail).font(Typography.subheadline).foregroundStyle(colors.textSecondary)
            }
        }
    }

    private var stats: some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: Spacing.sm) {
            ForEach(viewModel.stats) { stat in
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Label(stat.title, systemImage: stat.symbolName).font(Typography.caption).foregroundStyle(colors.textSecondary)
                    Text(stat.value).font(Typography.headline).foregroundStyle(colors.textPrimary)
                    if let progress = stat.progress {
                        ProgressBar(progress: progress, height: Size.progressBarHeight - Spacing.xxs)
                    }
                    if let detail = stat.detail {
                        Text(detail).font(Typography.caption).foregroundStyle(colors.textSecondary)
                    }
                }
                .padding(Spacing.md)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(colors.backgroundSoft, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("nutrition.stat.\(stat.id)")
            }
        }
    }

    // MARK: Records

    private func records(_ day: NutritionDay) -> some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text("Logged").font(Typography.title3).foregroundStyle(colors.textPrimary).accessibilityAddTraits(.isHeader)
            if day.entries.isEmpty {
                Text(viewModel.isShowingToday ? "Nothing logged yet today." : "Nothing was logged on this day.")
                    .font(Typography.subheadline)
                    .foregroundStyle(colors.textSecondary)
            } else {
                Card(padding: 0) {
                    VStack(spacing: 0) {
                        ForEach(day.entries) { entry in
                            row(entry)
                            if entry.id != day.entries.last?.id {
                                Rectangle().fill(colors.border).frame(height: Size.hairline).padding(.leading, Spacing.md)
                            }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private func row(_ entry: NutritionEntry) -> some View {
        if entry.provenance.isManual {
            Button { mealDraft = viewModel.draft(for: entry) } label: { rowContent(entry) }
                .buttonStyle(.plain)
                .contextMenu {
                    Button { mealDraft = viewModel.draft(for: entry) } label: { Label("Edit", systemImage: "pencil") }
                    Button {
                        Task {
                            await viewModel.saveAsFavorite(entry)
                            favorites = await viewModel.savedMeals()
                        }
                    } label: {
                        Label("Save as favorite", systemImage: "bookmark")
                    }
                    Button(role: .destructive) { Task { await viewModel.delete(entry) } } label: { Label("Delete", systemImage: "trash") }
                }
                .accessibilityElement(children: .combine)
                .accessibilityHint("Opens this record so you can change it.")
                .accessibilityIdentifier("nutrition.row.\(entry.id.uuidString)")
        } else {
            rowContent(entry)
                .accessibilityElement(children: .combine)
                .accessibilityHint(NutritionError.notEditable.errorDescription ?? "")
                .accessibilityIdentifier("nutrition.row.\(entry.id.uuidString)")
        }
    }

    private func rowContent(_ entry: NutritionEntry) -> some View {
        HStack(alignment: .center, spacing: Spacing.md) {
            IconBadge(systemImage: entry.meal.symbolName, tint: entry.provenance.isManual ? .mint : .coral, size: Size.miloRow)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(entry.name.isEmpty ? entry.meal.title : entry.name)
                    .font(Typography.bodyEmphasis)
                    .foregroundStyle(colors.textPrimary)
                    .multilineTextAlignment(.leading)
                Text("\(entry.meal.title) · \(time(entry.consumedAt)) · \(entry.provenance.label)")
                    .font(Typography.caption)
                    .foregroundStyle(colors.textSecondary)
                    .multilineTextAlignment(.leading)
            }
            Spacer(minLength: Spacing.sm)
            VStack(alignment: .trailing, spacing: Spacing.xxs) {
                if let energy = entry.energyKilocalories {
                    Text(AmountText.kilocalories(energy)).font(Typography.numeralSmall).foregroundStyle(colors.textPrimary)
                }
                if let extras = extras(entry) {
                    Text(extras).font(Typography.caption).foregroundStyle(colors.textSecondary)
                }
            }
            if entry.provenance.isManual {
                Image(systemName: "chevron.right").font(Typography.caption).foregroundStyle(colors.textTertiary).accessibilityHidden(true)
            }
        }
        .padding(Spacing.md)
        .contentShape(Rectangle())
    }

    private func time(_ date: Date) -> String {
        var style = Date.FormatStyle(date: .omitted, time: .shortened)
        style.timeZone = dependencies.engine.calendar.timeZone
        return date.formatted(style)
    }

    private func extras(_ entry: NutritionEntry) -> String? {
        let parts = [
            entry.proteinGrams.map { "\(AmountText.whole($0)) g protein" },
            entry.carbohydrateGrams.map { "\(AmountText.whole($0)) g carbs" },
            entry.fatGrams.map { "\(AmountText.whole($0)) g fat" },
            entry.waterMilliliters.map { "\(AmountText.whole($0)) ml" },
        ].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    // MARK: Apple Health

    private var health: some View {
        Card(style: .soft) {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                Label("Apple Health", systemImage: "heart.text.square").font(Typography.headline).foregroundStyle(colors.textPrimary)
                switch viewModel.healthAccess {
                case let .unavailable(reason), let .declined(reason):
                    healthNote(reason)
                case .notConnected:
                    healthNote(viewModel.targetMeasures.isEmpty ? NutritionViewModel.healthEverythingExplanation : NutritionViewModel
                        .healthExplanation)
                    Button(viewModel.targetMeasures.isEmpty ? "Import everything from Apple Health" : "Connect Apple Health") {
                        Task { await viewModel.connectHealth() }
                    }
                    .buttonStyle(.inItSecondary)
                    .disabled(viewModel.isHealthBusy)
                    .accessibilityIdentifier("nutrition.health.connect")
                    if !viewModel.targetMeasures.isEmpty {
                        healthNote(NutritionViewModel.healthEverythingExplanation)
                        Button("Import everything from Apple Health") { Task { await viewModel.connectHealthEverything() } }
                            .buttonStyle(.inItSecondary)
                            .disabled(viewModel.isHealthBusy)
                            .accessibilityIdentifier("nutrition.health.connectAll")
                    }
                case .connected:
                    healthNote(
                        "Read-only. Health doesn't tell InIt whether you allowed it, so an import that finds nothing can mean nothing was "
                            + "recorded for this day, or that access is off."
                    )
                    Button("Import from Apple Health") { Task { await viewModel.importFromHealth() } }
                        .buttonStyle(.inItSecondary)
                        .disabled(viewModel.isHealthBusy)
                        .accessibilityIdentifier("nutrition.health.import")
                    if viewModel.canConnectEverything {
                        Button("Also import everything") { Task { await viewModel.connectHealthEverything() } }
                            .buttonStyle(.inItSecondary)
                            .disabled(viewModel.isHealthBusy)
                            .accessibilityIdentifier("nutrition.health.connectAll")
                    }
                    if let message = viewModel.healthMessage {
                        NoticeBanner(message, kind: .info)
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("nutrition.health")
    }

    private func healthNote(_ text: String) -> some View {
        Text(text).font(Typography.footnote).foregroundStyle(colors.textSecondary).fixedSize(horizontal: false, vertical: true)
    }
}

#if os(iOS)
    #Preview("Nutrition") {
        NavigationStack { NutritionView(dependencies: .preview) }.theme(.matcha)
    }
#endif
