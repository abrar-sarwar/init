import SwiftUI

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

    func hapticOnChange<V: Equatable>(_ value: V) -> some View {
        #if os(iOS)
            sensoryFeedback(.selection, trigger: value)
        #else
            self
        #endif
    }
}
