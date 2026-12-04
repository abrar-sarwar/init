import InItCore
import InItDesignSystem
import SwiftUI

/// Shown after a circle is created: the person's own Milo finds a new pea pod and settles in.
/// The pod holds only that Milo until others genuinely join; nobody is invented.
@MainActor
public struct CircleCreatedCelebrationView: View {
    private let circle: InItCore.Circle
    private let inviteCode: String?
    private let onEnter: () -> Void
    private let onClose: () -> Void
    private let line: String
    @State private var settled: Bool
    @State private var arrived = false
    @Environment(\.colors) private var colors
    @Environment(\.miloStyle) private var miloStyle
    @Environment(\.reducedMotionEnabled) private var reduceMotion

    private static let lines = ["Our own little corner.", "Let's grow something together."]

    public init(
        circle: InItCore.Circle,
        inviteCode: String?,
        startSettled: Bool = false,
        onEnter: @escaping () -> Void,
        onClose: @escaping () -> Void
    ) {
        self.circle = circle
        self.inviteCode = inviteCode
        self.onEnter = onEnter
        self.onClose = onClose
        // A stable pick, so the same circle always gets the same line.
        let seed = circle.id.rawValue.uuidString.utf8.reduce(0) { $0 &+ Int($1) }
        line = Self.lines[seed % Self.lines.count]
        _settled = State(initialValue: startSettled)
    }

    private let stageWidth: CGFloat = 260

    public var body: some View {
        // Sized to the space above the buttons so the spacers centre the pod; on a compact phone or at
        // large text it is taller than that and scrolls, while Invite and Enter stay pinned at the bottom.
        ScrollsWhenNeeded {
            VStack(spacing: Spacing.lg) {
                Spacer(minLength: Spacing.md)
                CircleAvatar(circle, size: .large)
                    .scaleEffect(arrived || reduceMotion ? 1 : 0.6)
                    .opacity(arrived || reduceMotion ? 1 : 0)
                VStack(spacing: Spacing.xs) {
                    Text(circle.name).font(Typography.title).foregroundStyle(colors.textPrimary).multilineTextAlignment(.center)
                        .accessibilityIdentifier("circle.celebration.name")
                    Text("Your circle is ready").font(Typography.subheadline).foregroundStyle(colors.textSecondary)
                }
                stage
                SpeechBubble(line, tail: .top, emphasized: true)
                    .opacity(settled ? 1 : 0)
                    .accessibilityIdentifier("circle.celebration.line")
                Spacer(minLength: Spacing.md)
            }
            .padding(.horizontal, Spacing.screenMargin)
            .frame(maxWidth: .infinity)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { actions }
        .background(colors.background)
        .navigationBarBackButtonHidden()
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close", action: onClose) } }
        .task { await play() }
        // The circle's own celebration comes first; an achievement it earned (First Pod) waits until it is closed.
        .deferAchievementCelebrations(.editing)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("screen.circleCreated")
    }

    /// Invite and Enter, pinned to the bottom of the screen.
    private var actions: some View {
        VStack(spacing: Spacing.sm) {
            if let inviteCode {
                ShareLink(item: CircleOverviewInvite.message(circle: circle, code: inviteCode)) {
                    Label("Invite friends", systemImage: "person.badge.plus").frame(maxWidth: .infinity)
                }
                .buttonStyle(.inIt(.primary, fullWidth: true))
                .accessibilityIdentifier("circle.celebration.invite")
            } else {
                Button("Invite friends", action: onEnter)
                    .buttonStyle(.inIt(.primary, fullWidth: true))
                    .accessibilityIdentifier("circle.celebration.invite")
            }
            Button("Enter the circle", action: onEnter)
                .buttonStyle(.inIt(.secondary, fullWidth: true))
                .accessibilityIdentifier("circle.celebration.enter")
        }
        .padding(.horizontal, Spacing.screenMargin)
        .padding(.top, Spacing.md)
        .padding(.bottom, Spacing.lg)
        .background(colors.background)
    }

    /// An empty pod; Milo hops in from the side, then the pod shows him seated.
    private var stage: some View {
        let style = PodStyle.resolve(id: circle.podStyleID, themeID: circle.themeID)
        return ZStack {
            PodView(
                members: settled ? [PodMember(id: "you", name: "You", style: miloStyle, isViewer: true)] : [],
                style: style,
                animated: false,
                width: stageWidth,
                decorationID: circle.podDecorationID
            )
            if !settled {
                MiloAvatarView(state: .happy, size: 64, style: miloStyle, animated: false)
                    .offset(x: arrived ? 0 : -stageWidth * 0.7, y: arrived ? -8 : -50)
                    .accessibilityHidden(true)
            }
        }
        .frame(width: stageWidth, height: stageWidth * 0.62)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Your Milo has settled into the new pea pod. You're the only one here so far.")
    }

    private func play() async {
        if settled || reduceMotion {
            arrived = true
            settled = true
            return
        }
        withAnimation(Motion.bouncy(reduceMotion: false)) { arrived = true }
        try? await Task.sleep(for: .milliseconds(900))
        withAnimation(Motion.standard(reduceMotion: false)) { settled = true }
    }
}
