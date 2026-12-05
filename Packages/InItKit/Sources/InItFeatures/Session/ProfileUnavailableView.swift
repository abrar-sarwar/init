import InItDesignSystem
import SwiftUI

/// Shown when the account is signed in but its profile couldn't be loaded. Offers a retry instead of
/// sending a returning person back through onboarding.
struct ProfileUnavailableView: View {
    @Bindable var session: SessionController
    @Environment(\.colors) private var colors

    var body: some View {
        VStack(spacing: Spacing.lg) {
            Spacer()
            EmptyState(
                systemImage: "wifi.exclamationmark",
                title: "Can't reach InIt right now",
                message: "Your account is fine. Check your connection and try again."
            )
            Button {
                Task { await session.retryProfile() }
            } label: {
                HStack {
                    if session.isBusy {
                        ProgressView().tint(colors.textOnAccent)
                    }
                    Text("Try again")
                }
            }
            .buttonStyle(.inIt(.primary, fullWidth: true))
            .disabled(session.isBusy)
            .accessibilityIdentifier("profileUnavailable.retry")
            Button("Sign out") { Task { await session.signOut() } }
                .buttonStyle(.inItTertiary)
            Spacer()
        }
        .padding(.horizontal, Spacing.screenMargin)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(colors.background.ignoresSafeArea())
        .accessibilityIdentifier("screen.profileUnavailable")
    }
}
