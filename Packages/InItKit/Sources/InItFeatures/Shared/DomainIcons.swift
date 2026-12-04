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

extension MessageReactionChoice {
    /// The registered icon for this chat reaction. Stored under its emoji `key`; the icon is display only.
    var icon: InItIcon {
        switch self {
        case .love: .reactionHeart
        case .fire: .reactionFire
        case .clap: .reactionClap
        case .strong: .reactionStrong
        case .laugh: .reactionLaugh
        case .praise: .reactionPraise
        }
    }
}
