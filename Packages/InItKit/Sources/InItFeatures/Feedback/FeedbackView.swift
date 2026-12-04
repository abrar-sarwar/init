import InItCore
import InItDesignSystem
import SwiftUI
#if canImport(PhotosUI)
    import PhotosUI
#endif

/// Profile → Send feedback.
struct FeedbackView: View {
    @State private var model: FeedbackViewModel
    @Environment(\.colors) private var colors
    @Environment(\.dismiss) private var dismiss
    #if canImport(PhotosUI)
        @State private var photo: PhotosPickerItem?
    #endif

    init(model: FeedbackViewModel) {
        _model = State(initialValue: model)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                if model.phase == .sent {
                    sent
                } else {
                    form
                }
            }
            .padding(.horizontal, Spacing.screenMargin)
            .padding(.vertical, Spacing.lg)
        }
        .background(colors.background.ignoresSafeArea())
        .navigationTitle("Send feedback")
        .inlineTitle()
        .accessibilityIdentifier("screen.feedback")
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            Text("You're one of the first people using InIt. Anything you tell us goes straight to the person building it.")
                .font(Typography.subheadline)
                .foregroundStyle(colors.textSecondary)

            VStack(alignment: .leading, spacing: Spacing.sm) {
                ForEach(FeedbackKind.allCases) { kind in
                    Button { model.kind = kind } label: {
                        HStack(spacing: Spacing.sm) {
                            Image(systemName: kind.systemImage)
                                .frame(width: Spacing.xl)
                            Text(kind.title)
                            Spacer()
                            if model.kind == kind {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(colors.accentStrong)
                            }
                        }
                        .font(Typography.body)
                        .foregroundStyle(colors.textPrimary)
                        .padding(Spacing.md)
                        .background(
                            model.kind == kind ? colors.surfaceElevated : colors.surface,
                            in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("feedback.kind.\(kind.rawValue)")
                    .accessibilityAddTraits(model.kind == kind ? .isSelected : [])
                }
            }

            TextEditor(text: $model.message)
                .font(Typography.body)
                .frame(minHeight: 140)
                .padding(Spacing.sm)
                .scrollContentBackground(.hidden)
                .background(colors.surface, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                .overlay(alignment: .topLeading) {
                    if model.message.isEmpty {
                        Text("What happened, or what would make it better?")
                            .font(Typography.body)
                            .foregroundStyle(colors.textTertiary)
                            .padding(Spacing.md)
                            .allowsHitTesting(false)
                    }
                }
                .accessibilityIdentifier("feedback.message")

            screenshotPicker

            Label("Sent with it: \(model.context.summary). Never your goals, messages or Health data.", systemImage: "info.circle")
                .font(Typography.caption)
                .foregroundStyle(colors.textTertiary)

            if let message = model.errorMessage {
                NoticeBanner(message, kind: .error)
            }

            Button {
                Task { await model.send() }
            } label: {
                HStack {
                    if model.phase == .sending {
                        ProgressView().tint(colors.textOnAccent)
                    }
                    Text("Send")
                }
            }
            .buttonStyle(.inIt(.primary, fullWidth: true))
            .disabled(!model.canSend)
            .accessibilityIdentifier("feedback.send")
        }
    }

    @ViewBuilder
    private var screenshotPicker: some View {
        #if canImport(PhotosUI)
            HStack {
                PhotosPicker(selection: $photo, matching: .images, photoLibrary: .shared()) {
                    Label(model.screenshot == nil ? "Attach a screenshot" : "Screenshot attached", systemImage: "photo")
                }
                .buttonStyle(.inItTertiary)
                .accessibilityIdentifier("feedback.screenshot")
                if model.screenshot != nil {
                    Button("Remove") {
                        photo = nil
                        model.attach(nil)
                    }
                    .buttonStyle(.inItTertiary)
                }
            }
            .onChange(of: photo) { _, item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self) {
                        model.attach(ImageDownscaler.jpegData(from: data, maxDimension: 1600))
                    }
                }
            }
        #endif
    }

    private var sent: some View {
        VStack(spacing: Spacing.lg) {
            EmptyState(
                systemImage: "checkmark.seal",
                title: "Thanks, got it",
                message: "Your feedback was sent."
            )
            Button("Send another") { model.reset() }
                .buttonStyle(.inIt(.secondary, fullWidth: true))
            Button("Done") { dismiss() }
                .buttonStyle(.inItTertiary)
        }
        .frame(maxWidth: .infinity)
        .accessibilityIdentifier("feedback.sent")
    }
}
