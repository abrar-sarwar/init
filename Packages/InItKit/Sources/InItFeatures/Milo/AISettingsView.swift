import InItCore
import InItDesignSystem
import SwiftUI

/// The person's InIt AI choices: whether Milo may use InIt AI, whether he may use saved memories,
/// how much he pushes, and every memory he keeps (read, delete, or delete all). Everything is off
/// until they turn it on, and the screen says exactly what is and isn't sent.
@MainActor
public struct AISettingsView: View {
    @Bindable var viewModel: MiloViewModel
    @State private var sampleHistoryAdded = false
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
                if viewModel.aiClosedForAccount {
                    Section {
                        Text("InIt AI is open to invited alpha testers only. Milo keeps using built-in replies on your phone.")
                            .font(Typography.footnote).foregroundStyle(colors.textSecondary)
                            .accessibilityIdentifier("ai.notEnrolled")
                    }
                }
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
                if viewModel.dependencies.ai?.preferences != nil {
                    preferencesSection
                    if !viewModel.patterns.isEmpty {
                        patternsSection
                    }
                }
                if viewModel.dependencies.miloDeveloperTools {
                    sampleHistorySection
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

    /// Development builds only: synthetic history, so suggestions and patterns can be tried without waiting weeks.
    private var sampleHistorySection: some View {
        Section {
            Button(sampleHistoryAdded ? "Sample history added" : "Add sample history for testing Milo") {
                Task { sampleHistoryAdded = await viewModel.addSampleHistory() }
            }
            .disabled(sampleHistoryAdded)
            .accessibilityIdentifier("ai.sampleHistory")
        } header: {
            Text("Development build only")
        } footer: {
            Text(
                "Adds a private goal, Gym (sample), that started five weeks ago with two evening check-ins a week. Synthetic data; delete the goal any time."
            )
        }
    }

    /// What the person told Milo. Explicit, editable, and used by InIt's own rules (reminder times, focus length).
    private var preferencesSection: some View {
        Section {
            Picker("Reminders", selection: preference(\.reminderTime)) {
                Text("No preference").tag(MiloPreferences.ReminderTime?.none)
                ForEach(MiloPreferences.ReminderTime.allCases, id: \.self) { Text($0.rawValue.capitalized).tag(Optional($0)) }
            }
            .accessibilityIdentifier("ai.preferences.reminders")
            Picker("Focus sessions", selection: preference(\.focusLength)) {
                Text("No preference").tag(MiloPreferences.FocusLength?.none)
                ForEach(MiloPreferences.FocusLength.allCases, id: \.self) { Text($0.rawValue.capitalized).tag(Optional($0)) }
            }
            .accessibilityIdentifier("ai.preferences.focus")
            if !viewModel.preferences.isEmpty {
                Button("Reset Milo's preferences", role: .destructive) { Task { await viewModel.resetPreferences() } }
                    .accessibilityIdentifier("ai.preferences.reset")
            }
        } header: {
            Text("Your preferences")
        } footer: {
            Text("Set by you. Kept on this phone and used when Milo suggests a reminder time or a focus length.")
        }
    }

    /// What InIt noticed in the person's own check-ins. Labelled as a guess; confirm it or tell Milo it's wrong.
    private var patternsSection: some View {
        Section {
            ForEach(viewModel.patterns) { pattern in
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text(pattern.kind.phrase).font(Typography.subheadline).foregroundStyle(colors.textPrimary)
                    Text("Based on \(pattern.evidence)").font(Typography.caption).foregroundStyle(colors.textSecondary)
                    HStack(spacing: Spacing.sm) {
                        Button("That's right") { Task { await viewModel.confirm(pattern) } }
                            .buttonStyle(.inItTertiary)
                        Button("Not me") { Task { await viewModel.dismiss(pattern) } }
                            .buttonStyle(.inItTertiary)
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("ai.pattern.\(pattern.kind.rawValue)")
            }
        } header: {
            Text("What Milo has noticed")
        } footer: {
            Text("Guesses from your own check-ins, not facts. Milo mentions them only as \"seems\". \"Not me\" stops him using one.")
        }
    }

    private func preference<Value>(_ keyPath: WritableKeyPath<MiloPreferences, Value>) -> Binding<Value> {
        Binding(
            get: { viewModel.preferences[keyPath: keyPath] },
            set: { value in
                var next = viewModel.preferences
                next[keyPath: keyPath] = value
                Task { await viewModel.setPreferences(next) }
            }
        )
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
