import SwiftUI

/// A single drawing pass when the size, theme or time of day changes.
/// Keep the skyline away from both the greeting and the trailing clock.
struct HomeLandscape: View {
    let hour: Int
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        let night = !(6 ..< 19).contains(hour)
        let sky = night ? Color.indigo : Color.blue
        let glow = night ? Color.cyan : (hour < 9 || hour >= 16 ? Color.orange : Color(red: 1, green: 0.7, blue: 0.48))
        let accent = Color.jarvisAccent
        Canvas { context, size in
            let w = size.width, h = size.height
            let bounds = CGRect(origin: .zero, size: size)
            let sun = CGPoint(x: w * 0.59, y: h * 0.38)
            let radius = h * 0.16
            context.fill(Path(bounds), with: .linearGradient(
                Gradient(colors: [sky.opacity(dark ? 0.38 : 0.26), accent.opacity(0.13), glow.opacity(0.18)]),
                startPoint: .zero, endPoint: CGPoint(x: 0, y: h)
            ))
            context.fill(Path(bounds), with: .radialGradient(
                Gradient(colors: [glow.opacity(0.72), glow.opacity(0)]),
                center: sun, startRadius: 0, endRadius: h * 1.28
            ))
            context.fill(
                Path(ellipseIn: CGRect(
                    x: sun.x - radius,
                    y: sun.y - radius,
                    width: radius * 2,
                    height: radius * 2
                )),
                with: .color(.white.opacity(0.93))
            )

            // Each ridge is sampled in normalized coordinates so that its
            // peaks and the valley around the sun stay aligned on resize.
            for layer in 0 ..< 5 {
                let depth = CGFloat(layer)
                var path = Path()
                path.move(to: CGPoint(x: 0, y: h))
                for step in 0 ... 640 {
                    let x = CGFloat(step) / 640
                    let valley = exp(-pow((x - 0.59) * 10, 2))
                    let phase = x * 27 + depth * 1.7
                    let contour = 0.10 * sin(phase) + 0.042 * cos(phase * 2.6)
                        + 0.015 * sin(phase * 7.1) + 0.006 * sin(phase * 23)
                    let y = 0.38 + depth * 0.125 + valley * 0.22 + contour * (1 - 0.56 * valley)
                    path.addLine(to: CGPoint(x: x * w, y: y * h))
                }
                path.addLine(to: CGPoint(x: w, y: h))
                path.closeSubpath()
                let ink = (layer.isMultiple(of: 2) ? sky : accent).mix(with: .indigo, by: 0.48)
                let base = dark ? Color.black : Color.white
                context.fill(path, with: .linearGradient(
                    Gradient(colors: [ink.mix(with: base, by: dark ? 0.34 : 0.18), base.opacity(0.54)]),
                    startPoint: CGPoint(x: 0, y: h * (0.16 + depth * 0.13)),
                    endPoint: CGPoint(x: 0, y: h * (0.70 + depth * 0.13))
                ))
            }
            if night {
                for i in 1 ... 32 {
                    let x = CGFloat(i * 47 % 89) / 89, y = CGFloat(i * 13 % 37) / 100
                    let side: CGFloat = i.isMultiple(of: 3) ? 2.2 : 1.2
                    context.fill(
                        Path(ellipseIn: CGRect(x: x * w, y: y * h, width: side, height: side)),
                        with: .color(.white.opacity(0.85))
                    )
                }
            } else {
                for (dx, dy, length) in [(0.0, 0.0, 6.0), (17, -9, 4), (30, -4, 3)] {
                    let x = w * 0.48 + dx, y = h * 0.22 + dy
                    var bird = Path()
                    bird.move(to: CGPoint(x: x - length, y: y - 2))
                    bird.addQuadCurve(to: CGPoint(x: x, y: y + 1), control: CGPoint(x: x - 1, y: y - 2))
                    bird.addQuadCurve(to: CGPoint(x: x + length, y: y - 2), control: CGPoint(x: x + 1, y: y - 2))
                    context.stroke(bird, with: .color(.primary.opacity(0.45)), lineWidth: 1)
                }
            }
        }
        .mask {
            LinearGradient(stops: [
                .init(color: .black.opacity(0.04), location: 0.18),
                .init(color: .black, location: 0.46),
                .init(color: .black, location: 0.70),
                .init(color: .black.opacity(0.08), location: 0.92)
            ], startPoint: .leading, endPoint: .trailing)
        }
        .background(accent.opacity(dark ? 0.11 : 0.055))
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
