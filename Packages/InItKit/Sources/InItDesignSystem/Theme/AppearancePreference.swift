import Foundation
import SwiftUI

/// Which appearance the app uses. Dark Matcha is the default for everyone (new installs and people
/// who never chose); light Matcha and "follow the device" are optional settings.
public enum AppearancePreference: String, CaseIterable, Sendable, Identifiable {
    case dark
    case light
    case system

    public static let storageKey = "appearancePreference"
    public static let `default`: AppearancePreference = .dark

    public var id: String {
        rawValue
    }

    public var title: String {
        switch self {
        case .dark: "Dark"
        case .light: "Light"
        case .system: "Match device"
        }
    }

    /// `nil` means "follow the device".
    public var colorScheme: ColorScheme? {
        switch self {
        case .dark: .dark
        case .light: .light
        case .system: nil
        }
    }

    /// The stored value, or the default when nothing valid is stored.
    public static func stored(in defaults: UserDefaults = .standard) -> AppearancePreference {
        defaults.string(forKey: storageKey).flatMap(AppearancePreference.init(rawValue:)) ?? .default
    }
}

public extension View {
    /// Applies the person's appearance choice (dark by default) to this view and everything it presents.
    func appearancePreference() -> some View {
        modifier(AppearancePreferenceModifier())
    }
}

private struct AppearancePreferenceModifier: ViewModifier {
    @AppStorage(AppearancePreference.storageKey) private var raw = AppearancePreference.default.rawValue

    func body(content: Content) -> some View {
        content.preferredColorScheme((AppearancePreference(rawValue: raw) ?? .default).colorScheme)
    }
}
