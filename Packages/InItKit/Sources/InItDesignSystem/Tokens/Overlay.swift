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

    /// The photo crop screen: the dimming outside the window that is kept, and the window's outline.
    public static var cropDim: Color {
        Color.black.opacity(0.45)
    }

    public static var cropOutline: Color {
        Color.white.opacity(0.9)
    }

    /// How much a step of the crop screen's zoom (the accessibility adjust action) changes the zoom.
    public static let cropZoomStep = 0.25
}
