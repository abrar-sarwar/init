import InItDesignSystem
import SwiftUI

/// Shown instead of the app when a production build is misconfigured. Deliberately blunt:
/// a misconfigured release must never limp along on fixtures.
public struct ConfigurationFailureView: View {
    private let message: String
    @Environment(\.colors) private var colors

    public init(message: String) {
        self.message = message
    }

    public var body: some View {
        ZStack {
            colors.background.ignoresSafeArea()
            EmptyState(
                systemImage: "exclamationmark.triangle",
                title: "InIt can't start",
                message: message
            )
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("screen.configurationFailure")
    }
}
