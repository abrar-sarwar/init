import InItCore
import InItDesignSystem
import SwiftUI

/// Typed confirmation before the account is deleted. Compact: what goes, what others see, one field, one button.
@MainActor
struct AccountDeletionSheet: View {
    @State private var viewModel: AccountDeletionViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colors) private var colors
    @FocusState private var focused: Bool

    init(viewModel: AccountDeletionViewModel) {
        _viewModel = State(initialValue: viewModel)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.lg) {
                    list("Deleted for good", AccountDeletionCopy.deletedForGood)
                    list("What other people see", AccountDeletionCopy.whatOthersSee)
                    Text(AccountDeletionCopy.cannotBeUndone)
                        .font(Typography.footnote.weight(.semibold))
                        .foregroundStyle(colors.danger)
                    Text(AccountDeletionCopy.federated)
                        .font(Typography.caption)
                        .foregroundStyle(colors.textSecondary)
                    VStack(alignment: .leading, spacing: Spacing.sm) {
                        Text(AccountDeletionCopy.prompt(handle: viewModel.handle))
                            .font(Typography.footnote)
                            .foregroundStyle(colors.textSecondary)
                        InItTextField("DELETE", text: $viewModel.typed, systemImage: "trash", identifier: "profile.delete.confirmField")
                            .plainTextField()
                            .focused($focused)
                            .disabled(viewModel.isDeleting)
                    }
                    if let message = viewModel.errorMessage {
                        NoticeBanner(message, kind: .error)
                    }
                    Button(viewModel.isDeleting ? "Deleting…" : "Delete my account") {
                        Task {
                            await viewModel.confirm()
                            if viewModel.phase == .deleted {
                                dismiss()
                            }
                        }
                    }
                    .buttonStyle(.inIt(.destructive, fullWidth: true))
                    .disabled(!viewModel.canConfirm)
                    .accessibilityIdentifier("profile.delete.confirm")
                }
                .padding(.horizontal, Spacing.screenMargin)
                .padding(.vertical, Spacing.md)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(colors.background)
            .navigationTitle(AccountDeletionCopy.title)
            .inlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .disabled(viewModel.isDeleting)
                        .accessibilityIdentifier("profile.delete.cancel")
                }
            }
        }
        .interactiveDismissDisabled(viewModel.isDeleting)
        .presentationDetents([.large])
    }

    private func list(_ heading: String, _ lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(heading).font(Typography.subheadline.weight(.semibold)).foregroundStyle(colors.textPrimary)
            ForEach(lines, id: \.self) { line in
                HStack(alignment: .firstTextBaseline, spacing: Spacing.sm) {
                    Text("•").foregroundStyle(colors.textTertiary)
                    Text(line).foregroundStyle(colors.textSecondary)
                }
                .font(Typography.footnote)
            }
        }
    }
}
