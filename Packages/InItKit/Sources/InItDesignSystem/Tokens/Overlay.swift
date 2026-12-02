import SwiftUI

/// Colours for things drawn over the app's own screens, like the guided tour's dimming and the ring around the control it
/// explains. They sit over any theme and any screen, so they are the same in every theme (and in dark mode): not part of
/// a palette, but named here so feature code never writes a literal colour.
public enum Overlay {
    /// The dimming over the whole screen.
    public static let scrimOpacity = 0.58
    public static var scrim: Color {
        Color.black.opacity(scrimOpacity)
    }

    /// The dark pill behind the tour's pause, progress and Skip row, so it stays readable over any screen.
    public static var controlsBand: Color {
        Color.black.opacity(0.35)
    }

    /// The ring around the control being explained, and the pause button's disc.
    public static var highlight: Color {
        Color.white.opacity(0.9)
    }

    /// Text and icons drawn straight on the scrim.
    public static var onScrim: Color {
        Color.white
    }

    /// Progress segments on the scrim: reached and still to come.
    public static var segmentReached: Color {
        Color.white.opacity(0.95)
    }

    public static var segmentAhead: Color {
        Color.white.opacity(0.35)
    }
}
