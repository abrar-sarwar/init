import InItCore
import InItDesignSystem
import SwiftUI

/// Today's one compact card for doing things together: friends online or focusing, sessions to
/// join, and the way to start one. Shows only what is really there; with nobody around it is a
/// single row offering to lock in.
struct FriendsRightNow: View {
    let friends: [TodayViewModel.ActiveFriend]
    let rooms: [FocusRoomSummary]
    let ongoing: FocusRoomSummary?
    let onLockIn: () -> Void
    @Environment(\.colors) private var colors

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            HStack(spacing: Spacing.sm) {
                Text("Friends right now").font(Typography.headline).foregroundStyle(colors.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Button(ongoing == nil ? "Lock in" : "Back to session", action: onLockIn)
                    .buttonStyle(.inIt(.primary))
                    .accessibilityIdentifier("today.lockIn")
            }
            if !friends.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: Spacing.md) {
                        ForEach(friends) { friend in
                            VStack(spacing: Spacing.xxs) {
                                FramedAvatar(
                                    initials: initials(friend.profile.displayName), url: friend.profile.avatarURL, size: Size.miloRow,
                                    frameID: friend.profile.equippedFrameID
                                )
                                    .overlay(alignment: .bottomTrailing) { PresenceDot(friend.presence) }
                                Text(friend.profile.displayName.split(separator: " ").first.map(String.init) ?? friend.profile.handle)
                                    .font(Typography.caption).foregroundStyle(colors.textSecondary).lineLimit(1)
                            }
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("\(friend.profile.displayName), \(friend.presence.title)")
                        }
                    }
                }
            }
            ForEach(rooms, id: \.room.id) { summary in
                FocusRoomRow(summary: summary, now: Date(), onJoin: onLockIn)
            }
            if friends.isEmpty, rooms.isEmpty {
                Text(ongoing == nil ? "Start a focus session. Friends can join you." : "Your focus session is still running.")
                    .font(Typography.footnote).foregroundStyle(colors.textSecondary)
            }
        }
        .padding(Spacing.md)
        .background(colors.surface, in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous).strokeBorder(colors.border, lineWidth: Size.hairline))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("today.friendsRightNow")
    }

    private func initials(_ name: String) -> String {
        let letters = name.split(separator: " ").prefix(2).compactMap(\.first).map { String($0).uppercased() }
        return letters.isEmpty ? "?" : letters.joined()
    }
}

/// The four presence states as a small dot: green online, yellow away, blue focusing, grey offline.
struct PresenceDot: View {
    let presence: FriendPresence
    @Environment(\.colors) private var colors

    init(_ presence: FriendPresence) {
        self.presence = presence
    }

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: Spacing.md, height: Spacing.md)
            .overlay(Circle().strokeBorder(colors.surface, lineWidth: Spacing.xxs))
            .accessibilityHidden(true)
    }

    private var color: Color {
        switch presence {
        case .online: colors.success
        case .away: colors.warning
        case .focusing: colors.info
        case .offline: colors.textTertiary
        }
    }
}
