import CoreGraphics

/// 4pt spacing scale. Use these instead of magic numbers.
public enum Spacing {
    public static let xxs: CGFloat = 2
    public static let xs: CGFloat = 4
    public static let sm: CGFloat = 8
    public static let md: CGFloat = 12
    public static let lg: CGFloat = 16
    public static let xl: CGFloat = 24
    public static let xxl: CGFloat = 32
    public static let xxxl: CGFloat = 48
    /// Standard horizontal screen margin.
    public static let screenMargin: CGFloat = 20
    /// Breathing room at the end of a scrolling screen. The floating tab bar itself is cleared by
    /// the shell's safe-area inset, so this is only the gap between the last item and the bar.
    public static let tabBarClearance: CGFloat = 28
}

public enum Radius {
    public static let sm: CGFloat = 10
    public static let md: CGFloat = 16
    public static let lg: CGFloat = 22
    public static let xl: CGFloat = 30
    public static let pill: CGFloat = 999
}

public enum Elevation {
    public static let cardShadowRadius: CGFloat = 14
    public static let cardShadowY: CGFloat = 6
    /// Floating chrome (the tab bar) sits a little higher than a card.
    public static let floatingShadowRadius: CGFloat = 18
    public static let floatingShadowY: CGFloat = 8
}

/// Sizes that recur across screens. Touch targets never go below `minimumTouchTarget`.
public enum Size {
    public static let minimumTouchTarget: CGFloat = 44
    public static let hairline: CGFloat = 1
    public static let progressBarHeight: CGFloat = 8
    public static let iconBadge: CGFloat = 44
    public static let tabBarHeight: CGFloat = 64
    /// A person's banner across the top of their profile, and the picture that overlaps its lower edge.
    public static let profileBanner: CGFloat = 140
    public static let profileAvatar: CGFloat = 84
    /// Milo at the sizes he most often appears.
    public static let miloHero: CGFloat = 168
    public static let miloStage: CGFloat = 120
    public static let miloCompanion: CGFloat = 84
    public static let miloRow: CGFloat = 40
    public static let miloInline: CGFloat = 26
    /// A pod on a detail screen never grows past this, however wide the screen.
    public static let podMaximum: CGFloat = 360
    /// A pod that shares a section with other content (a challenge's participants).
    public static let podCompact: CGFloat = 280
    /// The narrowest a pod is drawn before it would stop reading as one.
    public static let podMinimum: CGFloat = 160
    /// The focus timer's ring, wide enough to hold Milo and the clock.
    public static let timerRing: CGFloat = 268
    /// The "has something new" dot on a wardrobe category.
    public static let newDot: CGFloat = 9
    /// A selected tile's outline, and the two weights of a profile ring swatch.
    public static let selectionStroke: CGFloat = 2
    public static let ringStroke: CGFloat = 3
    public static let ringStrokeHeavy: CGFloat = 5
    /// A wardrobe swatch cell and the banner drawn inside it.
    public static let swatchWidth: CGFloat = 56
    public static let swatchHeight: CGFloat = 48
    public static let bannerSwatchHeight: CGFloat = 36
    /// A body-colour swatch (Milo's own shape) and the frame an item preview sits in.
    public static let bodySwatchWidth: CGFloat = 40
    public static let bodySwatchHeight: CGFloat = 37
    public static let itemPreview: CGFloat = 66
    /// A badge with its title underneath, in the achievements strip.
    public static let achievementTile: CGFloat = 84
    /// The stage a celebrating badge is drawn on.
    public static let celebrationStage: CGFloat = 160
    /// The guided tour: Milo beside his bubble, the widest the bubble gets, the room kept around the spotlight, the
    /// pencil's window in the navigation bar and the progress segments.
    public static let miloTour: CGFloat = 64
    public static let tourBubbleMaximumWidth: CGFloat = 320
    public static let tourSpotlightPadding: CGFloat = 8
    public static let tourPencilWidth: CGFloat = 56
    public static let tourPencilInset: CGFloat = 8
    public static let tourSegment: CGFloat = 10
    public static let tourSegmentActive: CGFloat = 22
    public static let tourSegmentHeight: CGFloat = 5
    /// What the guide group is assumed to measure until it has been measured (Milo plus a two-line bubble).
    public static let tourGuideEstimate: CGFloat = 150
    /// The photo crop screen: the window's width for a round picture and for a banner, how far the window's outline
    /// sits inside it, and the widths of the small previews underneath (round: profile, list, inline sizes).
    public static let cropWindowRound: CGFloat = 280
    public static let cropWindowBanner: CGFloat = 320
    public static let cropWindowInset: CGFloat = 6
    public static let cropPreviewsRound: [CGFloat] = [72, 44, 28]
    public static let cropPreviewsBanner: [CGFloat] = [200]
}
