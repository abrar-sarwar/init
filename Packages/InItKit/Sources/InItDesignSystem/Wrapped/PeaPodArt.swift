import SwiftUI

/// A pea pod seen from the side: a pointed leaf-shaped husk. Drawn, never an asset.
struct PodHuskShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let midY = rect.midY
        path.move(to: CGPoint(x: rect.minX, y: midY + rect.height * 0.12))
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: midY - rect.height * 0.12),
            control: CGPoint(x: rect.midX, y: rect.minY - rect.height * 0.2)
        )
        path.addQuadCurve(
            to: CGPoint(x: rect.minX, y: midY + rect.height * 0.12),
            control: CGPoint(x: rect.midX, y: rect.maxY + rect.height * 0.2)
        )
        path.closeSubpath()
        return path
    }
}

/// An open pod with a row of peas in it. The building block of the Wrapped backdrops.
struct PeaPodArt: View {
    let peas: Int
    let husk: Color
    let pea: Color
    let width: CGFloat

    private var height: CGFloat {
        width * 0.3
    }

    var body: some View {
        ZStack {
            PodHuskShape().fill(husk)
            HStack(spacing: width * 0.025) {
                ForEach(0 ..< peas, id: \.self) { index in
                    Circle()
                        .fill(pea)
                        .overlay(alignment: .topLeading) {
                            Circle().fill(.white.opacity(0.28)).frame(width: width * 0.025, height: width * 0.025)
                                .padding(width * 0.015)
                        }
                        .frame(width: peaSize(index), height: peaSize(index))
                }
            }
        }
        .frame(width: width, height: height)
        .accessibilityHidden(true)
    }

    /// Peas swell toward the middle of the pod.
    private func peaSize(_ index: Int) -> CGFloat {
        let center = CGFloat(peas - 1) / 2
        let distance = abs(CGFloat(index) - center) / max(center, 1)
        return width * (0.17 - 0.05 * distance)
    }
}

/// Large, quiet pods behind a card's content: depth without competing with the figures.
struct PeaPodBackdrop: View {
    enum Arrangement {
        case cascade
        case corner
        case band
    }

    let arrangement: Arrangement
    let husk: Color
    let pea: Color
    /// A 360-point-wide card is 1 unit per point.
    let unit: CGFloat

    var body: some View {
        ZStack {
            switch arrangement {
            case .cascade:
                pod(peas: 5, width: 330, x: 120, y: -170, degrees: -18, opacity: 0.16)
                pod(peas: 4, width: 260, x: -150, y: 40, degrees: 14, opacity: 0.10)
                pod(peas: 5, width: 330, x: 90, y: 250, degrees: -10, opacity: 0.12)
            case .corner:
                pod(peas: 5, width: 320, x: 130, y: -150, degrees: -20, opacity: 0.16)
                pod(peas: 3, width: 220, x: -140, y: 190, degrees: 12, opacity: 0.10)
            case .band:
                pod(peas: 6, width: 400, x: 0, y: -120, degrees: -8, opacity: 0.14)
                pod(peas: 4, width: 280, x: -60, y: 190, degrees: 10, opacity: 0.10)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func pod(peas: Int, width: CGFloat, x: CGFloat, y: CGFloat, degrees: Double, opacity: Double) -> some View {
        PeaPodArt(peas: peas, husk: husk, pea: pea, width: width * unit)
            .rotationEffect(.degrees(degrees))
            .offset(x: x * unit, y: y * unit)
            .opacity(opacity)
    }
}
