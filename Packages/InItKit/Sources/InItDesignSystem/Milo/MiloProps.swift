import SwiftUI

// Things Milo carries. Flat shapes in the same restrained palette as the onboarding garden, so a
// seed in his hands is the same seed that ends up in the soil.

/// A pea seed: a small warm-brown bean with a pale seam.
public struct MiloSeed: View {
    let s: CGFloat

    public init(s: CGFloat) {
        self.s = s
    }

    static let fill = Color(red: 0.62, green: 0.45, blue: 0.27)
    static let seam = Color(red: 0.86, green: 0.74, blue: 0.55)
    static let ink = Color(red: 0.36, green: 0.25, blue: 0.14)

    public var body: some View {
        Ellipse()
            .fill(Self.fill)
            .overlay(
                Capsule().fill(Self.seam).frame(width: s * 0.045, height: s * 0.012).rotationEffect(.degrees(-20))
                    .offset(x: s * 0.012, y: -s * 0.008)
            )
            .overlay(Ellipse().stroke(Self.ink, lineWidth: max(0.75, s * 0.012)))
            .frame(width: s * 0.13, height: s * 0.1)
            .rotationEffect(.degrees(-12))
    }
}

/// A small tin watering can, tipped by `pour` degrees, with a few drops when it is tipped far enough.
struct MiloWateringCan: View {
    let unit: CGFloat
    /// The can is drawn a little over life size so it reads at a glance.
    private var s: CGFloat {
        unit * 1.7
    }

    let pour: Double

    private static let tin = Color(red: 0.42, green: 0.58, blue: 0.66)
    private static let shade = Color(red: 0.30, green: 0.43, blue: 0.50)
    private static let water = Color(red: 0.55, green: 0.76, blue: 0.86)

    var body: some View {
        ZStack {
            // The spout, angled up and out to the right.
            Capsule().fill(Self.shade).frame(width: s * 0.2, height: s * 0.04)
                .rotationEffect(.degrees(-28)).offset(x: s * 0.13, y: -s * 0.03)
            Circle().fill(Self.shade).frame(width: s * 0.06).offset(x: s * 0.22, y: -s * 0.08)
            // The handle, a loop over the top.
            Circle().trim(from: 0.5, to: 1).stroke(Self.shade, style: StrokeStyle(lineWidth: s * 0.028, lineCap: .round))
                .frame(width: s * 0.13).offset(x: -s * 0.02, y: -s * 0.06)
            RoundedRectangle(cornerRadius: s * 0.03).fill(Self.tin).frame(width: s * 0.18, height: s * 0.15)
            Rectangle().fill(Self.shade.opacity(0.5)).frame(width: s * 0.18, height: s * 0.025).offset(y: -s * 0.045)
            if pour > 16 {
                ForEach(0 ..< 3, id: \.self) { drop in
                    Capsule().fill(Self.water).frame(width: s * 0.02, height: s * 0.05)
                        .offset(x: s * (0.28 + CGFloat(drop) * 0.02), y: s * (0.0 + CGFloat(drop) * 0.07))
                }
            }
        }
        .rotationEffect(.degrees(pour), anchor: .leading)
    }
}
