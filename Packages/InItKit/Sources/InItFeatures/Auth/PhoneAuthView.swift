import InItCore
import InItDesignSystem
import SwiftUI

/// Sign in or sign up with a phone number: country and number, then the six-digit code.
struct PhoneAuthView: View {
    @Bindable var session: SessionController
    @State private var model: PhoneSignInViewModel
    @FocusState private var focused: Bool
    @Environment(\.colors) private var colors

    init(session: SessionController) {
        self.session = session
        _model = State(initialValue: PhoneSignInViewModel(service: session.dependencies_.phoneAuth))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text(model.step == .number ? "Your phone number" : "Enter the code")
                        .font(Typography.display).foregroundStyle(colors.textPrimary)
                        .accessibilityAddTraits(.isHeader)
                    Text(model.step == .number
                        ? "We'll text you a code. New or returning, it's the same way in."
                        : "We sent a code to \(model.number?.masked ?? "your phone").")
                        .font(Typography.subheadline).foregroundStyle(colors.textSecondary)
                }
                .padding(.top, Spacing.lg)

                if !model.isAvailable {
                    NoticeBanner(PhoneAuthError.notConfigured.errorDescription ?? "", kind: .info)
                        .accessibilityIdentifier("auth.phone.unavailable")
                }
                if model.step == .number {
                    numberStep
                } else {
                    codeStep
                }
                if let message = model.errorMessage {
                    NoticeBanner(message, kind: .error).accessibilityIdentifier("auth.phone.error")
                }
            }
            .padding(.horizontal, Spacing.screenMargin)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(colors.background)
        .inlineTitle()
        .animation(.easeInOut(duration: 0.25), value: model.step)
        .accessibilityIdentifier("screen.auth.phone")
    }

    // MARK: Number

    private var numberStep: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            HStack(spacing: Spacing.sm) {
                Menu {
                    Picker("Country", selection: $model.country) {
                        ForEach(PhoneCountry.all) { country in
                            Text("\(country.flag) \(country.name) (+\(country.dialCode))").tag(country)
                        }
                    }
                } label: {
                    HStack(spacing: Spacing.xxs) {
                        Text(model.country.flag)
                        Text("+\(model.country.dialCode)").font(Typography.bodyEmphasis)
                        Image(systemName: "chevron.down").font(.caption.weight(.bold))
                    }
                    .foregroundStyle(colors.textPrimary)
                    .padding(.horizontal, Spacing.md)
                    .frame(minHeight: Size.minimumTouchTarget)
                    .background(RoundedRectangle(cornerRadius: Radius.md, style: .continuous).fill(colors.surface))
                }
                .accessibilityLabel("Country: \(model.country.name), plus \(model.country.dialCode)")
                .accessibilityIdentifier("auth.phone.country")
                InItTextField("Phone number", text: $model.nationalNumber, systemImage: "phone", identifier: "auth.phone.number")
                    .focused($focused)
                #if os(iOS)
                    .keyboardType(.phonePad)
                    .textContentType(.telephoneNumber)
                #endif
            }
            Button {
                Task { await model.sendCode() }
            } label: {
                HStack {
                    if model.isWorking {
                        ProgressView().tint(colors.textOnAccent)
                    }
                    Text("Send code")
                }
            }
            .buttonStyle(.inIt(.primary, fullWidth: true))
            .disabled(!model.canSend)
            .accessibilityIdentifier("auth.phone.send")
            Text("Standard message rates may apply. We use your number only to sign you in.")
                .font(Typography.caption).foregroundStyle(colors.textTertiary)
        }
    }

    // MARK: Code

    private var codeStep: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            InItTextField("6-digit code", text: $model.code, systemImage: "number", identifier: "auth.phone.code")
                .focused($focused)
            #if os(iOS)
                .keyboardType(.numberPad)
                .textContentType(.oneTimeCode)
            #endif
                .onChange(of: model.code) { _, new in
                    if new.count == PhoneSignInViewModel.codeLength {
                        Task { await verify() }
                    }
                }
            Button {
                Task { await verify() }
            } label: {
                HStack {
                    if model.isWorking || session.isBusy {
                        ProgressView().tint(colors.textOnAccent)
                    }
                    Text("Verify")
                }
            }
            .buttonStyle(.inIt(.primary, fullWidth: true))
            .disabled(!model.canVerify || session.isBusy)
            .accessibilityIdentifier("auth.phone.verify")
            HStack {
                Button(model.resendRemaining > 0 ? "Send again in \(model.resendRemaining)s" : "Send a new code") {
                    Task { await model.resend() }
                }
                .disabled(!model.canResend)
                .accessibilityIdentifier("auth.phone.resend")
                Spacer()
                Button("Change number") { model.editNumber() }
                    .accessibilityIdentifier("auth.phone.edit")
            }
            .font(Typography.subheadline.weight(.semibold))
            .foregroundStyle(colors.accentStrong)
        }
    }

    private func verify() async {
        guard let authSession = await model.verify() else { return }
        await session.completeSignIn(with: authSession)
    }
}
