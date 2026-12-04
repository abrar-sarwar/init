#if canImport(UIKit)
    import InItCore
    import InItDesignSystem
    import SwiftUI
    import UIKit

    /// Reposition and zoom a photo inside a round window, with a live preview of the result.
    /// The square case of `PhotoCropView`; the camera is `CameraPicker` beside it.
    struct CircleCropView: View {
        let image: UIImage
        let circleName: String
        let isBusy: Bool
        let onUse: (CircleCrop) -> Void
        let onCancel: () -> Void

        var body: some View {
            PhotoCropView(
                image: image,
                aspect: 1,
                isRound: true,
                windowWidth: Size.cropWindowRound,
                previewWidths: Size.cropPreviewsRound,
                useTitle: "Use photo",
                identifierPrefix: "circle.crop",
                isBusy: isBusy,
                onUse: { onUse(CircleCrop($0)) },
                onCancel: onCancel
            )
        }
    }
#endif
