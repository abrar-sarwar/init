import InItCore
import InItDesignSystem
import SwiftUI

/// Someone who can be seen in the Focus place before a session starts: friends who are focusing now, and friends who are around.
public struct FocusLobbyFriend: Identifiable, Sendable, Hashable {
    public let id: UserID
    public let name: String
    public let avatarURL: URL?
    public let isFocusing: Bool

    public init(id: UserID, name: String, avatarURL: URL? = nil, isFocusing: Bool) {
        self.id = id
        self.name = name
        self.avatarURL = avatarURL
        self.isFocusing = isFocusing
    }

    var firstName: String {
        name.split(separator: " ").first.map(String.init) ?? name
    }

    var initials: String {
        let letters = name.split(separator: " ").prefix(2).compactMap(\.first).map { String($0).uppercased() }
        return letters.isEmpty ? "?" : letters.joined()
    }
}

extension [FocusLobbyFriend] {
    /// "Maya is focusing", "Maya and Sam are focusing", "Maya, Sam and 2 others are focusing".
    var focusingSentence: String? {
        let names = filter(\.isFocusing).map(\.firstName)
        switch names.count {
        case 0: return nil
        case 1: return "\(names[0]) is focusing"
        case 2: return "\(names[0]) and \(names[1]) are focusing"
        default: return "\(names[0]), \(names[1]) and \(names.count - 2) \(names.count == 3 ? "other" : "others") are focusing"
        }
    }

    var focusingCount: Int {
        filter(\.isFocusing).count
    }
}

/// The Focus place as a picture: your Milo at a desk with the friends who are focusing seated beside it.
/// Friends only appear when they really are in a session.
struct FocusLobbyScene: View {
    let environment: FocusEnvironment
    let friends: [FocusLobbyFriend]
    let myState: MiloAnimationState
    @Environment(\.miloStyle) private var miloStyle

    var body: some View {
        let seated = friends.filter(\.isFocusing).prefix(4)
        let milos = [FocusSceneMilo(id: "you", name: "You", style: miloStyle, state: myState, isViewer: true)]
            + seated.map { FocusSceneMilo(id: $0.id.description, name: $0.firstName, style: miloStyle, state: .focused) }
        FocusSceneView(
            look: environment.look, dusk: environment == .nightStudy ? 0.8 : 0.1, growth: 0.3, isBreak: false,
            milos: milos, overflow: max(0, friends.focusingCount - seated.count)
        )
    }
}

/// Today's way into Focus: a live picture of the room with whoever is in it, and one tap to go in.
struct FocusPlaceCard: View {
    let friends: [FocusLobbyFriend]
    let hasRoomToJoin: Bool
    let isRunning: Bool
    let environment: FocusEnvironment
    let onOpen: () -> Void
    @Environment(\.colors) private var colors

    var body: some View {
        Button(action: onOpen) {
            VStack(spacing: 0) {
                FocusLobbyScene(environment: environment, friends: friends, myState: isRunning ? .focused : .relaxed)
                    .frame(height: 200)
                caption
            }
            .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
            .overlay(alignment: .topLeading) { livePill.padding(Spacing.sm) }
            .overlay(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous).strokeBorder(colors.border, lineWidth: Size.hairline))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("today.lockIn")
    }

    private var actionTitle: String {
        isRunning ? "Back to session" : (hasRoomToJoin ? "Join" : "Enter")
    }

    @ViewBuilder private var livePill: some View {
        if friends.focusingCount > 0 {
            HStack(spacing: Spacing.xs) {
                Circle().fill(colors.accentStrong).frame(width: 8, height: 8)
                Text("\(friends.focusingCount) focusing now").font(Typography.caption)
            }
            .foregroundStyle(colors.textPrimary)
            .padding(.horizontal, Spacing.sm).padding(.vertical, Spacing.xs)
            .background(.ultraThinMaterial, in: Capsule())
        }
    }

    private var caption: some View {
        HStack(spacing: Spacing.sm) {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text("Focus").font(Typography.headline)
                Text(friends.focusingSentence ?? "Start a session. Friends can join you.")
                    .font(Typography.footnote).lineLimit(1)
            }
            .foregroundStyle(colors.textPrimary)
            Spacer(minLength: 0)
            Text(actionTitle)
                .font(Typography.bodyEmphasis).foregroundStyle(colors.textOnSelected)
                .padding(.horizontal, Spacing.md).frame(minHeight: Size.minimumTouchTarget)
                .background(colors.selected, in: Capsule())
        }
        .padding(Spacing.md)
        .background(colors.surface)
    }
}

/// The button on Today that opens Focus: a tiny picture of the room, who is in it, and one tap to go in.
struct FocusEntryButton: View {
    let friends: [FocusLobbyFriend]
    let hasRoomToJoin: Bool
    let isRunning: Bool
    let environment: FocusEnvironment
    let onOpen: () -> Void
    @Environment(\.colors) private var colors

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: Spacing.md) {
                FocusLobbyScene(environment: environment, friends: friends, myState: isRunning ? .focused : .relaxed)
                    .frame(width: 84, height: 64)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                    .allowsHitTesting(false)
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    HStack(spacing: Spacing.xs) {
                        Text("Focus").font(Typography.headline)
                        if friends.focusingCount > 0 {
                            Circle().fill(colors.accentStrong).frame(width: 8, height: 8)
                        }
                    }
                    Text(isRunning ? "Your session is running" : (friends.focusingSentence ?? "Start a session. Friends can join you."))
                        .font(Typography.footnote).foregroundStyle(colors.textSecondary).lineLimit(2)
                }
                .foregroundStyle(colors.textPrimary)
                Spacer(minLength: 0)
                Text(isRunning ? "Back" : (hasRoomToJoin ? "Join" : "Enter"))
                    .font(Typography.bodyEmphasis).foregroundStyle(colors.textOnSelected)
                    .padding(.horizontal, Spacing.md).frame(minHeight: Size.minimumTouchTarget)
                    .background(colors.selected, in: Capsule())
            }
            .padding(Spacing.sm)
            .background(colors.surface, in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous).strokeBorder(colors.border, lineWidth: Size.hairline))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("today.lockIn")
    }
}
