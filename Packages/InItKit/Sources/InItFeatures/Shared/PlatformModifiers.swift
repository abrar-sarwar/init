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

    /// Keeps a list's reorder handles and remove buttons showing, for screens that exist to rearrange.
    func activeEditMode() -> some View {
        #if os(iOS)
            environment(\.editMode, .constant(.active))
        #else
            self
        #endif
    }

    /// A "Done" key above keyboards that have no return key of their own (the number pad).
    func keyboardDoneButton() -> some View {
        #if os(iOS)
            toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") {
                        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                    }
                    .accessibilityIdentifier("keyboard.done")
                }
            }
        #else
            self
        #endif
    }

    /// The account field of a sign-in form: an email keyboard, offered to password managers as the user name.
    func accountField() -> some View {
        #if os(iOS)
            textContentType(.username).keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
        #else
            autocorrectionDisabled()
        #endif
    }

    /// Lets AutoFill and password managers fill a saved password, or offer to create and save a new one.
    func passwordField(isNew: Bool) -> some View {
        #if os(iOS)
            textContentType(isNew ? .newPassword : .password).textInputAutocapitalization(.never).autocorrectionDisabled()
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

    /// A full-screen cover on iPhone; a sheet where full-screen covers don't exist (the package's macOS test builds).
    func fullScreenCoverOrSheet<Content: View>(isPresented: Binding<Bool>, @ViewBuilder content: @escaping () -> Content) -> some View {
        #if os(iOS)
            fullScreenCover(isPresented: isPresented, content: content)
        #else
            sheet(isPresented: isPresented, content: content)
        #endif
    }
}

/// The software keyboard.
enum Keyboard {
    /// Puts the keyboard away, wherever the focus is.
    @MainActor static func hide() {
        #if os(iOS)
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        #endif
    }
}
