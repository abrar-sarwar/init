import InItCore
import InItDesignSystem
import SwiftUI

/// What may appear on a card by default, and whether to hear when a week or month is ready.
/// Kept on this device. The preview before every share still has the last word.
@MainActor
public struct WrappedPreferencesView: View {
    private let viewModel: WrappedViewModel
    @Environment(\.colors) private var colors
    @Environment(\.dismiss) private var dismiss

    public init(viewModel: WrappedViewModel) {
        self.viewModel = viewModel
    }

    private var shareable: [WrappedCategory] {
        WrappedCategory.allCases.filter { $0 != .health }
    }

    public var body: some View {
        Form {
            Section {
                ForEach(shareable) { category in
                    Toggle(category.title, isOn: Binding(
                        get: { viewModel.preferences.enabledCategories.contains(category) },
                        set: { viewModel.setCategory(category, enabled: $0) }
                    ))
                    .accessibilityIdentifier("wrapped.pref.\(category.rawValue)")
                }
                Toggle("Commitment names", isOn: Binding(
                    get: { viewModel.preferences.includesCommitmentNames },
                    set: { viewModel.setIncludesNames($0) }
                ))
                .accessibilityIdentifier("wrapped.pref.names")
            } header: {
                Text("On a card by default")
            } footer: {
                Text("Health numbers are always off until you switch one on in the preview. Private readings never go on a card.")
            }
            Section {
                Toggle("Your week is ready", isOn: Binding(
                    get: { viewModel.preferences.weeklyReadyNotification },
                    set: { value in Task { await viewModel.setReadyNotification(.week, enabled: value) } }
                ))
                .accessibilityIdentifier("wrapped.pref.weekly")
                Toggle("Your month is ready", isOn: Binding(
                    get: { viewModel.preferences.monthlyReadyNotification },
                    set: { value in Task { await viewModel.setReadyNotification(.month, enabled: value) } }
                ))
                .accessibilityIdentifier("wrapped.pref.monthly")
            } header: {
                Text("Notifications")
            } footer: {
                Text(viewModel.notificationsDenied
                    ? "Notifications are off for InIt in Settings. Turn them on there to hear when it's ready."
                    : "One quiet note at the start of the week or month. Off until you switch it on.")
            }
        }
        .scrollContentBackground(.hidden)
        .background(colors.background)
        .navigationTitle("Wrapped settings")
        .inlineTitle()
        .toolbar {
            ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
        }
        .accessibilityIdentifier("screen.wrapped.settings")
    }
}
