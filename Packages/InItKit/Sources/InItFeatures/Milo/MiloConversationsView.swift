import InItCore
import InItDesignSystem
import SwiftUI

/// Saved conversations with Milo: open one, delete one, delete all, or stop saving. On this device only.
/// Content only (no navigation stack): pushed from settings, or shown in a sheet that adds its own.
@MainActor
public struct MiloConversationsView: View {
    @Bindable var viewModel: MiloViewModel
    var onOpen: () -> Void = {}
    @State private var confirmDeleteAll = false
    @Environment(\.colors) private var colors

    public init(viewModel: MiloViewModel, onOpen: @escaping () -> Void = {}) {
        self.viewModel = viewModel
        self.onOpen = onOpen
    }

    public var body: some View {
        Form {
            Section {
                Toggle("Save conversations", isOn: Binding(
                    get: { viewModel.savesConversations },
                    set: { on in Task { await viewModel.setSavesConversations(on) } }
                ))
                .accessibilityIdentifier("milo.history.saving")
            } footer: {
                Text(
                    "Conversations are kept on this phone only, for your account, for up to 90 days. They aren't backed up or synced, and they never become Milo's memories by themselves. Turning this off stops saving new messages; what's already saved stays until you delete it."
                )
            }
            Section {
                if viewModel.savedConversations.isEmpty {
                    Text("No saved conversations").font(Typography.body).foregroundStyle(colors.textTertiary)
                }
                ForEach(viewModel.savedConversations) { conversation in
                    Button {
                        viewModel.open(conversation)
                        onOpen()
                    } label: {
                        VStack(alignment: .leading, spacing: Spacing.xxs) {
                            Text(conversation.title).font(Typography.body).foregroundStyle(colors.textPrimary).lineLimit(1)
                            Text(conversation.updatedAt.formatted(.relative(presentation: .named)))
                                .font(Typography.caption).foregroundStyle(colors.textTertiary)
                        }
                    }
                    .swipeActions {
                        Button("Delete", role: .destructive) { Task { await viewModel.deleteConversation(conversation.id) } }
                    }
                    .accessibilityIdentifier("milo.history.conversation")
                }
                if !viewModel.savedConversations.isEmpty {
                    Button("Delete all conversations", role: .destructive) { confirmDeleteAll = true }
                        .accessibilityIdentifier("milo.history.deleteAll")
                }
            } header: {
                Text("Past conversations")
            }
        }
        .navigationTitle("Conversations")
        .inlineTitle()
        .confirmationDialog("Delete every saved conversation?", isPresented: $confirmDeleteAll, titleVisibility: .visible) {
            Button("Delete all", role: .destructive) { Task { await viewModel.deleteAllConversations() } }
        }
        .task { await viewModel.refreshConversations() }
        .accessibilityIdentifier("milo.history")
    }
}

/// Settings > Milo & AI: one place for InIt AI consent, memories, conversation history and what is (never) sent.
@MainActor
public struct MiloSettingsView: View {
    @Bindable var viewModel: MiloViewModel
    @State private var showAI = false
    @Environment(\.colors) private var colors

    public init(viewModel: MiloViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        Form {
            if viewModel.offersAI {
                Section {
                    Button { showAI = true } label: {
                        LabeledContent("InIt AI, memories and preferences", value: viewModel.aiSettings.externalProcessing ? "On" : "Off")
                    }
                    .accessibilityIdentifier("settings.milo.ai")
                } footer: {
                    Text("Off until you turn it on. Includes what Milo may remember, and deleting it.")
                }
            } else {
                Section {
                    Text("Milo uses built-in replies on your phone. InIt AI isn't available in this version.")
                        .font(Typography.footnote).foregroundStyle(colors.textSecondary)
                }
            }
            if viewModel.keepsHistory {
                Section {
                    NavigationLink { MiloConversationsView(viewModel: viewModel) } label: {
                        LabeledContent("Conversations", value: viewModel.savesConversations ? "Saved on this phone" : "Not saved")
                    }
                    .accessibilityIdentifier("settings.milo.conversations")
                }
            }
            Section {
                VStack(alignment: .leading, spacing: Spacing.sm) {
                    Text("Sent, only with InIt AI on").font(Typography.headline).foregroundStyle(colors.textPrimary)
                    Text(
                        "Your message, the last few messages of the open conversation, your first name, your goal titles and InIt's own numbers for them, and memories you approved (if you allow it)."
                    )
                    .font(Typography.footnote).foregroundStyle(colors.textSecondary)
                    Text("Never sent").font(Typography.headline).foregroundStyle(colors.textPrimary)
                    Text(
                        "Apple Health data or goals that use it, your location, contacts, friends and circles, your email, and your saved conversation history."
                    )
                    .font(Typography.footnote).foregroundStyle(colors.textSecondary)
                    Text(
                        "InIt's AI service passes the request to an AI provider to write Milo's reply. It isn't used for ads, and Milo can't change your goals without your tap."
                    )
                    .font(Typography.footnote).foregroundStyle(colors.textTertiary)
                }
                .padding(.vertical, Spacing.xs)
            } header: {
                Text("Your privacy")
            }
        }
        .navigationTitle("Milo & AI")
        .inlineTitle()
        .sheet(isPresented: $showAI) { AISettingsView(viewModel: viewModel) }
        .task {
            await viewModel.loadAISettings()
            await viewModel.refreshConversations()
        }
        .accessibilityIdentifier("settings.milo")
    }
}
