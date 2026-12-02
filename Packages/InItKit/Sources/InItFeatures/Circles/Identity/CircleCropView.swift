#if canImport(UIKit)
    import InItCore
    import InItDesignSystem
    import SwiftUI
    import UIKit

    /// Reposition and zoom a photo inside a round window, with a live preview of the result.
    /// Dragging and pinching work as expected; the slider and buttons give the same control
    /// without gestures.
    struct CircleCropView: View {
        let image: UIImage
        let circleName: String
        let isBusy: Bool
        let onUse: (CircleCrop) -> Void
        let onCancel: () -> Void

        @State private var crop = CircleCrop.identity
        @GestureState private var drag: CGSize = .zero
        @GestureState private var pinch: CGFloat = 1
        @Environment(\.colors) private var colors

        private let window: CGFloat = 280

        private var live: CircleCrop {
            let zoom = min(max(crop.zoom * Double(pinch), 1), CircleCrop.maxZoom)
            let side = window
            let moved = CircleCrop(
                zoom: zoom,
                offsetX: crop.offsetX + Double(drag.width / side),
                offsetY: crop.offsetY + Double(drag.height / side)
            )
            return moved.clamped(imageWidth: Double(image.size.width), imageHeight: Double(image.size.height))
        }

        var body: some View {
            VStack(spacing: Spacing.lg) {
                Text("Drag to reposition. Pinch to zoom.")
                    .font(Typography.subheadline).foregroundStyle(colors.textSecondary)
                cropWindow
                HStack(spacing: Spacing.md) {
                    Image(systemName: "minus.magnifyingglass").foregroundStyle(colors.textTertiary)
                    Slider(value: Binding(get: { crop.zoom }, set: { setZoom($0) }), in: 1 ... CircleCrop.maxZoom)
                        .tint(colors.accentStrong)
                        .accessibilityLabel("Zoom")
                        .accessibilityIdentifier("circle.crop.zoom")
                    Image(systemName: "plus.magnifyingglass").foregroundStyle(colors.textTertiary)
                }
                .padding(.horizontal, Spacing.xl)
                preview
                Spacer(minLength: 0)
                HStack(spacing: Spacing.sm) {
                    Button("Cancel", action: onCancel).buttonStyle(.inIt(.secondary, fullWidth: true))
                        .accessibilityIdentifier("circle.crop.cancel")
                    Button {
                        onUse(live)
                    } label: {
                        HStack {
                            if isBusy {
                                ProgressView().tint(colors.textOnAccent)
                            }
                            Text("Use photo")
                        }
                    }
                    .buttonStyle(.inIt(.primary, fullWidth: true))
                    .disabled(isBusy)
                    .accessibilityIdentifier("circle.crop.use")
                }
                .padding(.horizontal, Spacing.screenMargin)
            }
            .padding(.top, Spacing.md)
            .padding(.bottom, Spacing.md)
            .background(colors.background)
        }

        private var cropWindow: some View {
            let side = window
            let c = live
            let short = min(image.size.width, image.size.height)
            let scale = side / short * CGFloat(c.zoom)
            return ZStack {
                Image(uiImage: image)
                    .resizable()
                    .frame(width: image.size.width * scale, height: image.size.height * scale)
                    .offset(x: CGFloat(c.offsetX) * side, y: CGFloat(c.offsetY) * side)
            }
            .frame(width: side, height: side)
            .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
            .overlay {
                // A dimmed surround with a round window shows exactly what will be kept.
                Canvas { context, size in
                    var path = Path(CGRect(origin: .zero, size: size))
                    path.addEllipse(in: CGRect(origin: .zero, size: size).insetBy(dx: 6, dy: 6))
                    context.fill(path, with: .color(.black.opacity(0.45)), style: FillStyle(eoFill: true))
                    context.stroke(
                        Path(ellipseIn: CGRect(origin: .zero, size: size).insetBy(dx: 6, dy: 6)),
                        with: .color(.white.opacity(0.9)),
                        lineWidth: 2
                    )
                }
                .allowsHitTesting(false)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture()
                    .updating($drag) { value, state, _ in state = value.translation }
                    .onEnded { value in
                        crop = CircleCrop(
                            zoom: crop.zoom,
                            offsetX: crop.offsetX + Double(value.translation.width / side),
                            offsetY: crop.offsetY + Double(value.translation.height / side)
                        ).clamped(imageWidth: Double(image.size.width), imageHeight: Double(image.size.height))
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
                setZoom(crop.zoom + (direction == .increment ? 0.25 : -0.25))
            }
            .accessibilityIdentifier("circle.crop.window")
        }

        private func setZoom(_ value: Double) {
            crop = CircleCrop(zoom: value, offsetX: crop.offsetX, offsetY: crop.offsetY)
                .clamped(imageWidth: Double(image.size.width), imageHeight: Double(image.size.height))
        }

        /// What the circle's picture will look like at list size.
        private var preview: some View {
            let c = live
            let short = min(image.size.width, image.size.height)
            return HStack(spacing: Spacing.lg) {
                ForEach([CGFloat(72), 44, 28], id: \.self) { side in
                    let scale = side / short * CGFloat(c.zoom)
                    Image(uiImage: image)
                        .resizable()
                        .frame(width: image.size.width * scale, height: image.size.height * scale)
                        .offset(x: CGFloat(c.offsetX) * side, y: CGFloat(c.offsetY) * side)
                        .frame(width: side, height: side)
                        .clipShape(Circle())
                        .overlay(Circle().strokeBorder(colors.border, lineWidth: Size.hairline))
                }
            }
            .accessibilityHidden(true)
        }
    }

    /// The system camera. Only offered where a camera exists.
    struct CameraPicker: UIViewControllerRepresentable {
        let onCapture: (Data) -> Void
        let onCancel: () -> Void

        static var isAvailable: Bool {
            UIImagePickerController.isSourceTypeAvailable(.camera)
        }

        func makeCoordinator() -> Coordinator {
            Coordinator(self)
        }

        func makeUIViewController(context: Context) -> UIImagePickerController {
            let picker = UIImagePickerController()
            picker.sourceType = .camera
            picker.cameraDevice = .front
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
                if let image = info[.originalImage] as? UIImage, let data = image.jpegData(compressionQuality: 0.95) {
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
