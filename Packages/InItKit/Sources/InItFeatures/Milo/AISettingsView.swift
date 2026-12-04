import InItCore
import InItDesignSystem
import SwiftUI

/// The person's InIt AI choices: whether Milo may use InIt AI, whether he may use saved memories,
/// how much he pushes, and every memory he keeps (read, delete, or delete all). Everything is off
/// until they turn it on, and the screen says exactly what is and isn't sent.
@MainActor
public struct AISettingsView: View {
    @Bindable var viewModel: MiloViewModel
    @State private var memories: [MiloMemory] = []
    @State private var saving = false
    @State private var failed = false
    @State private var confirmDeleteAll = false
    @Environment(\.colors) private var colors
    @Environment(\.dismiss) private var dismiss

    public init(viewModel: MiloViewModel) {
        self.viewModel = viewModel
    }

    private var settings: AISettings {
        viewModel.aiSettings
    }

    public var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Use InIt AI for Milo", isOn: binding(\.externalProcessing))
                        .accessibilityIdentifier("ai.consent.external")
                } footer: {
                    Text(
                        "Milo sends your first name, your goal titles and the numbers InIt worked out (like \"2 of 3 this week\") to InIt's AI service, which uses an AI provider to write his replies. Never sent: Apple Health data or goals that use it, your location, your contacts, your friends or circles, or your email. Turn this off any time; Milo then uses built-in replies on your phone."
                    )
                }
                if let label = viewModel.aiLabel {
                    Section {
                        LabeledContent("Answers from", value: label)
                    }
                }
                Section {
                    Picker("How Milo nudges", selection: styleBinding) {
                        ForEach(AccountabilityStyle.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .accessibilityIdentifier("ai.style")
                } footer: {
                    Text("Changes Milo's tone only. Your targets and progress never change without you.")
                }
                Section {
                    Toggle("Let Milo use saved memories", isOn: binding(\.memoryEnabled))
                        .disabled(!settings.externalProcessing)
                        .accessibilityIdentifier("ai.consent.memory")
                    ForEach(memories) { memory in
                        VStack(alignment: .leading, spacing: Spacing.xxs) {
                            Text(memory.content).font(Typography.body).foregroundStyle(colors.textPrimary)
                            Text(memory.consent == .approved ? "Kept" : "Waiting for you")
                                .font(Typography.caption).foregroundStyle(colors.textTertiary)
                        }
                        .swipeActions { Button("Delete", role: .destructive) { Task { await delete(memory) } } }
                    }
                    if !memories.isEmpty {
                        Button("Delete all memories", role: .destructive) { confirmDeleteAll = true }
                            .accessibilityIdentifier("ai.memories.deleteAll")
                    }
                } header: {
                    Text("Memory")
                } footer: {
                    Text(
                        "Milo only remembers what you ask him to (\"Remember that I like evening workouts\") and only after you say yes. Health, people in your life and other sensitive topics are never kept."
                    )
                }
                if failed {
                    Section {
                        Text("Couldn't save that. Check your connection and try again.")
                            .font(Typography.footnote).foregroundStyle(colors.danger)
                    }
                }
            }
            .disabled(saving)
            .navigationTitle("Milo's AI")
            .inlineTitle()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .confirmationDialog("Delete every memory?", isPresented: $confirmDeleteAll, titleVisibility: .visible) {
                Button("Delete all", role: .destructive) { Task { await deleteAll() } }
            }
            .task {
                await viewModel.loadAISettings()
                await reloadMemories()
            }
        }
        .accessibilityIdentifier("ai.settings")
    }

    private func binding(_ keyPath: WritableKeyPath<AISettings, Bool>) -> Binding<Bool> {
        Binding(
            get: { settings[keyPath: keyPath] },
            set: { value in
                var next = settings
                next[keyPath: keyPath] = value
                save(AISettings(
                    externalProcessing: next.externalProcessing,
                    memoryEnabled: next.memoryEnabled,
                    accountabilityStyle: next.accountabilityStyle
                ))
            }
        )
    }

    private var styleBinding: Binding<AccountabilityStyle> {
        Binding(
            get: { settings.accountabilityStyle },
            set: { style in
                var next = settings
                next.accountabilityStyle = style
                save(next)
            }
        )
    }

    private func save(_ next: AISettings) {
        saving = true
        Task {
            failed = await !viewModel.updateAISettings(next)
            saving = false
        }
    }

    private func reloadMemories() async {
        guard let ai = viewModel.dependencies.ai else { return }
        memories = await (try? ai.memories.memories(ownedBy: viewModel.dependencies.currentUserID)) ?? []
    }

    private func delete(_ memory: MiloMemory) async {
        guard let ai = viewModel.dependencies.ai else { return }
        failed = await (try? ai.memories.delete(memory.id, by: viewModel.dependencies.currentUserID)) == nil
        await reloadMemories()
    }

    private func deleteAll() async {
        guard let ai = viewModel.dependencies.ai else { return }
        failed = await (try? ai.memories.deleteAll(ownedBy: viewModel.dependencies.currentUserID)) == nil
        await reloadMemories()
    }
}
