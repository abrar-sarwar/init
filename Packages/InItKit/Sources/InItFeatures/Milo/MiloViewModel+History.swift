import Foundation
import InItCore

/// Milo's saved conversations (on this device, per account). See `MiloConversationHistory.swift` for what is kept
/// apart: history is text the person can see and delete; it never becomes a memory and is never sent as a whole.
extension MiloViewModel {
    /// Turns older than this aren't sent as context, even in a reopened conversation.
    static let contextWindow: TimeInterval = 6 * 3600

    /// Restores the most recent conversation after a relaunch, and reads the saving switch.
    func restoreConversation() async {
        guard let store = dependencies.miloConversations else { return }
        let user = dependencies.currentUserID
        savesConversations = await store.isSaving(for: user)
        savedConversations = await store.conversations(for: user)
        guard messages.isEmpty, savesConversations, let latest = savedConversations.first else { return }
        conversationID = latest.id
        conversationStartedAt = latest.startedAt
        messages = latest.messages.map(MiloChatMessage.init(restoring:))
    }

    /// Re-reads the list and the switch (they can change from Settings > Milo & AI). If the open conversation was
    /// deleted there, the screen starts a new one instead of saving it back.
    public func refreshConversations() async {
        guard let store = dependencies.miloConversations else { return }
        let user = dependencies.currentUserID
        let wasSaved = savedConversations.contains { $0.id == conversationID }
        savesConversations = await store.isSaving(for: user)
        savedConversations = await store.conversations(for: user)
        if wasSaved, !savedConversations.contains(where: { $0.id == conversationID }), !isThinking {
            resetConversation()
        }
    }

    /// Saves the open conversation (after a reply, a card's outcome, a decision). Off when the person turned saving
    /// off, and nothing is written until they've said something.
    func conversationChanged() {
        guard let store = dependencies.miloConversations, savesConversations, messages.contains(where: { $0.role == .user })
        else { return }
        let user = dependencies.currentUserID
        let now = dependencies.dateProvider.now()
        let conversation = MiloSavedConversation(
            id: conversationID,
            startedAt: conversationStartedAt ?? messages.first?.sentAt ?? now,
            updatedAt: now,
            messages: messages.map { $0.saved(now: now) }
        )
        if conversationStartedAt == nil {
            conversationStartedAt = conversation.startedAt
        }
        // Saves run one after another (the store reads, then writes): two quick saves never overwrite each other.
        let previous = saveTask
        saveTask = Task {
            await previous?.value
            await store.save(conversation, for: user)
            savedConversations = await store.conversations(for: user)
        }
    }

    /// The recent turns of the open conversation that may go with a request: the last few, and only from the last
    /// few hours, so reopening an old conversation doesn't send it again.
    func contextHistory(now: Date) -> [MiloChatMessage] {
        messages.filter { now.timeIntervalSince($0.sentAt) <= Self.contextWindow }
    }

    /// Starts a new conversation. The current one stays in the history (if saving is on).
    public func startNewConversation() {
        conversationChanged()
        resetConversation()
    }

    /// Opens a saved conversation. Its cards come back as notes: nothing in it can be confirmed again.
    public func open(_ saved: MiloSavedConversation) {
        guard !isThinking else { return }
        conversationChanged()
        resetConversation()
        conversationID = saved.id
        conversationStartedAt = saved.startedAt
        messages = saved.messages.map(MiloChatMessage.init(restoring:))
        resumeConversation()
    }

    public func deleteConversation(_ id: UUID) async {
        guard let store = dependencies.miloConversations else { return }
        await saveTask?.value // a save already under way finishes first, so it can't bring the conversation back
        await store.delete(id, for: dependencies.currentUserID)
        savedConversations = await store.conversations(for: dependencies.currentUserID)
        if id == conversationID {
            resetConversation()
        }
    }

    public func deleteAllConversations() async {
        guard let store = dependencies.miloConversations else { return }
        await saveTask?.value
        await store.deleteAll(for: dependencies.currentUserID)
        savedConversations = []
        resetConversation()
    }

    /// Turning saving off keeps what is already saved (the person can delete it separately); new messages aren't kept.
    public func setSavesConversations(_ on: Bool) async {
        guard let store = dependencies.miloConversations else { return }
        await store.setSaving(on, for: dependencies.currentUserID)
        savesConversations = on
        if on {
            conversationChanged()
        }
    }

    /// Whether this build keeps conversations at all.
    public var keepsHistory: Bool {
        dependencies.miloConversations != nil
    }
}
