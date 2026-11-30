import Foundation

/// A named pair of palettes. Future user-customisable themes are just more `Theme` values.
public struct Theme: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public var name: String
    public var light: Palette
    public var dark: Palette

    public init(id: String, name: String, light: Palette, dark: Palette) {
        self.id = id
        self.name = name
        self.light = light
        self.dark = dark
    }

    public func palette(isDark: Bool) -> Palette {
        isDark ? dark : light
    }

    /// The provisional default. Branding is not final.
    public static let matcha = Theme(id: "matcha", name: "Matcha", light: .matchaLight, dark: .matchaDark)

    /// Registry of built-in themes, keyed by `UserProfile.themeID`.
    public static let builtIn: [Theme] = [.matcha, .lavender, .sunset, .ocean]

    public static func builtIn(id: String?) -> Theme {
        builtIn.first { $0.id == id } ?? .matcha
    }
}
