import Observation
import SwiftUI
#if os(iOS)
    import UIKit
#endif

/// Whether the shell's floating tab bar is on screen. A full-height screen with its own bottom
/// bar (a chat and its composer) asks for it to step aside while it is open.
@MainActor
@Observable
public final class FloatingBarState {
    /// Screens currently asking for the bar to step aside.
    public private(set) var requests = 0

    public init() {}

    public var isHidden: Bool {
        requests > 0
    }

    public func requestHidden() {
        requests += 1
    }

    public func releaseHidden() {
        requests = max(0, requests - 1)
    }
}

private struct FloatingBarClearanceKey: EnvironmentKey {
    static let defaultValue: CGFloat = 0
}

public extension EnvironmentValues {
    /// How much of the bottom of the screen the floating tab bar covers right now, above the
    /// device's own safe area. Zero when the bar is away (keyboard up, a chat open) or absent.
    var floatingBarClearance: CGFloat {
        get { self[FloatingBarClearanceKey.self] }
        set { self[FloatingBarClearanceKey.self] = newValue }
    }
}

public extension View {
    /// For a tab's first screen, placed inside its navigation stack: everything in that stack,
    /// pushed screens included, ends above the floating tab bar.
    func clearingFloatingTabBar() -> some View {
        modifier(ClearsFloatingBar())
    }

    /// For a screen with its own bottom bar: the tab bar steps aside while the screen is open.
    func hidingFloatingTabBar() -> some View {
        modifier(HidesFloatingBar())
    }
}

private struct ClearsFloatingBar: ViewModifier {
    @Environment(\.floatingBarClearance) private var clearance

    func body(content: Content) -> some View {
        #if os(iOS)
            content.background {
                BottomSafeAreaLift(height: clearance).frame(width: 0, height: 0).accessibilityHidden(true)
            }
        #else
            content.safeAreaInset(edge: .bottom, spacing: 0) { Color.clear.frame(height: clearance) }
        #endif
    }
}

private struct HidesFloatingBar: ViewModifier {
    /// Absent in previews and tests that show a screen without the shell.
    @Environment(FloatingBarState.self) private var bar: FloatingBarState?

    func body(content: Content) -> some View {
        content
            .onAppear { bar?.requestHidden() }
            .onDisappear { bar?.releaseHidden() }
    }
}

#if os(iOS)
    /// Raises the bottom safe area of the navigation stack it sits in.
    ///
    /// SwiftUI's `safeAreaInset` stops at a navigation stack's boundary: applied around the stack
    /// it moved nothing inside it, and a composer pinned to the bottom ended up behind the bar.
    /// The stack is a navigation controller underneath, and an inset set there is inherited by
    /// every screen pushed onto it, so the clearance is handed over at that level.
    private struct BottomSafeAreaLift: UIViewControllerRepresentable {
        let height: CGFloat

        func makeUIViewController(context _: Context) -> Lifter {
            Lifter()
        }

        func updateUIViewController(_ lifter: Lifter, context _: Context) {
            lifter.height = height
            lifter.apply()
        }

        /// The stack can outlive the screen that set its inset; hand it back as it was found.
        static func dismantleUIViewController(_ lifter: Lifter, coordinator _: ()) {
            lifter.release()
        }

        final class Lifter: UIViewController {
            var height: CGFloat = 0
            /// The stack this screen raised, kept so the inset can be cleared when the screen goes.
            private weak var raised: UINavigationController?

            override func didMove(toParent parent: UIViewController?) {
                super.didMove(toParent: parent)
                apply()
            }

            override func viewWillAppear(_ animated: Bool) {
                super.viewWillAppear(animated)
                apply()
            }

            func apply() {
                guard let stack = navigationController else { return }
                raised = stack
                if stack.additionalSafeAreaInsets.bottom != height {
                    stack.additionalSafeAreaInsets.bottom = height
                }
            }

            func release() {
                raised?.additionalSafeAreaInsets.bottom = 0
                raised = nil
            }
        }
    }
#endif
