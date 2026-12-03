import SwiftUI

/// How the world looks at a point in the year the finale passes through.
///
/// The year starts in the dark, cozy garden of the rest of onboarding, comes up as a spring dawn,
/// passes through a bright summer, an autumn of gold, a snowy winter and a thaw, and ends in a
/// golden-hour spring with the tree in blossom. `progress` is 0 at Day 1 and 1 at Day 365; the
/// colours between the keyframes are blended, so there is never a cut between seasons.
struct YearLook: Equatable {
    struct RGB: Equatable {
        var r: Double, g: Double, b: Double

        init(_ hex: UInt32) {
            r = Double((hex >> 16) & 0xFF) / 255
            g = Double((hex >> 8) & 0xFF) / 255
            b = Double(hex & 0xFF) / 255
        }

        init(r: Double, g: Double, b: Double) {
            self.r = r
            self.g = g
            self.b = b
        }

        func mixed(_ other: RGB, _ t: Double) -> RGB {
            RGB(r: r + (other.r - r) * t, g: g + (other.g - g) * t, b: b + (other.b - b) * t)
        }

        func color(_ opacity: Double = 1) -> Color {
            Color(red: r, green: g, blue: b).opacity(opacity)
        }
    }

    var skyTop: RGB, skyBottom: RGB
    var hillFar: RGB, hillNear: RGB
    var ground: RGB, groundDeep: RGB
    /// The colour the foliage drifts toward, and how far: autumn orange, summer depth, blossom pink.
    var leafTint: RGB
    var leafMix: Double
    /// 0 = full canopy, 1 = bare branches.
    var bare: Double
    /// 0 = no snow, 1 = snow on the ground and the boughs.
    var snow: Double
    /// 0 = night (moon, dim cloud), 1 = full day.
    var daylight: Double

    private struct Key {
        let at: Double
        let look: YearLook
    }

    private static func make(
        _ top: UInt32, _ bottom: UInt32, _ far: UInt32, _ near: UInt32, _ ground: UInt32, _ deep: UInt32,
        tint: UInt32, mix: Double, bare: Double = 0, snow: Double = 0, light: Double
    ) -> YearLook {
        YearLook(
            skyTop: RGB(top), skyBottom: RGB(bottom), hillFar: RGB(far), hillNear: RGB(near),
            ground: RGB(ground), groundDeep: RGB(deep), leafTint: RGB(tint), leafMix: mix,
            bare: bare, snow: snow, daylight: light
        )
    }

    private static let keys: [Key] = [
        // The garden at night, as onboarding has been.
        Key(at: 0.0, look: make(0x0A130F, 0x1F3D2A, 0x15291F, 0x1B3A28, 0x1F4A2D, 0x16331F, tint: 0x14301D, mix: 0.45, light: 0)),
        // Early spring dawn.
        Key(at: 0.13, look: make(0x5F8FA0, 0xF4D9A8, 0x8DBF8A, 0x6FAF6C, 0x8CC465, 0x6FA84F, tint: 0xFFE9B0, mix: 0.12, light: 0.7)),
        // A bright spring day.
        Key(at: 0.28, look: make(0x57A6DB, 0xDDF1F2, 0xA6D6A0, 0x80C27A, 0x92CC6A, 0x76B452, tint: 0xFFFFFF, mix: 0, light: 1)),
        // Deep summer.
        Key(at: 0.46, look: make(0x3F95DB, 0xBFE6F5, 0x7FBF7A, 0x5FA85F, 0x72B650, 0x5A9C40, tint: 0x2F8F3A, mix: 0.25, light: 1)),
        // Autumn dusk, gold and amber.
        Key(
            at: 0.63,
            look: make(0x6C6FA8, 0xF3B27A, 0xD2A15E, 0xBF8546, 0xB89045, 0x9A7436, tint: 0xE5772A, mix: 0.8, bare: 0.25, light: 0.75)
        ),
        // Winter: cold air, snow, bare boughs.
        Key(
            at: 0.78,
            look: make(
                0x2D3F5F,
                0xA9BED3,
                0xD6E2EE,
                0xC4D4E4,
                0xEAF2F8,
                0xD3E0EC,
                tint: 0xBFD0C0,
                mix: 0.5,
                bare: 0.9,
                snow: 1,
                light: 0.55
            )
        ),
        // The thaw, blossom just opening.
        Key(
            at: 0.9,
            look: make(
                0x8FA7C9,
                0xF6D7C0,
                0xA9C79A,
                0x8DBA7F,
                0xA9CC76,
                0x8FB65B,
                tint: 0xFFB3D0,
                mix: 0.75,
                bare: 0.3,
                snow: 0.15,
                light: 0.85
            )
        ),
        // Golden hour in spring, the tree in blossom.
        Key(at: 1.0, look: make(0xF2A18D, 0xFFE3A3, 0xB5C88A, 0x9DBB74, 0xA5C968, 0x8AB454, tint: 0xFFB3D0, mix: 0.88, light: 0.95)),
    ]

    /// The look at `progress` (0...1 through the year).
    static func at(progress: Double) -> YearLook {
        let p = min(1, max(0, progress))
        guard let upperIndex = keys.firstIndex(where: { $0.at >= p }) else { return keys[keys.count - 1].look }
        if upperIndex == 0 {
            return keys[0].look
        }
        let a = keys[upperIndex - 1], b = keys[upperIndex]
        let t = (p - a.at) / max(0.0001, b.at - a.at)
        // Smooth, so the change eases in and out of each season.
        let e = t * t * (3 - 2 * t)
        return a.look.blended(with: b.look, e)
    }

    func blended(with o: YearLook, _ t: Double) -> YearLook {
        YearLook(
            skyTop: skyTop.mixed(o.skyTop, t), skyBottom: skyBottom.mixed(o.skyBottom, t),
            hillFar: hillFar.mixed(o.hillFar, t), hillNear: hillNear.mixed(o.hillNear, t),
            ground: ground.mixed(o.ground, t), groundDeep: groundDeep.mixed(o.groundDeep, t),
            leafTint: leafTint.mixed(o.leafTint, t), leafMix: leafMix + (o.leafMix - leafMix) * t,
            bare: bare + (o.bare - bare) * t, snow: snow + (o.snow - snow) * t, daylight: daylight + (o.daylight - daylight) * t
        )
    }

    static let neutral = at(progress: 0.28)

    /// How much the tree is in flower: the thaw and the last spring. Read from the season's pink tint.
    var blossom: Double {
        let pink = RGB(0xFFB3D0)
        let distance = abs(leafTint.r - pink.r) + abs(leafTint.g - pink.g) + abs(leafTint.b - pink.b)
        return max(0, min(1, 1 - distance / 0.3)) * min(1, leafMix / 0.6)
    }

    private static let leafHex: [UInt32] = [0x7DB24A, 0x5E9A3F, 0x95C062, 0x6AA24E]

    /// A foliage colour for a tone index, drifted toward this season's tint.
    func leaf(_ index: Int, opacity: Double = 1) -> Color {
        RGB(Self.leafHex[abs(index) % 4]).mixed(leafTint, leafMix).color(opacity)
    }

    /// A canopy fill with volume: lit at the top left, deeper underneath.
    func canopy(_ index: Int, center: CGPoint, radius: CGFloat, opacity: Double) -> GraphicsContext.Shading {
        let base = RGB(Self.leafHex[abs(index) % 4]).mixed(leafTint, leafMix)
        return .radialGradient(
            Gradient(colors: [
                base.mixed(RGB(0xFFFFFF), 0.22).color(opacity),
                base.color(opacity),
                base.mixed(RGB(0x000000), 0.28).color(opacity)
            ]),
            center: CGPoint(x: center.x - radius * 0.35, y: center.y - radius * 0.4),
            startRadius: 0,
            endRadius: radius * 1.5
        )
    }

    /// Whether a leaf with this index has fallen (bare winter branches). Stable per leaf.
    func hasFallen(_ index: Int) -> Bool {
        guard bare > 0 else { return false }
        let h = abs(index &* 2_654_435_761 >> 7) % 1000
        return Double(h) / 1000 < bare
    }
}
