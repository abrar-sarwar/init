import SwiftUI

/// The colours of a circle's pod. Chosen by the circle's admins; never changes what the Milos
/// inside it wear. Ids are stable because they are stored on the circle.
public struct PodStyle: Sendable, Hashable, Identifiable {
    public let id: String
    public let name: String
    /// The outside of the shell, facing the viewer.
    public let front: ColorValue
    /// The inside of the shell behind the Milos. Dark, so every body colour reads against it.
    public let back: ColorValue
    /// A lighter line along the lip.
    public let sheen: ColorValue
    public let stem: ColorValue

    public static let garden = PodStyle(
        id: "garden", name: "Garden",
        front: ColorValue(hex: 0x70B65B), back: ColorValue(hex: 0x285C35), sheen: ColorValue(hex: 0xA5D68B), stem: ColorValue(hex: 0x19452A)
    )
    public static let plum = PodStyle(
        id: "plum", name: "Plum",
        front: ColorValue(hex: 0x9A84D6), back: ColorValue(hex: 0x3A2B6E), sheen: ColorValue(hex: 0xC4B5EA), stem: ColorValue(hex: 0x2E2259)
    )
    public static let sky = PodStyle(
        id: "sky", name: "Sky",
        front: ColorValue(hex: 0x6FB6D0), back: ColorValue(hex: 0x154553), sheen: ColorValue(hex: 0xABD8E7), stem: ColorValue(hex: 0x0F3541)
    )
    public static let sunset = PodStyle(
        id: "sunset", name: "Sunset",
        front: ColorValue(hex: 0xEF9A76), back: ColorValue(hex: 0x743119), sheen: ColorValue(hex: 0xF8C7AF), stem: ColorValue(hex: 0x5E2712)
    )
    public static let butter = PodStyle(
        id: "butter", name: "Butter",
        front: ColorValue(hex: 0xE9CC62), back: ColorValue(hex: 0x6E4E00), sheen: ColorValue(hex: 0xF6E5A1), stem: ColorValue(hex: 0x4F3800)
    )
    public static let berry = PodStyle(
        id: "berry", name: "Berry",
        front: ColorValue(hex: 0xE58FB0), back: ColorValue(hex: 0x7E2F52), sheen: ColorValue(hex: 0xF5C3D5), stem: ColorValue(hex: 0x5F2140)
    )
    public static let charcoal = PodStyle(
        id: "charcoal", name: "Charcoal",
        front: ColorValue(hex: 0x566152), back: ColorValue(hex: 0x222622), sheen: ColorValue(hex: 0x8A9285), stem: ColorValue(hex: 0x141714)
    )

    public static let all: [PodStyle] = [.garden, .plum, .sky, .sunset, .butter, .berry, .charcoal]

    /// The pod a circle shows. An explicit choice wins; otherwise the pod follows the circle's theme.
    /// Unknown ids fall back rather than fail, so an older build can open a newer circle.
    public static func resolve(id: String?, themeID: String? = nil) -> PodStyle {
        if let id, let style = all.first(where: { $0.id == id }) {
            return style
        }
        switch themeID {
        case "lavender": return .plum
        case "ocean": return .sky
        case "sunset": return .sunset
        default: return .garden
        }
    }
}

/// One Milo in a pod: only what is needed to draw it and name it. Built by the feature layer from
/// data the viewer is allowed to see.
public struct PodMember: Identifiable, Sendable, Hashable {
    public let id: String
    public var name: String
    public var style: MiloStyle
    public var isViewer: Bool
    public var state: MiloAnimationState

    public init(id: String, name: String, style: MiloStyle = .classic, isViewer: Bool = false, state: MiloAnimationState = .happy) {
        self.id = id
        self.name = name
        self.style = style
        self.isViewer = isViewer
        self.state = state
    }

    /// A stable number for de-synchronising this Milo's idle motion from its neighbours'.
    var seed: Int {
        id.utf8.reduce(7) { ($0 &* 31 &+ Int($1)) % 9973 }
    }
}

/// What the whole pod is doing right now.
public enum PodMood: Sendable, Hashable {
    /// Everyone at rest.
    case calm
    /// A shared milestone: every visible Milo celebrates.
    case celebrating
    /// One member has something to celebrate (a check-in, an achievement); only their Milo reacts.
    case cheering(memberID: String)
    /// A member just arrived; their Milo waves.
    case welcoming(memberID: String)
}
