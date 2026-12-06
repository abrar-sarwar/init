import InItCore
import InItDesignSystem
import SwiftUI

/// The form for logging a meal or changing one. Short enough to sit above the keyboard without scrolling.
@MainActor
struct MealEntrySheet: View {
    private let viewModel: NutritionViewModel
    private let deleteIdentifier: String
    private let onChanged: () -> Void
    @State private var draft: MealDraft
    /// The keyboard is up: the save bar then carries its own hide-keyboard button (see `HideKeyboardButton`).
    @State private var keyboardShown = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colors) private var colors

    /// - Parameters:
    ///   - deleteIdentifier: the delete button's identifier, so the activity log can present this form under its own.
    ///   - onChanged: called after a save or a delete, before the sheet closes.
    init(
        viewModel: NutritionViewModel,
        draft: MealDraft,
        deleteIdentifier: String = "nutrition.entry.delete",
        onChanged: @escaping () -> Void = {}
    ) {
        self.viewModel = viewModel
        self.deleteIdentifier = deleteIdentifier
        self.onChanged = onChanged
        _draft = State(initialValue: draft)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.lg) {
                    InItTextField(
                        "What was it? (optional)",
                        text: $draft.name,
                        systemImage: "fork.knife",
                        identifier: "nutrition.entry.name"
                    )
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: Spacing.sm) {
                            ForEach(MealKind.allCases) { kind in
                                SelectableChip(kind.title, systemImage: kind.symbolName, isSelected: draft.meal == kind) {
                                    draft.meal = kind
                                }
                                .accessibilityIdentifier("nutrition.entry.meal.\(kind.rawValue)")
                            }
                        }
                        .padding(.horizontal, Size.hairline)
                    }
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: Spacing.sm) {
                        AmountField(title: "Calories", unit: "kcal", text: $draft.energyText, identifier: "nutrition.entry.energy")
                        AmountField(title: "Protein", unit: "g", text: $draft.proteinText, identifier: "nutrition.entry.protein")
                        AmountField(title: "Carbohydrates", unit: "g", text: $draft.carbsText, identifier: "nutrition.entry.carbs")
                        AmountField(title: "Fat", unit: "g", text: $draft.fatText, identifier: "nutrition.entry.fat")
                        AmountField(title: "Water", unit: "ml", text: $draft.waterText, identifier: "nutrition.entry.water")
                    }
                    DatePicker(
                        selection: $draft.consumedAt,
                        in: ...max(viewModel.latestMealTime, draft.consumedAt),
                        displayedComponents: [.date, .hourAndMinute]
                    ) {
                        Text("When").font(Typography.bodyEmphasis).foregroundStyle(colors.textPrimary)
                    }
                    .accessibilityIdentifier("nutrition.entry.time")
                }
                .padding(.horizontal, Spacing.screenMargin)
                .padding(.vertical, Spacing.lg)
            }
            .scrollBounceBehavior(.basedOnSize)
            .background(colors.background)
            .navigationTitle(draft.isNew ? "Log a meal" : "Edit record")
            .inlineTitle()
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .safeAreaInset(edge: .bottom) { footer }
            .readingKeyboardShown($keyboardShown)
        }
        .onAppear { viewModel.clearFormError() }
    }

    private var footer: some View {
        VStack(spacing: Spacing.sm) {
            if let message = viewModel.formError {
                NoticeBanner(message, kind: .error)
            }
            HStack(spacing: Spacing.sm) {
                if let original = draft.original {
                    Button("Delete", role: .destructive) {
                        Task {
                            if await viewModel.delete(original) {
                                onChanged()
                                dismiss()
                            }
                        }
                    }
                    .buttonStyle(.inIt(.destructive))
                    .accessibilityIdentifier(deleteIdentifier)
                }
                Button(draft.isNew ? "Log it" : "Save changes") {
                    Task {
                        if await viewModel.save(draft) != nil {
                            onChanged()
                            dismiss()
                        }
                    }
                }
                .buttonStyle(.inIt(.primary, fullWidth: true))
                .disabled(viewModel.isSaving)
                .accessibilityIdentifier("nutrition.entry.save")
                if keyboardShown {
                    HideKeyboardButton()
                }
            }
        }
        .padding(.horizontal, Spacing.screenMargin)
        .padding(.vertical, Spacing.md)
        .background(colors.background)
    }
}

/// The daily targets. Whatever is typed here is the target: nothing else moves it.
@MainActor
struct NutritionTargetSheet: View {
    private let viewModel: NutritionViewModel
    @State private var draft: NutritionTargetDraft
    /// The keyboard is up: the save bar then carries its own hide-keyboard button (see `HideKeyboardButton`).
    @State private var keyboardShown = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colors) private var colors

    init(viewModel: NutritionViewModel) {
        self.viewModel = viewModel
        _draft = State(initialValue: viewModel.targetDraft())
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.lg) {
                    Text("Your daily targets")
                        .font(Typography.title3)
                        .foregroundStyle(colors.textPrimary)
                        .accessibilityAddTraits(.isHeader)
                    HStack(alignment: .top, spacing: Spacing.sm) {
                        AmountField(title: "Calories", unit: "kcal", text: $draft.energyText, identifier: "nutrition.target.energy")
                        AmountField(title: "Protein", unit: "g", text: $draft.proteinText, identifier: "nutrition.target.protein")
                        AmountField(title: "Water", unit: "ml", text: $draft.waterText, identifier: "nutrition.target.water")
                    }
                    Text(
                        "Each one is optional: leave a field empty to go without it. "
                            + "A target stays exactly as you set it. Exercise and everything else leave it alone."
                    )
                    .font(Typography.footnote)
                    .foregroundStyle(colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, Spacing.screenMargin)
                .padding(.vertical, Spacing.lg)
            }
            .scrollBounceBehavior(.basedOnSize)
            .background(colors.background)
            .navigationTitle("Targets")
            .inlineTitle()
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .readingKeyboardShown($keyboardShown)
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: Spacing.sm) {
                    if let message = viewModel.formError {
                        NoticeBanner(message, kind: .error)
                    }
                    HStack(spacing: Spacing.sm) {
                        Button("Save targets") {
                            Task {
                                if await viewModel.saveTarget(draft) {
                                    dismiss()
                                }
                            }
                        }
                        .buttonStyle(.inIt(.primary, fullWidth: true))
                        .accessibilityIdentifier("nutrition.target.save")
                        if keyboardShown {
                            HideKeyboardButton()
                        }
                    }
                }
                .padding(.horizontal, Spacing.screenMargin)
                .padding(.vertical, Spacing.md)
                .background(colors.background)
            }
        }
    }
}

/// A labelled number field. The unit is the placeholder, so the label stays short.
private struct AmountField: View {
    let title: String
    let unit: String
    @Binding var text: String
    let identifier: String
    @Environment(\.colors) private var colors

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(title).font(Typography.caption).foregroundStyle(colors.textSecondary)
            InItTextField(unit, text: $text, identifier: identifier).numberPad()
        }
    }
}
