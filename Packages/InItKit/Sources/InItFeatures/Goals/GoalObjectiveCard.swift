import InItCore
import InItDesignSystem
import SwiftUI

/// Milo's suggestions for a broad goal ("Lose weight"): a few commitments that work toward it, each one a tap to include.
/// Nothing is picked to start with, and "Not now" makes the goal on its own.
struct GoalObjectiveCard: View {
    @Bindable var viewModel: GoalEditorViewModel
    let objective: GoalObjective
    @Environment(\.colors) private var colors

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            HStack(alignment: .top, spacing: Spacing.sm) {
                MiloAvatarView(state: .encouraging, size: Size.miloRow)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(objective.intro).font(Typography.bodyEmphasis).foregroundStyle(colors.textPrimary)
                    Text("Pick any to add with this goal.")
                        .font(Typography.footnote).foregroundStyle(colors.textSecondary)
                }
            }
            VStack(spacing: 0) {
                ForEach(viewModel.recommendations) { recommendation in
                    row(recommendation)
                    if recommendation.id != viewModel.recommendations.last?.id {
                        Rectangle().fill(colors.border).frame(height: Size.hairline).accessibilityHidden(true)
                    }
                }
            }
            // The optional weight setup and "Not now" share one line when they fit, so the card stays short.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Spacing.md) {
                    weightLink
                    Spacer(minLength: 0)
                    notNow
                }
                VStack(alignment: .leading, spacing: 0) {
                    weightLink
                    notNow
                }
            }
        }
        .padding(Spacing.md)
        .background(colors.surface, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.md, style: .continuous).strokeBorder(colors.border, lineWidth: Size.hairline))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("goal.objective")
    }

    @ViewBuilder private var weightLink: some View {
        if objective.healthKind != nil, viewModel.healthKind == nil {
            Button {
                Task { await viewModel.setUpObjectiveHealthPlan() }
            } label: {
                Label("Add your weight (optional)", systemImage: "scalemass")
                    .font(Typography.footnote.weight(.semibold))
            }
            .buttonStyle(.plain)
            .foregroundStyle(colors.accentStrong)
            .frame(minHeight: Size.minimumTouchTarget)
            .accessibilityHint("Your current and target weight")
            .accessibilityIdentifier("goal.objective.weight")
        }
    }

    private var notNow: some View {
        Button("Not now") { viewModel.dismissObjective() }
            .buttonStyle(.plain)
            .font(Typography.footnote)
            .foregroundStyle(colors.textSecondary)
            .frame(minHeight: Size.minimumTouchTarget)
            .accessibilityIdentifier("goal.objective.dismiss")
    }

    private func row(_ recommendation: ObjectiveRecommendation) -> some View {
        let isOn = viewModel.chosenRecommendations.contains(recommendation.id)
        let suggestion = recommendation.suggestion
        return Button { viewModel.toggleRecommendation(recommendation.id) } label: {
            HStack(spacing: Spacing.md) {
                Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                    .font(Typography.title3)
                    .foregroundStyle(isOn ? colors.accentStrong : colors.textTertiary)
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(recommendation.existing?.title ?? suggestion.title)
                        .font(Typography.body).foregroundStyle(colors.textPrimary)
                        .multilineTextAlignment(.leading)
                    Text(recommendation.existing == nil ? suggestion.summary(for: suggestion.suggested)
                        .capitalizedFirst : "You already have this. Link it")
                        .font(Typography.caption).foregroundStyle(colors.textSecondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, Spacing.sm)
            .frame(minHeight: Size.minimumTouchTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityIdentifier("goal.objective.\(recommendation.id)")
    }
}

private extension String {
    var capitalizedFirst: String {
        prefix(1).uppercased() + dropFirst()
    }
}
