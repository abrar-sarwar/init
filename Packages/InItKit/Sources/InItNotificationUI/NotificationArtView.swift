import InItCore
import InItDesignSystem
import SwiftUI

/// The picture on a notification, drawn the same way everywhere: the banners and notification center inside the app,
/// the image attached to a push on the lock screen, and the expanded view. A real photo when there is one (the person's
/// profile picture, the circle's photo); otherwise InIt's own art: initials on pea green, the circle's emblem, the
/// achievement's badge, or Milo. Never an emoji.
public struct NotificationArtView: View {
    private let kind: NotificationKind
    private let artwork: NotificationArtwork
    private let rich: PushRichContent
    private let photo: Image?
    private let size: CGFloat
    private let animated: Bool
    private let loadsRemote: Bool
    @Environment(\.colors) private var colors

    /// - Parameters:
    ///   - photo: an image already loaded (outside the app: the picture the service extension downloaded). Inside the
    ///     app, leave it out: a person's `avatarURL` is loaded as usual.
    ///   - loadsRemote: `false` outside the app, where the photo was already tried once: without it, initials.
    public init(
        kind: NotificationKind, artwork: NotificationArtwork, rich: PushRichContent = PushRichContent(), photo: Image? = nil,
        size: CGFloat = Size.miloRow, animated: Bool = true, loadsRemote: Bool = true
    ) {
        self.loadsRemote = loadsRemote
        self.kind = kind
        self.artwork = artwork
        self.rich = rich
        self.photo = photo
        self.size = size
        self.animated = animated
    }

    public var body: some View {
        Group {
            // Private previews: nobody's name or face, only Milo (an achievement's badge is the person's own).
            if rich.isPrivate, !isAchievement {
                milo(.happy)
            } else {
                art
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    @ViewBuilder private var art: some View {
        switch artwork {
        case let .person(name, url):
            if let photo {
                photo.resizable().scaledToFill().frame(width: size, height: size).clipShape(Circle())
                    .overlay(Circle().strokeBorder(colors.surface, lineWidth: 2))
            } else {
                Avatar(initials: Self.initials(name), url: loadsRemote ? url : nil, size: size)
            }
        case let .circle(_, name):
            NotificationCircleArt(identity: rich.circleIdentity ?? CircleIdentity(), name: name, photo: photo, size: size)
        case let .milo(mood):
            milo(rich.miloMood ?? mood)
        case let .achievement(artworkID, _):
            AchievementBadgeView(
                artworkID: artworkID, rarity: rich.rarity.flatMap(BadgeRarity.init(rawValue:)) ?? .rare, size: size,
                animated: animated
            )
        case let .symbol(name):
            Image(systemName: name)
                .font(.system(size: size * 0.42, weight: .bold, design: .rounded))
                .foregroundStyle(colors.textOnSelected)
                .frame(width: size, height: size)
                .background(colors.selected, in: RoundedRectangle(cornerRadius: size * 0.32, style: .continuous))
        }
    }

    private var isAchievement: Bool {
        if case .achievement = artwork {
            true
        } else {
            false
        }
    }

    private func milo(_ mood: MiloMood) -> some View {
        MiloAvatarView(state: Self.miloState(mood, kind: kind), size: size * 0.8, animated: animated)
            .frame(width: size, height: size)
    }

    public static func initials(_ name: String) -> String {
        let words = name.split(separator: " ").prefix(2)
        let letters = words.compactMap(\.first).map(String.init).joined()
        return letters.isEmpty ? "?" : letters.uppercased()
    }

    public static func miloState(_ mood: MiloMood, kind: NotificationKind) -> MiloAnimationState {
        switch (mood, kind) {
        case (_, .milo): .waving
        case (_, .focusComplete): .excited
        case (.cheering, _): .celebrating
        case (.thinking, _): .curious
        case (.sleepy, _): .sleepy
        case (.happy, _): .happy
        }
    }
}

/// A circle's picture for a notification: its photo if one came with the push, otherwise its emblem, initials or the
/// default pea pod, exactly as `CircleAvatar` draws them in the app.
struct NotificationCircleArt: View {
    let identity: CircleIdentity
    let name: String
    let photo: Image?
    let size: CGFloat

    var body: some View {
        Group {
            if let photo {
                photo.resizable().scaledToFill()
            } else {
                switch identity.normalized.kind {
                case .default, .image:
                    DefaultCircleArtView()
                case .emblem:
                    CircleEmblemArtView(
                        emblemID: CircleEmblemCatalog.emblem(id: identity.emblemID).id,
                        background: Self.color(CircleEmblemCatalog.background(id: identity.backgroundColorID)),
                        foreground: Self.color(CircleEmblemCatalog.foreground(id: identity.foregroundColorID)),
                        patternID: identity.patternID
                    )
                case .initials:
                    CircleInitialsArtView(
                        text: identity.displayInitials(for: name),
                        background: Self.color(CircleEmblemCatalog.background(id: identity.backgroundColorID)),
                        foreground: Self.color(CircleEmblemCatalog.foreground(id: identity.foregroundColorID)),
                        patternID: identity.patternID
                    )
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
    }

    static func color(_ option: CircleColorOption) -> Color {
        ColorValue(hex: UInt32(option.hex, radix: 16) ?? 0x1F4D36).color
    }
}
