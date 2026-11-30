import Observation
import SwiftUI

/// Bumped when who the viewer can see changes (a block or an unblock).
///
/// Tabs and the screens pushed inside them stay alive while another tab is in front, so a screen
/// loaded before a block would otherwise keep showing that person until it happened to reload.
/// Screens that draw other people reload when this changes.
@MainActor
@Observable
public final class PeopleSignal {
    public private(set) var version = 0

    public init() {}

    public func changed() {
        version += 1
    }
}

public extension View {
    /// Runs `reload` whenever who the viewer can see changes. Does nothing outside the app shell.
    func reloadingWhenPeopleChange(_ reload: @escaping @MainActor () async -> Void) -> some View {
        modifier(ReloadsWhenPeopleChange(reload: reload))
    }
}

private struct ReloadsWhenPeopleChange: ViewModifier {
    /// Absent in previews and tests that show a screen without the shell.
    @Environment(PeopleSignal.self) private var people: PeopleSignal?
    let reload: @MainActor () async -> Void

    func body(content: Content) -> some View {
        content.onChange(of: people?.version) { _, _ in
            Task { await reload() }
        }
    }
}
