#if canImport(UIKit)
    import InItCore
    import InItDesignSystem
    import SwiftUI
    import UIKit

    /// Reposition and zoom a photo inside a window of the picture's shape (round for avatars, wide for banners),
    /// with a live preview of the result. Dragging and pinching work as expected; the slider gives the same control
    /// without gestures. Used for circle pictures and for a person's own photo and banner.
    struct PhotoCropView: View {
        let image: UIImage
        let aspect: Double
        let isRound: Bool
        /// Window width in points. The height follows from `aspect`.
        let windowWidth: CGFloat
        /// Widths of the small previews under the window (each drawn at the picture's shape).
        let previewWidths: [CGFloat]
        let useTitle: String
        /// Accessibility identifier prefix: `<prefix>.zoom`, `.window`, `.use`, `.cancel`.
        let identifierPrefix: String
        let isBusy: Bool
        let onUse: (PhotoCrop) -> Void
        let onCancel: () -> Void

        @State private var crop: PhotoCrop
        @GestureState private var drag: CGSize = .zero
        @GestureState private var pinch: CGFloat = 1
        @Environment(\.colors) private var colors

        init(
            image: UIImage,
            aspect: Double,
            isRound: Bool,
            windowWidth: CGFloat,
            previewWidths: [CGFloat],
            useTitle: String,
            identifierPrefix: String,
            isBusy: Bool,
            onUse: @escaping (PhotoCrop) -> Void,
            onCancel: @escaping () -> Void
        ) {
            self.image = image
            self.aspect = aspect
            self.isRound = isRound
            self.windowWidth = windowWidth
            self.previewWidths = previewWidths
            self.useTitle = useTitle
            self.identifierPrefix = identifierPrefix
            self.isBusy = isBusy
            self.onUse = onUse
            self.onCancel = onCancel
            _crop = State(initialValue: PhotoCrop(aspect: aspect))
        }

        private var windowSize: CGSize {
            CGSize(width: windowWidth, height: windowWidth / CGFloat(aspect))
        }

        private var imageWidth: Double {
            Double(image.size.width)
        }

        private var imageHeight: Double {
            Double(image.size.height)
        }

        private var live: PhotoCrop {
            let zoomed = PhotoCrop(aspect: aspect, zoom: crop.zoom * Double(pinch), offsetX: crop.offsetX, offsetY: crop.offsetY)
            return zoomed.moved(
                byX: Double(drag.width / windowSize.width),
                y: Double(drag.height / windowSize.height),
                imageWidth: imageWidth,
                imageHeight: imageHeight
            )
        }

        var body: some View {
            VStack(spacing: Spacing.lg) {
                Text("Drag to reposition. Pinch to zoom.")
                    .font(Typography.subheadline).foregroundStyle(colors.textSecondary)
                cropWindow
                HStack(spacing: Spacing.md) {
                    Image(systemName: "minus.magnifyingglass").foregroundStyle(colors.textTertiary)
                    Slider(value: Binding(get: { crop.zoom }, set: { setZoom($0) }), in: 1 ... PhotoCrop.maxZoom)
                        .tint(colors.accentStrong)
                        .accessibilityLabel("Zoom")
                        .accessibilityIdentifier("\(identifierPrefix).zoom")
                    Image(systemName: "plus.magnifyingglass").foregroundStyle(colors.textTertiary)
                }
                .padding(.horizontal, Spacing.xl)
                preview
                Spacer(minLength: 0)
                HStack(spacing: Spacing.sm) {
                    Button("Cancel", action: onCancel).buttonStyle(.inIt(.secondary, fullWidth: true))
                        .accessibilityIdentifier("\(identifierPrefix).cancel")
                    Button {
                        onUse(live)
                    } label: {
                        HStack {
                            if isBusy {
                                ProgressView().tint(colors.textOnAccent)
                            }
                            Text(useTitle)
                        }
                    }
                    .buttonStyle(.inIt(.primary, fullWidth: true))
                    .disabled(isBusy)
                    .accessibilityIdentifier("\(identifierPrefix).use")
                }
                .padding(.horizontal, Spacing.screenMargin)
            }
            .padding(.top, Spacing.md)
            .padding(.bottom, Spacing.md)
            .background(colors.background)
        }

        /// The photo placed so that `c`'s window fills a frame of `size`.
        private func placed(_ c: PhotoCrop, in size: CGSize) -> some View {
            let window = c.windowSize(imageWidth: imageWidth, imageHeight: imageHeight)
            let scale = window.width > 0 ? size.width / CGFloat(window.width) : 1
            return Image(uiImage: image)
                .resizable()
                .frame(width: image.size.width * scale, height: image.size.height * scale)
                .offset(x: CGFloat(c.offsetX) * size.width, y: CGFloat(c.offsetY) * size.height)
                .frame(width: size.width, height: size.height)
        }

        private var cropWindow: some View {
            let size = windowSize
            return placed(live, in: size)
                .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
                .overlay {
                    // A dimmed surround with a window of the picture's shape shows exactly what will be kept.
                    Canvas { context, canvasSize in
                        let inner = CGRect(origin: .zero, size: canvasSize).insetBy(dx: Size.cropWindowInset, dy: Size.cropWindowInset)
                        let window = isRound
                            ? Path(ellipseIn: inner)
                            : Path(roundedRect: inner, cornerRadius: Radius.md, style: .continuous)
                        var path = Path(CGRect(origin: .zero, size: canvasSize))
                        path.addPath(window)
                        context.fill(path, with: .color(Overlay.cropDim), style: FillStyle(eoFill: true))
                        context.stroke(window, with: .color(Overlay.cropOutline), lineWidth: Size.selectionStroke)
                    }
                    .allowsHitTesting(false)
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture()
                        .updating($drag) { value, state, _ in state = value.translation }
                        .onEnded { value in
                            crop = crop.moved(
                                byX: Double(value.translation.width / size.width),
                                y: Double(value.translation.height / size.height),
                                imageWidth: imageWidth,
                                imageHeight: imageHeight
                            )
                        }
                )
                .simultaneousGesture(
                    MagnifyGesture()
                        .updating($pinch) { value, state, _ in state = value.magnification }
                        .onEnded { value in setZoom(crop.zoom * Double(value.magnification)) }
                )
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Photo crop area")
                .accessibilityHint("Use the zoom slider to resize. Drag to reposition.")
                .accessibilityAdjustableAction { direction in
                    setZoom(crop.zoom + (direction == .increment ? Overlay.cropZoomStep : -Overlay.cropZoomStep))
                }
                .accessibilityIdentifier("\(identifierPrefix).window")
        }

        private func setZoom(_ value: Double) {
            crop = crop.zoomed(to: value, imageWidth: imageWidth, imageHeight: imageHeight)
        }

        /// What the picture will look like where it is shown.
        private var preview: some View {
            let c = live
            return HStack(spacing: Spacing.lg) {
                ForEach(previewWidths, id: \.self) { width in
                    let size = CGSize(width: width, height: width / CGFloat(aspect))
                    if isRound {
                        placed(c, in: size)
                            .clipShape(Circle())
                            .overlay(Circle().strokeBorder(colors.border, lineWidth: Size.hairline))
                    } else {
                        placed(c, in: size)
                            .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                                .strokeBorder(colors.border, lineWidth: Size.hairline))
                    }
                }
            }
            .accessibilityHidden(true)
        }
    }

    /// The system camera. Only offered where a camera exists.
    struct CameraPicker: UIViewControllerRepresentable {
        var device: UIImagePickerController.CameraDevice = .front
        let onCapture: (Data) -> Void
        let onCancel: () -> Void

        static var isAvailable: Bool {
            UIImagePickerController.isSourceTypeAvailable(.camera)
        }

        /// The captured photo is re-encoded nearly losslessly; the crop pipeline compresses it afterwards.
        static let captureQuality: CGFloat = 0.95

        func makeCoordinator() -> Coordinator {
            Coordinator(self)
        }

        func makeUIViewController(context: Context) -> UIImagePickerController {
            let picker = UIImagePickerController()
            picker.sourceType = .camera
            if UIImagePickerController.isCameraDeviceAvailable(device) {
                picker.cameraDevice = device
            }
            picker.delegate = context.coordinator
            return picker
        }

        func updateUIViewController(_: UIImagePickerController, context _: Context) {}

        final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
            let parent: CameraPicker
            init(_ parent: CameraPicker) {
                self.parent = parent
            }

            func imagePickerController(
                _: UIImagePickerController,
                didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
            ) {
                if let image = info[.originalImage] as? UIImage,
                   let data = image.jpegData(compressionQuality: CameraPicker.captureQuality) {
                    parent.onCapture(data)
                } else {
                    parent.onCancel()
                }
            }

            func imagePickerControllerDidCancel(_: UIImagePickerController) {
                parent.onCancel()
            }
        }
    }
#endif
