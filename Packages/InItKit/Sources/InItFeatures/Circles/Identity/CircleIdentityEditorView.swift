import InItCore
import InItDesignSystem
import SwiftUI
#if canImport(PhotosUI)
    import PhotosUI
#endif

/// Choose a circle's picture: the InIt pea pod, a photo, a custom emblem or initials. Every
/// option is free. Changes are a draft until Done.
@MainActor
public struct CircleIdentityEditorView: View {
    @State private var viewModel: CircleIdentityEditorViewModel
    private let onDone: (CircleIdentity) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colors) private var colors
    #if canImport(PhotosUI)
        @State private var pickerItem: PhotosPickerItem?
    #endif
    @State private var showCamera = false

    public init(viewModel: CircleIdentityEditorViewModel, onDone: @escaping (CircleIdentity) -> Void) {
        _viewModel = State(initialValue: viewModel)
        self.onDone = onDone
    }

    private struct Source: Identifiable {
        let kind: CircleIdentityKind
        let title: String
        let symbol: String
        var id: CircleIdentityKind {
            kind
        }
    }

    private static let sources: [Source] = [
        .init(kind: .default, title: "Pea pod", symbol: "leaf"),
        .init(kind: .image, title: "Photo", symbol: "photo"),
        .init(kind: .emblem, title: "Emblem", symbol: "sparkles"),
        .init(kind: .initials, title: "Initials", symbol: "textformat"),
    ]

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: Spacing.lg) {
                    CircleAvatar(identity: viewModel.identity, name: viewModel.circleName, size: .hero, showsRing: true)
                        .overlay(alignment: .center) {
                            if viewModel.isUploading {
                                ProgressView().padding(Spacing.md).background(.ultraThinMaterial, in: Circle())
                            }
                        }
                        .padding(.top, Spacing.md)
                        .accessibilityIdentifier("circle.identity.preview")
                    Text(viewModel.circleName.isEmpty ? "Your circle" : viewModel.circleName)
                        .font(Typography.title3).foregroundStyle(colors.textPrimary)
                    sourcePicker
                    Group {
                        switch viewModel.kind {
                        case .default: defaultPane
                        case .image: photoPane
                        case .emblem: emblemPane
                        case .initials: initialsPane
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if let message = viewModel.message {
                        NoticeBanner(message, kind: .error)
                    }
                    Text("Free for everyone. This is the circle's picture; the pod inside still shows its members.")
                        .font(Typography.caption).foregroundStyle(colors.textTertiary).multilineTextAlignment(.center)
                }
                .padding(.horizontal, Spacing.screenMargin)
                .padding(.bottom, Spacing.xl)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(colors.background)
            .navigationTitle("Circle picture")
            .inlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        Task {
                            await viewModel.discard()
                            dismiss()
                        }
                    }
                    .accessibilityIdentifier("circle.identity.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        Task {
                            let identity = await viewModel.finish()
                            onDone(identity)
                            dismiss()
                        }
                    }
                    .disabled(viewModel.isUploading)
                    .accessibilityIdentifier("circle.identity.done")
                }
            }
            #if canImport(UIKit)
            .navigationDestination(isPresented: $viewModel.isCropping) {
                if let image = viewModel.cropImage {
                    CircleCropView(
                        image: image,
                        circleName: viewModel.circleName,
                        isBusy: viewModel.isUploading,
                        onUse: { crop in Task { await viewModel.commitCrop(crop) } },
                        onCancel: { viewModel.cancelCrop() }
                    )
                    .navigationTitle("Crop")
                    .inlineTitle()
                    .navigationBarBackButtonHidden()
                }
            }
            .fullScreenCover(isPresented: $showCamera) {
                CameraPicker(
                    onCapture: { data in
                        showCamera = false
                        viewModel.receivePhoto(data)
                    },
                    onCancel: { showCamera = false }
                )
                .ignoresSafeArea()
            }
            #endif
        }
        .accessibilityIdentifier("screen.circleIdentity")
    }

    // MARK: Source

    private var sourcePicker: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Spacing.sm) {
                ForEach(Self.sources) { source in
                    SelectableChip(source.title, systemImage: source.symbol, isSelected: viewModel.kind == source.kind) {
                        viewModel.choose(source.kind)
                    }
                    .accessibilityIdentifier("circle.identity.source.\(source.kind.rawValue)")
                }
            }
            .padding(.horizontal, 1)
        }
    }

    private var defaultPane: some View {
        paneCard {
            Text("The InIt pea pod: three peas, one pod. Every circle starts here, and you can always come back.")
                .font(Typography.subheadline).foregroundStyle(colors.textSecondary)
        }
    }

    // MARK: Photo

    private var photoPane: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            #if canImport(PhotosUI)
                PhotosPicker(selection: $pickerItem, matching: .images, photoLibrary: .shared()) {
                    Label(viewModel.hasImage ? "Choose a different photo" : "Choose from your library", systemImage: "photo.on.rectangle")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.inIt(viewModel.hasImage ? .secondary : .primary, fullWidth: true))
                .accessibilityIdentifier("circle.identity.photoPicker")
                .onChange(of: pickerItem) { _, item in
                    guard let item else { return }
                    Task {
                        defer { pickerItem = nil }
                        if let data = try? await item.loadTransferable(type: Data.self) {
                            viewModel.receivePhoto(data)
                        } else {
                            viewModel.reportPickerFailure()
                        }
                    }
                }
            #endif
            #if canImport(UIKit)
                Button { showCamera = true } label: {
                    Label(CameraPicker.isAvailable ? "Take a photo" : "Camera isn't available here", systemImage: "camera")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.inIt(.secondary, fullWidth: true))
                .disabled(!CameraPicker.isAvailable)
                .accessibilityIdentifier("circle.identity.camera")
            #endif
            #if DEBUG && canImport(UIKit)
                if CircleIdentityEditorViewModel.offersSamplePhotos {
                    Button { viewModel.useSamplePhoto(viewModel.hasImage ? 1 : 0) } label: {
                        Label("Use sample photo (UI tests)", systemImage: "photo.badge.plus").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.inIt(.tertiary, fullWidth: true))
                    .accessibilityIdentifier("circle.identity.samplePhoto")
                }
            #endif
            if viewModel.hasImage {
                HStack(spacing: Spacing.sm) {
                    Button { viewModel.reposition() } label: { Label("Reposition", systemImage: "crop") }
                        .buttonStyle(.inIt(.tertiary))
                        .accessibilityIdentifier("circle.identity.reposition")
                    Button(role: .destructive) { viewModel.removeImage() } label: { Label("Remove photo", systemImage: "trash") }
                        .buttonStyle(.inIt(.destructive))
                        .accessibilityIdentifier("circle.identity.removePhoto")
                }
                Text("Removing the photo brings back the pea-pod emblem.")
                    .font(Typography.caption).foregroundStyle(colors.textTertiary)
            }
            if case let .failed(text) = viewModel.uploadState {
                paneCard {
                    VStack(alignment: .leading, spacing: Spacing.sm) {
                        Label(text, systemImage: "exclamationmark.triangle").font(Typography.subheadline).foregroundStyle(colors.danger)
                        Text("Your cropped picture is kept. Try again when you're ready; nothing was changed on your circle.")
                            .font(Typography.caption).foregroundStyle(colors.textSecondary)
                        Button("Try again") { Task { await viewModel.retryUpload() } }
                            .buttonStyle(.inIt(.primary))
                            .accessibilityIdentifier("circle.identity.retry")
                    }
                }
                .accessibilityIdentifier("circle.identity.uploadFailed")
            }
        }
    }

    // MARK: Emblem

    private var emblemPane: some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            titled("Symbol") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 52), spacing: Spacing.sm)], spacing: Spacing.sm) {
                    ForEach(CircleEmblemCatalog.emblems) { emblem in
                        Button { viewModel.emblemID = emblem.id } label: {
                            CircleEmblemArtView(
                                emblemID: emblem.id,
                                background: CircleColors.color(CircleEmblemCatalog.background(id: viewModel.backgroundColorID)),
                                foreground: CircleColors.color(CircleEmblemCatalog.foreground(id: viewModel.foregroundColorID)),
                                patternID: nil
                            )
                            .frame(width: 52, height: 52)
                            .clipShape(Circle())
                            .overlay(selectionRing(viewModel.emblemID == emblem.id))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(emblem.name)
                        .accessibilityAddTraits(viewModel.emblemID == emblem.id ? [.isSelected] : [])
                        .accessibilityIdentifier("circle.identity.emblem.\(emblem.id)")
                    }
                }
            }
            colorRows
            patternRow
        }
    }

    // MARK: Initials

    private var initialsPane: some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            titled("Letters") {
                InItTextField(
                    CircleIdentity.initials(from: viewModel.circleName),
                    text: Binding(
                        get: { viewModel.initialsText },
                        set: { viewModel.initialsText = String($0.prefix(3)).uppercased() }
                    ),
                    systemImage: "textformat",
                    identifier: "circle.identity.initials"
                )
                Text("Up to 3 letters. Leave empty to use your circle's name.").font(Typography.caption)
                    .foregroundStyle(colors.textTertiary)
            }
            colorRows
            patternRow
        }
    }

    // MARK: Shared pieces

    private var colorRows: some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            titled("Background") {
                swatches(CircleEmblemCatalog.backgrounds, selected: viewModel.backgroundColorID, prefix: "background") {
                    viewModel.backgroundColorID = $0
                }
            }
            titled(viewModel.kind == .initials ? "Letter colour" : "Emblem colour") {
                swatches(CircleEmblemCatalog.foregrounds, selected: viewModel.foregroundColorID, prefix: "foreground") {
                    viewModel.foregroundColorID = $0
                }
            }
        }
    }

    private var patternRow: some View {
        titled("Pattern") {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Spacing.sm) {
                    ForEach(CircleEmblemCatalog.patterns) { pattern in
                        SelectableChip(pattern.name, isSelected: viewModel.patternID == pattern.id) { viewModel.patternID = pattern.id }
                            .accessibilityIdentifier("circle.identity.pattern.\(pattern.id)")
                    }
                }
                .padding(.horizontal, 1)
            }
        }
    }

    private func swatches(
        _ options: [CircleColorOption],
        selected: String,
        prefix: String,
        choose: @escaping (String) -> Void
    ) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Spacing.sm) {
                ForEach(options) { option in
                    Button { choose(option.id) } label: {
                        Circle().fill(CircleColors.color(option)).frame(width: 36, height: 36)
                            .overlay(Circle().strokeBorder(colors.border, lineWidth: Size.hairline))
                            .padding(3)
                            .overlay(selectionRing(selected == option.id))
                            .frame(minWidth: Size.minimumTouchTarget, minHeight: Size.minimumTouchTarget)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(option.name)
                    .accessibilityAddTraits(selected == option.id ? [.isSelected] : [])
                    .accessibilityIdentifier("circle.identity.\(prefix).\(option.id)")
                }
            }
            .padding(.horizontal, 1)
        }
    }

    @ViewBuilder
    private func selectionRing(_ isSelected: Bool) -> some View {
        if isSelected {
            Circle().strokeBorder(colors.accentStrong, lineWidth: 3)
        }
    }

    private func titled(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text(title).font(Typography.subheadline.weight(.semibold)).foregroundStyle(colors.textSecondary)
            content()
        }
    }

    private func paneCard(@ViewBuilder content: () -> some View) -> some View {
        content()
            .padding(Spacing.md)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(colors.surface, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.md, style: .continuous).strokeBorder(colors.border, lineWidth: Size.hairline))
    }
}
