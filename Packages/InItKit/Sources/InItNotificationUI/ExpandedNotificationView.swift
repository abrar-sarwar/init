import InItCore
import InItDesignSystem
import SwiftUI

/// What a notification shows when it's pressed and held outside the app (the content extension). Minimal: the picture,
/// one eyebrow saying what it is, the title and body, and only where it means something, shared progress or one quiet
/// line about what answering does. The buttons underneath are the system's, from the notification's category.
public struct ExpandedNotificationView: View {
    private let notification: InItNotification
    private let category: PushPayload.Category
    private let rich: PushRichContent
    private let photo: Image?
    @Environment(\.colors) private var colors

    public init(notification: InItNotification, category: PushPayload.Category, rich: PushRichContent, photo: Image?) {
        self.notification = notification
        self.category = category
        self.rich = rich
        self.photo = photo
    }

    public var body: some View {
        Group {
            if category == .achievement {
                centred
            } else {
                standard
            }
        }
        .padding(Spacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(colors.background)
        .accessibilityElement(children: .combine)
    }

    /// A person, circle or Milo beside the words.
    private var standard: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            HStack(alignment: .center, spacing: Spacing.md) {
                art(size: Size.miloCompanion)
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    if let eyebrow {
                        Text(eyebrow.uppercased()).eyebrowStyle().foregroundStyle(colors.accentStrong)
                    }
                    Text(notification.title)
                        .font(Typography.headline).foregroundStyle(colors.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    if !notification.body.isEmpty {
                        Text(notification.body)
                            .font(Typography.subheadline).foregroundStyle(colors.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
            }
            if let progress = rich.progress {
                progressRow(progress)
            }
            if let note {
                Text(note)
                    .font(Typography.caption).foregroundStyle(colors.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// An achievement: the badge is the point, so it leads.
    private var centred: some View {
        VStack(spacing: Spacing.sm) {
            art(size: Size.achievementTile)
            Text("ACHIEVEMENT")
                .eyebrowStyle().foregroundStyle(colors.accentStrong)
            Text(notification.title)
                .font(Typography.title).foregroundStyle(colors.textPrimary).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if !notification.body.isEmpty {
                Text(notification.body)
                    .font(Typography.subheadline).foregroundStyle(colors.textSecondary).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func art(size: CGFloat) -> some View {
        NotificationArtView(
            kind: notification.kind, artwork: notification.artwork, rich: rich, photo: photo, size: size, animated: false,
            loadsRemote: false
        )
    }

    private func progressRow(_ progress: PushRichContent.Progress) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            ProgressBar(progress: progress.fraction)
            Text(progressText(progress))
                .font(Typography.footnoteStrong).foregroundStyle(colors.textSecondary).monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }

    func progressText(_ progress: PushRichContent.Progress) -> String {
        let amount = progress.total == 100 && progress.label == "of the goal"
            ? "\(progress.done)%" : "\(progress.done) of \(progress.total)"
        return progress.label.isEmpty ? amount : "\(amount) \(progress.label)"
    }

    /// One word on what this is, when the title doesn't already say.
    private var eyebrow: String? {
        if rich.isPrivate {
            return nil
        }
        switch category {
        case .friendRequest: return "Friend request"
        case .circleInvite: return "Invitation"
        case .message: return rich.circleName ?? "Message"
        case .progress: return rich.circleName
        case .reminder: return notification.kind == .focusComplete ? "Focus" : "Reminder"
        case .achievement, .general: return nil
        }
    }

    /// What answering does, so nothing is a surprise.
    private var note: String? {
        switch category {
        case .friendRequest: "Friends see each other's progress, never anything you keep private."
        case .circleInvite: "You choose what you share before you join."
        default: nil
        }
    }
}
