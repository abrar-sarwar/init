#if DEBUG
    import InItCore
    import InItDesignSystem
    import SwiftUI

    /// ⚠️ Debug builds only. Plays each presentation level with labelled sample content, for design review, screenshots
    /// and the UI tests (`--ui-test-notification-demo`). Nothing here reaches the server or anyone else.
    @MainActor
    enum NotificationDemo {
        static func micro(_ presenter: InAppNotificationPresenter) {
            presenter.confirm(MicroFeedback("Goal saved.", symbolName: "checkmark", tone: .saved))
        }

        static func social(_ presenter: InAppNotificationPresenter, now: Date) async {
            await presenter.post(InItNotification(
                kind: .friendRequest, title: "Alex wants to lock in with you", body: "Say yes to see each other's progress.",
                artwork: .person(name: "Alex Rivera", avatarURL: nil), destination: .friends, createdAt: now,
                dedupeKey: "demo|friend|\(now.timeIntervalSince1970)", actorID: UserID(), actions: [.acceptFriend, .declineFriend]
            ))
        }

        /// Five check-ins from one circle in a second: one banner, folded ("+4"), never five.
        static func burst(_ presenter: InAppNotificationPresenter, now: Date) async {
            let circle = CircleID()
            for (index, name) in ["Sam", "Priya", "Jordan", "Mia", "Leo"].enumerated() {
                await presenter.post(InItNotification(
                    kind: .accountability, title: NotificationVoice.line(for: .friendCheckedIn(name: name), seed: name),
                    body: NotificationVoice.line(for: .circleActive, seed: "\(index)"),
                    artwork: .circle(id: circle, name: "Morning Runners"), destination: .today, createdAt: now,
                    dedupeKey: "demo|burst|\(name)|\(now.timeIntervalSince1970)", circleID: circle, actions: [.cheer]
                ))
            }
        }

        static func achievement(_ presenter: InAppNotificationPresenter, now: Date) async {
            await presenter.post(InItNotification(
                kind: .achievement, title: "All done for today.", body: "Every commitment for today, done. You're making this a habit.",
                artwork: .milo(.cheering), destination: .today, createdAt: now, dedupeKey: "demo|alldone|\(now.timeIntervalSince1970)"
            ))
        }

        static func milestone(onDone: @escaping () -> Void) -> MilestoneCelebrationView {
            MilestoneCelebrationView(
                eyebrow: "Streak", number: 30, unit: "days in a row", title: "Thirty Days",
                detail: "A commitment kept every day for a month.", miloLine: "Thirty days. That's a habit now.",
                shareText: "Thirty days in a row on InIt.", onDone: onDone
            )
        }
    }

    /// The developer screen's notification lab: one button per level.
    struct NotificationDemoLab: View {
        @Environment(InAppNotificationPresenter.self) private var presenter: InAppNotificationPresenter?
        @Environment(\.dependencies) private var dependencies
        @State private var showsMilestone = false

        var body: some View {
            List {
                Section {
                    Text("Labelled samples. Nothing is sent.").font(Typography.caption)
                }
                if let presenter {
                    Button("Level 1: confirmation") { NotificationDemo.micro(presenter) }
                    Button("Level 2: friend request") { Task { await NotificationDemo.social(presenter, now: Date()) } }
                    Button("Level 2: burst from one circle") { Task { await NotificationDemo.burst(presenter, now: Date()) } }
                    Button("Level 3: all done for today") { Task { await NotificationDemo.achievement(presenter, now: Date()) } }
                } else {
                    Text("Open this from inside the app to see banners.")
                }
                Button("Level 4: 30-day milestone") { showsMilestone = true }
            }
            .navigationTitle("Notifications")
            .fullScreenCoverIfAvailable(isPresented: $showsMilestone) {
                NotificationDemo.milestone { showsMilestone = false }
            }
        }
    }

    /// Plays the levels in order when the app is launched with `--ui-test-notification-demo=<level>`.
    struct NotificationDemoLauncher: ViewModifier {
        let presenter: InAppNotificationPresenter
        @State private var showsMilestone = false

        static var requested: String? {
            ProcessInfo.processInfo.arguments.first { $0.hasPrefix("--ui-test-notification-demo=") }
                .map { String($0.dropFirst("--ui-test-notification-demo=".count)) }
        }

        func body(content: Content) -> some View {
            content
                .task {
                    guard let level = Self.requested else { return }
                    try? await Task.sleep(for: .seconds(2))
                    let now = Date()
                    switch level {
                    case "micro": NotificationDemo.micro(presenter)
                    case "social": await NotificationDemo.social(presenter, now: now)
                    case "burst": await NotificationDemo.burst(presenter, now: now)
                    case "achievement": await NotificationDemo.achievement(presenter, now: now)
                    case "milestone": showsMilestone = true
                    default: break
                    }
                }
                .fullScreenCoverIfAvailable(isPresented: $showsMilestone) {
                    NotificationDemo.milestone { showsMilestone = false }
                }
        }
    }

    private extension View {
        func fullScreenCoverIfAvailable(isPresented: Binding<Bool>, @ViewBuilder content: @escaping () -> some View) -> some View {
            #if os(iOS)
                fullScreenCover(isPresented: isPresented, content: content)
            #else
                sheet(isPresented: isPresented, content: content)
            #endif
        }
    }
#endif

extension View {
    /// Debug builds: the UI tests' notification demo. Release builds: nothing.
    func notificationDemo(_ presenter: InAppNotificationPresenter) -> some View {
        #if DEBUG
            modifier(NotificationDemoLauncher(presenter: presenter))
        #else
            self
        #endif
    }
}
