import SwiftUI

/// A season of the year. The finale's year starts in the season it is on the day someone finishes
/// onboarding and comes round to it again at Day 365.
public enum Season: Int, CaseIterable, Sendable {
    case spring
    case summer
    case autumn
    case winter

    public var name: String {
        switch self {
        case .spring: "Spring"
        case .summer: "Summer"
        case .autumn: "Autumn"
        case .winter: "Winter"
        }
    }

    /// The season after this one.
    public var next: Season {
        Season(rawValue: (rawValue + 1) % 4) ?? .spring
    }

    /// The season on `date`: meteorological seasons (December to February is winter in the north),
    /// flipped south of the equator.
    public static func of(_ date: Date, calendar: Calendar = .current, southern: Bool = false) -> Season {
        let month = calendar.component(.month, from: date)
        let north: Season = switch month {
        case 3 ... 5: .spring
        case 6 ... 8: .summer
        case 9 ... 11: .autumn
        default: .winter
        }
        return southern ? Season(rawValue: (north.rawValue + 2) % 4) ?? north : north
    }

    /// Regions mostly or wholly south of the equator.
    static let southernRegions: Set<String> = [
        "AR", "AU", "BO", "BR", "BW", "CL", "FJ", "LS", "MG", "MU", "MZ", "NA", "NZ", "PE", "PG", "PY", "SZ", "UY", "ZA", "ZM", "ZW"
    ]

    /// The season right now where this person is. Read once, so it never changes mid-finale.
    public static let current: Season = {
        #if DEBUG
            if let arg = ProcessInfo.processInfo.arguments.first(where: { $0.hasPrefix("--ui-test-season=") }),
               let season = Season.allCases.first(where: { $0.name.lowercased() == arg.dropFirst("--ui-test-season=".count) }) {
                return season
            }
        #endif
        let region = Locale.current.region?.identifier ?? ""
        return of(Date(), southern: southernRegions.contains(region))
    }()

    /// The four seasons of a year starting with this one, then this one again.
    var year: [Season] {
        [self, next, next.next, next.next.next, self]
    }
}

/// How the world looks at a point in the year the finale passes through.
///
/// The year starts in the dark, cozy garden of the rest of onboarding, comes up in the season it is
/// today and passes through the other three back to it: spring in blossom, a bright summer, an autumn
/// of gold, and a snowy winter where the tree keeps its leaves and is dressed for the holidays. `progress` is 0 at Day 1 and 1 at Day 365;
/// the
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
    /// 0 = an ordinary tree, 1 = dressed for the holidays (lights, baubles, a star). Winter only.
    var festive: Double = 0

    private struct Key {
        let at: Double
        let look: YearLook
    }

    private static func make(
        _ top: UInt32, _ bottom: UInt32, _ far: UInt32, _ near: UInt32, _ ground: UInt32, _ deep: UInt32,
        tint: UInt32, mix: Double, bare: Double = 0, snow: Double = 0, light: Double, festive: Double = 0
    ) -> YearLook {
        YearLook(
            skyTop: RGB(top), skyBottom: RGB(bottom), hillFar: RGB(far), hillNear: RGB(near),
            ground: RGB(ground), groundDeep: RGB(deep), leafTint: RGB(tint), leafMix: mix,
            bare: bare, snow: snow, daylight: light, festive: festive
        )
    }

    /// The garden at night, as onboarding has been: where every year starts.
    private static let night = make(0x0A130F, 0x1F3D2A, 0x15291F, 0x1B3A28, 0x1F4A2D, 0x16331F, tint: 0x14301D, mix: 0.45, light: 0)

    /// Each season at its fullest.
    static func look(_ season: Season) -> YearLook {
        switch season {
        // A bright spring day, the tree in blossom.
        case .spring:
            make(0x57A6DB, 0xDDF1F2, 0xA6D6A0, 0x80C27A, 0x92CC6A, 0x76B452, tint: 0xFFB3D0, mix: 0.72, light: 1)
        // Deep summer.
        case .summer:
            make(0x3F95DB, 0xBFE6F5, 0x7FBF7A, 0x5FA85F, 0x72B650, 0x5A9C40, tint: 0x2F8F3A, mix: 0.25, light: 1)
        // Autumn dusk, gold and amber.
        case .autumn:
            make(0x6C6FA8, 0xF3B27A, 0xD2A15E, 0xBF8546, 0xB89045, 0x9A7436, tint: 0xE5772A, mix: 0.8, bare: 0.25, light: 0.75)
        // A snowy winter evening. The tree keeps its leaves, deep evergreen, and is dressed for the holidays.
        case .winter:
            make(
                0x1C2B4D, 0x7D93B8, 0xC9D6E6, 0xB7C7DA, 0xE8F0F7, 0xCFDCE9,
                tint: 0x245C3C, mix: 0.5, snow: 1, light: 0.4, festive: 1
            )
        }
    }

    /// Where each season of the year is at its fullest, after the night it starts from.
    static let seasonStops = [0.14, 0.355, 0.57, 0.785, 1.0]

    private static func keys(starting start: Season) -> [Key] {
        [Key(at: 0, look: night)] + zip(seasonStops, start.year).map { Key(at: $0, look: look($1)) }
    }

    /// The look at `progress` (0...1 through the year) of a year that starts in `start`.
    static func at(progress: Double, starting start: Season = .current) -> YearLook {
        let keys = keys(starting: start)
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
            bare: bare + (o.bare - bare) * t, snow: snow + (o.snow - snow) * t, daylight: daylight + (o.daylight - daylight) * t,
            festive: festive + (o.festive - festive) * t
        )
    }

    static let neutral = look(.spring)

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
