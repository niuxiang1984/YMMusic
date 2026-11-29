import SwiftUI

/// Animated aurora-style backdrop for the iOS home: soft color glows drift
/// slowly over the base background, with a pastel set for light mode and a
/// deep set for dark mode. Freezes when Reduce Motion is on.
struct FlowingLightBackground: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: reduceMotion)) { timeline in
            let t = reduceMotion ? 0 : timeline.date.timeIntervalSinceReferenceDate
            Canvas { context, size in
                context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(baseColor))
                for (index, glow) in glows.enumerated() {
                    let phase = Double(index) * 1.7
                    let x = size.width * (glow.x + 0.14 * sin(t * glow.speed + phase))
                    let y = size.height * (glow.y + 0.10 * cos(t * glow.speed * 0.8 + phase * 1.3))
                    let radius = max(size.width, size.height) * glow.radius
                    let rect = CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)
                    context.fill(
                        Path(ellipseIn: rect),
                        with: .radialGradient(
                            Gradient(colors: [glow.color.opacity(glow.opacity), glow.color.opacity(0)]),
                            center: CGPoint(x: x, y: y),
                            startRadius: 0,
                            endRadius: radius
                        )
                    )
                }
            }
        }
        .ignoresSafeArea()
    }

    private var baseColor: Color {
        colorScheme == .dark
            ? Color(red: 0.04, green: 0.05, blue: 0.09)
            : Color(red: 0.97, green: 0.97, blue: 0.99)
    }

    private struct Glow {
        let x: Double
        let y: Double
        let radius: Double
        let speed: Double
        let opacity: Double
        let color: Color
    }

    private var glows: [Glow] {
        if colorScheme == .dark {
            return [
                Glow(x: 0.18, y: 0.16, radius: 0.55, speed: 0.11, opacity: 0.34, color: Color(red: 0.16, green: 0.55, blue: 0.95)),
                Glow(x: 0.86, y: 0.28, radius: 0.50, speed: 0.09, opacity: 0.30, color: Color(red: 0.55, green: 0.30, blue: 0.95)),
                Glow(x: 0.55, y: 0.78, radius: 0.60, speed: 0.07, opacity: 0.26, color: Color(red: 0.95, green: 0.30, blue: 0.42)),
                Glow(x: 0.10, y: 0.88, radius: 0.45, speed: 0.13, opacity: 0.22, color: Color(red: 0.10, green: 0.80, blue: 0.70)),
            ]
        }
        return [
            Glow(x: 0.18, y: 0.14, radius: 0.55, speed: 0.11, opacity: 0.30, color: Color(red: 0.55, green: 0.75, blue: 1.00)),
            Glow(x: 0.88, y: 0.26, radius: 0.50, speed: 0.09, opacity: 0.26, color: Color(red: 0.85, green: 0.65, blue: 1.00)),
            Glow(x: 0.55, y: 0.80, radius: 0.60, speed: 0.07, opacity: 0.24, color: Color(red: 1.00, green: 0.65, blue: 0.70)),
            Glow(x: 0.08, y: 0.90, radius: 0.45, speed: 0.13, opacity: 0.20, color: Color(red: 0.55, green: 0.95, blue: 0.85)),
        ]
    }
}

/// Home backdrop: flowing light on iOS, the flat grouped color on macOS.
struct HomeBackground: View {
    let colorScheme: ColorScheme

    var body: some View {
        #if os(iOS)
        FlowingLightBackground()
        #else
        Theme.LikedMusic.background(colorScheme)
        #endif
    }
}
