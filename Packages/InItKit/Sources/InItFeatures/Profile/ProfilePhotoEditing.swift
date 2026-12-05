import InItCore
import InItDesignSystem
import SwiftUI
#if canImport(PhotosUI)
    import PhotosUI
#endif

public extension View {
    /// The source choice, photo library, camera and crop screen for changing a person's own photo or banner.
    /// Start it with `editor.begin(.avatar)` or `editor.begin(.banner)`.
    ///
    /// - Parameters:
    ///   - hasPicture: whether the kind currently has a picture of its own (offers "Remove").
    ///   - bannerNote: shown when choosing a banner, e.g. that an earned banner is worn over the photo.
    func profilePhotoEditing(
        _ editor: ProfilePhotoEditor,
        hasPicture: @escaping (MediaKind) -> Bool,
        bannerNote: String? = nil
    ) -> some View {
        modifier(ProfilePhotoEditingModifier(editor: editor, hasPicture: hasPicture, bannerNote: bannerNote))
    }
}

private struct ProfilePhotoEditingModifier: ViewModifier {
    @Bindable var editor: ProfilePhotoEditor
    let hasPicture: (MediaKind) -> Bool
    let bannerNote: String?
    @Environment(\.colors) private var colors
    #if canImport(PhotosUI)
        @State private var item: PhotosPickerItem?
    #endif

    private var title: String {
        editor.kind == .banner ? "Profile banner" : "Profile photo"
    }

    private var cameraAvailable: Bool {
        #if canImport(UIKit)
            CameraPicker.isAvailable
        #else
            false
        #endif
    }

    func body(content: Content) -> some View {
        content
            .confirmationDialog(title, isPresented: $editor.isChoosingSource, titleVisibility: .visible) {
                Button("Choose from library") { editor.choose(.library) }
                    .accessibilityIdentifier("profile.photo.library")
                if cameraAvailable {
                    Button("Take photo") { editor.choose(.camera) }
                        .accessibilityIdentifier("profile.photo.camera")
                }
                if let kind = editor.kind, hasPicture(kind) {
                    Button(kind == .banner ? "Remove banner" : "Remove photo", role: .destructive) {
                        Task { await editor.removeCurrent() }
                    }
                    .accessibilityIdentifier("profile.photo.remove")
                }
                Button("Cancel", role: .cancel) { editor.cancelCrop() }
            } message: {
                if editor.kind == .banner, let bannerNote {
                    Text(bannerNote)
                }
            }
            .alert(
                "Couldn't use that picture",
                isPresented: Binding(
                    get: { editor.errorMessage != nil && !editor.isCropping },
                    set: {
                        if !$0 {
                            editor.clearError()
                        }
                    }
                )
            ) {
                Button("OK", role: .cancel) { editor.clearError() }
            } message: {
                Text(editor.errorMessage ?? "")
            }
        #if canImport(PhotosUI)
            .photosPicker(isPresented: $editor.isPickingFromLibrary, selection: $item, matching: .images, photoLibrary: .shared())
            .onChange(of: item) { _, picked in
                guard let picked else { return }
                item = nil
                Task {
                    if let data = try? await picked.loadTransferable(type: Data.self) {
                        receive(data)
                    } else {
                        editor.fail("That photo couldn't be loaded. If it's in iCloud, check your connection and try again.")
                    }
                }
            }
        #endif
        #if canImport(UIKit)
            .fullScreenCover(isPresented: $editor.isUsingCamera, onDismiss: { editor.cameraDidDismiss() }) {
                CameraPicker(
                    device: editor.kind == .banner ? .rear : .front,
                    // The photo is held until the camera has closed; the crop screen opens from onDismiss.
                    onCapture: { data in editor.captured(data) },
                    onCancel: { editor.cameraCancelled() }
                )
                .ignoresSafeArea()
        }
        .sheet(isPresented: $editor.isCropping, onDismiss: {
            if !editor.isBusy {
                editor.cancelCrop()
            }
        }) {
            if let image = editor.cropImage, let format = editor.format {
                NavigationStack {
                    VStack(spacing: 0) {
                        if let message = editor.errorMessage {
                            NoticeBanner(message, kind: .error).padding(.horizontal, Spacing.screenMargin)
                        }
                        PhotoCropView(
                            image: image,
                            aspect: format.aspect,
                            isRound: format.isRound,
                            windowWidth: format.isRound ? Size.cropWindowRound : Size.cropWindowBanner,
                            previewWidths: format.isRound ? Size.cropPreviewsRound : Size.cropPreviewsBanner,
                            useTitle: "Save",
                            identifierPrefix: "profile.crop",
                            isBusy: editor.isBusy,
                            onUse: { crop in Task { await editor.commit(crop) } },
                            onCancel: { editor.cancelCrop() }
                        )
                    }
                    .background(colors.background)
                    .navigationTitle(title)
                    .inlineTitle()
                }
                .interactiveDismissDisabled(editor.isBusy)
            }
        }
        #endif
    }

    private func receive(_ data: Data) {
        #if canImport(UIKit)
            editor.receive(data)
        #endif
    }
}
