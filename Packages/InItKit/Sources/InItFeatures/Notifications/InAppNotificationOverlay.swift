import InItCore
import InItDesignSystem
import SwiftUI

/// Draws the presenter's banner and confirmation pill at the top of the screen, below the Dynamic Island and status bar.
/// It sits over the app (in its own window on iOS, so it floats over sheets too) and never moves or re-lays out what's
/// underneath. Swipe up to dismiss; tap to open; hold to keep it.
@MainActor
public struct InAppNotificationOverlay: View {
    let presenter: InAppNotificationPresenter
    /// Where the banner currently is, in screen points, so the window around it only takes touches there.
    var onInteractiveFrames: ([CGRect]) -> Void = { _ in }
    @Environment(\.colors) private var colors
    @Environment(\.reducedMotionEnabled) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @State private var drag: CGFloat = 0
    @State private var bannerFrame: CGRect = .zero
    @State private var pillFrame: CGRect = .zero

    public init(presenter: InAppNotificationPresenter, onInteractiveFrames: @escaping ([CGRect]) -> Void = { _ in }) {
        self.presenter = presenter
        self.onInteractiveFrames = onInteractiveFrames
    }

    public var body: some View {
        VStack(spacing: Spacing.sm) {
            if let banner = presenter.banner {
                bannerView(banner)
                    .id(banner.id)
                    .transition(reduceMotion ? .opacity : .asymmetric(
                        insertion: .move(edge: .top).combined(with: .scale(scale: 0.92, anchor: .top)).combined(with: .opacity),
                        removal: .move(edge: .top).combined(with: .opacity)
                    ))
            }
            if let feedback = presenter.feedback {
                MicroFeedbackPill(feedback: feedback)
                    .id(feedback.id)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { pillFrame = $0 }
                    .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                    .accessibilityIdentifier("notification.feedback")
            }
        }
        .padding(.horizontal, Spacing.md)
        .padding(.top, Spacing.xs)
        .frame(maxWidth: 520)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(Motion.bouncy(reduceMotion: reduceMotion), value: presenter.banner?.id)
        .animation(Motion.snappy(reduceMotion: reduceMotion), value: presenter.banner?.foldedCount)
        .animation(Motion.snappy(reduceMotion: reduceMotion), value: presenter.feedback?.id)
        .sensoryFeedback(trigger: presenter.banner?.id) { _, new in
            guard new != nil, let level = presenter.banner?.level else { return nil }
            return level >= .achievement ? .success : .impact(weight: .light, intensity: 0.7)
        }
        .sensoryFeedback(trigger: presenter.feedback?.id) { _, new in
            new == nil ? nil : .impact(flexibility: .soft, intensity: 0.5)
        }
        .onChange(of: presenter.banner?.id) { _, id in
            drag = 0
            if id == nil {
                bannerFrame = .zero
            }
            if let banner = presenter.banner {
                AccessibilityNotification.Announcement(Self.spoken(banner)).post()
            }
            reportFrames()
        }
        .onChange(of: presenter.feedback?.id) { _, id in
            if id == nil {
                pillFrame = .zero
            }
            reportFrames()
        }
        .onChange(of: bannerFrame) { _, _ in reportFrames() }
        .onChange(of: pillFrame) { _, _ in reportFrames() }
        .onAppear { presenter.voiceOverRunning = voiceOver }
        .onChange(of: voiceOver) { _, on in presenter.voiceOverRunning = on }
    }

    private func reportFrames() {
        onInteractiveFrames([presenter.banner == nil ? .zero : bannerFrame, presenter.feedback == nil ? .zero : pillFrame]
            .filter { !$0.isEmpty })
    }

    private func bannerView(_ banner: InItNotification) -> some View {
        Group {
            if banner.level >= .achievement {
                NotificationCelebrationCard(notification: banner)
            } else {
                NotificationBannerCard(notification: banner, waiting: presenter.waitingCount) { action in
                    Task { await presenter.perform(action, on: banner) }
                }
            }
        }
        .offset(y: drag)
        .opacity(drag < 0 ? max(0.3, 1 + drag / 160) : 1)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { bannerFrame = $0 }
        .contentShape(Rectangle())
        .onTapGesture { Task { await presenter.openBanner() } }
        // High priority: a swipe that starts on Accept or Not now still dismisses (the buttons used to swallow it). A tap
        // never moves 6 points, so it still reaches the buttons.
        .highPriorityGesture(
            DragGesture(minimumDistance: 6)
                .onChanged { value in
                    presenter.pause()
                    let y = value.translation.height
                    // Up follows the finger; down resists, so it can't be pulled into the screen.
                    drag = y < 0 ? y : y / (1 + y / 24)
                }
                .onEnded { value in
                    let flick = value.predictedEndTranslation.height
                    if value.translation.height < -28 || flick < -90 {
                        withAnimation(Motion.snappy(reduceMotion: reduceMotion)) { drag = -240 }
                        Task { await presenter.dismiss(banner.id, response: .dismissed) }
                    } else {
                        withAnimation(Motion.bouncy(reduceMotion: reduceMotion)) { drag = 0 }
                        presenter.resume()
                    }
                }
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Self.spoken(banner))
        .accessibilityHint(banner.destination == nil ? "" : "Double-tap to open.")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(named: "Dismiss") { Task { await presenter.dismiss(banner.id, response: .dismissed) } }
        .accessibilityActions {
            ForEach(banner.actions, id: \.self) { action in
                Button(action.title) { Task { await presenter.perform(action, on: banner) } }
            }
        }
        .accessibilityIdentifier("notification.banner")
    }

    static func spoken(_ banner: InItNotification) -> String {
        [banner.title, banner.body].filter { !$0.isEmpty }.joined(separator: ". ")
    }
}

#if canImport(UIKit)
    import UIKit

    /// A window above the app's own that only takes touches where a banner is, so banners float over sheets and full-
    /// screen covers without blocking anything around them.
    final class NotificationOverlayWindow: UIWindow {
        var interactiveFrames: [CGRect] = []

        /// Touches outside a banner fall through to the app underneath. Only real touches: accessibility asks without an
        /// event, and refusing it too would hide the banners from VoiceOver (and UI tests).
        override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
            if event != nil, !interactiveFrames.contains(where: { $0.insetBy(dx: -4, dy: -4).contains(point) }) {
                return nil
            }
            return super.hitTest(point, with: event)
        }
    }

    /// Puts the overlay in its own window on the scene this view is in, and takes it down when the view goes.
    struct NotificationOverlayInstaller: UIViewRepresentable {
        let presenter: InAppNotificationPresenter
        let colors: ResolvedColors
        let colorScheme: ColorScheme

        func makeUIView(context: Context) -> InstallerView {
            let view = InstallerView()
            view.isUserInteractionEnabled = false
            view.configure(presenter: presenter, colors: colors, colorScheme: colorScheme)
            return view
        }

        func updateUIView(_ view: InstallerView, context: Context) {
            view.configure(presenter: presenter, colors: colors, colorScheme: colorScheme)
        }

        static func dismantleUIView(_ view: InstallerView, coordinator: ()) {
            view.teardown()
        }

        final class InstallerView: UIView {
            private var window_: NotificationOverlayWindow?
            private var host: UIHostingController<AnyView>?
            private var presenter: InAppNotificationPresenter?
            private var colors: ResolvedColors?
            private var colorScheme: ColorScheme = .light

            func configure(presenter: InAppNotificationPresenter, colors: ResolvedColors, colorScheme: ColorScheme) {
                let changed = self.presenter !== presenter || self.colors != colors || self.colorScheme != colorScheme
                self.presenter = presenter
                self.colors = colors
                self.colorScheme = colorScheme
                if changed {
                    host?.rootView = rootView()
                    window_?.overrideUserInterfaceStyle = colorScheme == .dark ? .dark : .light
                }
            }

            override func didMoveToWindow() {
                super.didMoveToWindow()
                guard let scene = window?.windowScene, window_ == nil else { return }
                let overlay = NotificationOverlayWindow(windowScene: scene)
                overlay.windowLevel = .normal + 1
                overlay.backgroundColor = .clear
                overlay.overrideUserInterfaceStyle = colorScheme == .dark ? .dark : .light
                let host = UIHostingController(rootView: rootView())
                host.view.backgroundColor = .clear
                overlay.rootViewController = host
                overlay.isHidden = false
                window_ = overlay
                self.host = host
            }

            private func rootView() -> AnyView {
                guard let presenter, let colors else { return AnyView(EmptyView()) }
                return AnyView(
                    InAppNotificationOverlay(presenter: presenter) { [weak self] frames in
                        self?.window_?.interactiveFrames = frames
                    }
                    .environment(\.colors, colors)
                    .environment(\.colorScheme, colorScheme)
                )
            }

            func teardown() {
                window_?.isHidden = true
                window_?.rootViewController = nil
                window_ = nil
                host = nil
            }
        }
    }
#endif

public extension View {
    /// Shows in-app notifications over this view and everything it presents.
    func inAppNotifications(_ presenter: InAppNotificationPresenter) -> some View {
        modifier(InAppNotificationHostModifier(presenter: presenter))
    }
}

private struct InAppNotificationHostModifier: ViewModifier {
    let presenter: InAppNotificationPresenter
    @Environment(\.colors) private var colors
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        #if canImport(UIKit)
            content.background {
                NotificationOverlayInstaller(presenter: presenter, colors: colors, colorScheme: colorScheme)
                    .frame(width: 0, height: 0)
                    .accessibilityHidden(true)
            }
        #else
            content.overlay { InAppNotificationOverlay(presenter: presenter) }
        #endif
    }
}
