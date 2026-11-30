import SwiftUI
#if os(iOS)
    import UIKit
#endif

/// iOS-only modifiers wrapped so the package still type-checks on macOS.
extension View {
    func emailField() -> some View {
        #if os(iOS)
            textContentType(.emailAddress).keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
        #else
            autocorrectionDisabled()
        #endif
    }

    func plainTextField() -> some View {
        #if os(iOS)
            textInputAutocapitalization(.never).autocorrectionDisabled()
        #else
            autocorrectionDisabled()
        #endif
    }

    func numberPad() -> some View {
        #if os(iOS)
            keyboardType(.decimalPad)
        #else
            self
        #endif
    }

    func inlineTitle() -> some View {
        #if os(iOS)
            navigationBarTitleDisplayMode(.inline)
        #else
            self
        #endif
    }

    /// For a tab's first screen, which draws its own headline. Screens pushed on top of it show
    /// the bar again by themselves.
    func hidingNavigationBar() -> some View {
        #if os(iOS)
            toolbar(.hidden, for: .navigationBar)
        #else
            self
        #endif
    }

    func hapticOnChange<V: Equatable>(_ value: V) -> some View {
        #if os(iOS)
            sensoryFeedback(.selection, trigger: value)
        #else
            self
        #endif
    }

    /// Keeps `isVisible` in step with the software keyboard. Always false where there isn't one.
    func trackingKeyboard(_ isVisible: Binding<Bool>) -> some View {
        #if os(iOS)
            onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
                isVisible.wrappedValue = true
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
                isVisible.wrappedValue = false
            }
        #else
            self
        #endif
    }
}
