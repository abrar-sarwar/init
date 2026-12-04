import InItCore
import InItDesignSystem

// Where a domain type has no `symbolName` of its own in `InItCore`, its icon is chosen here, from
// the registry, and nowhere else.

extension ReactionKind {
    /// The registered icon for this reaction. Stored and sent by `rawValue`; the icon is display only.
    var icon: InItIcon {
        switch self {
        case .cheer: .reactionCheer
        case .heart: .reactionHeart
        case .fire: .reactionFire
        case .clap: .reactionClap
        case .strong: .reactionStrong
        }
    }
}
