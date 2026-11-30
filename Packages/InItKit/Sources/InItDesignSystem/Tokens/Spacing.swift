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
    /// Bottom padding so the last content clears the floating tab bar.
    public static let tabBarClearance: CGFloat = 104
}

public enum Radius {
    public static let sm: CGFloat = 10
    public static let md: CGFloat = 16
    public static let lg: CGFloat = 22
    public static let xl: CGFloat = 28
    public static let pill: CGFloat = 999
}

public enum Elevation {
    public static let cardShadowRadius: CGFloat = 14
    public static let cardShadowY: CGFloat = 6
}
