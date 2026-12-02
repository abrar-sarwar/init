import Foundation
import Observation

/// What the confirmation says. It follows the data map in `docs/SECURITY.md` ("Account deletion"); if one changes,
/// change the other.
public enum AccountDeletionCopy {
    public static let title = "Delete your account"

    public static let deletedForGood = [
        "Your profile, goals, check-ins, achievements, rewards and Milo's look",
        "Your friends, friend requests, blocks and presence",
        "Your circle memberships and join requests, reactions and encouragements",
        "Commitments you started that nobody else joined",
        "Health and location data, reminders and everything else InIt keeps on this device",
    ]

    public static let whatOthersSee = [
        "Direct-message conversations with you are deleted for both of you, including the messages they sent you.",
        "Encouragements you sent or received disappear, and focus rooms you hosted close.",
        "Circles you own pass to an admin or the longest-standing member. A circle with nobody else in it is deleted.",
        "Shared commitments carry on without your name. Your contributions leave their totals and someone else organises.",
    ]

    public static let cannotBeUndone = "This can't be undone. We can't recover the account, even if you ask."

    public static let federated = "If you signed in with Apple or Google, the account is deleted the same way. "
        + "To also remove Apple's link to InIt, open Settings, tap your name, then Sign in with Apple, and stop using it with InIt."

    public static let phrase = "DELETE"

    public static func prompt(handle: String?) -> String {
        if let handle, !handle.isEmpty {
            return "Type DELETE or @\(handle) to confirm"
        }
        return "Type DELETE to confirm"
    }
}

/// The deletion sheet's state machine: confirming -> deleting -> deleted, or back to confirming with a message.
/// Typing the phrase (or the username) is what arms the button; a second tap while deleting does nothing.
@MainActor
@Observable
public final class AccountDeletionViewModel {
    public enum Phase: Sendable, Equatable {
        case confirming
        case deleting
        case failed(String)
        case deleted
    }

    public var typed = ""
    public private(set) var phase: Phase = .confirming
    /// Said after a deletion that couldn't be confirmed but whose device wipe went ahead.
    public private(set) var note: String?
    public let handle: String?
    private let perform: @MainActor () async -> AccountDeletionOutcome

    public init(handle: String?, perform: @escaping @MainActor () async -> AccountDeletionOutcome) {
        self.handle = handle
        self.perform = perform
    }

    public var isDeleting: Bool {
        phase == .deleting
    }

    public var canConfirm: Bool {
        guard phase != .deleting, phase != .deleted else { return false }
        return Self.matches(typed, handle: handle)
    }

    public var errorMessage: String? {
        if case let .failed(message) = phase {
            message
        } else {
            nil
        }
    }

    /// `DELETE` in any case, or the username with or without the leading @.
    public static func matches(_ typed: String, handle: String?) -> Bool {
        let value = typed.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !value.isEmpty else { return false }
        if value == AccountDeletionCopy.phrase.lowercased() {
            return true
        }
        guard let handle, !handle.isEmpty else { return false }
        return value == handle.lowercased() || value == "@" + handle.lowercased()
    }

    public func confirm() async {
        guard canConfirm else { return }
        phase = .deleting
        switch await perform() {
        case .deleted: phase = .deleted
        case let .deletedUnconfirmed(text):
            note = text
            phase = .deleted
        case let .failed(message): phase = .failed(message)
        case .ignored: phase = .confirming
        }
    }
}
