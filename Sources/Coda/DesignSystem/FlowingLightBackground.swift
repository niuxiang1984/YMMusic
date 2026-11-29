import SwiftUI

/// Animated aurora-style backdrop for the iOS home: soft color glows drift
/// across the base background, with a pastel set for light mode and a deep
/// set for dark mode. Driven by TimelineView so the motion runs every frame
/// regardless of view lifecycle; freezes when Reduce Motion is on.
struct FlowingLightBackground: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: reduceMotion)) { context in
            let t = reduceMotion ? 0 : context.date.timeIntervalSinceReferenceDate
            GeometryReader { geo in
                ZStack {
                    baseColor
                    ForEach(Array(glows.enumerated()), id: \.offset) { _, glow in
                        Circle()
                            .fill(glow.color.opacity(glow.opacity))
                            .frame(width: geo.size.width * glow.diameter,
                                   height: geo.size.width * glow.diameter)
                            .blur(radius: 55)
                            .position(
                                x: geo.size.width * (glow.x + sin(t * glow.speed + glow.phase) * glow.swing),
                                y: geo.size.height * (glow.y + cos(t * glow.speed * 0.8 + glow.phase) * glow.swing * 0.7)
                            )
                    }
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
        let diameter: Double
        let swing: Double
        let speed: Double
        let phase: Double
        let opacity: Double
        let color: Color
    }

    private var glows: [Glow] {
        if colorScheme == .dark {
            return [
                Glow(x: 0.20, y: 0.16, diameter: 0.95, swing: 0.26, speed: 0.35, phase: 0.0, opacity: 0.50, color: Color(red: 0.16, green: 0.55, blue: 0.95)),
                Glow(x: 0.85, y: 0.30, diameter: 0.85, swing: 0.24, speed: 0.28, phase: 1.7, opacity: 0.46, color: Color(red: 0.55, green: 0.30, blue: 0.95)),
                Glow(x: 0.55, y: 0.78, diameter: 1.05, swing: 0.28, speed: 0.22, phase: 3.1, opacity: 0.42, color: Color(red: 0.95, green: 0.30, blue: 0.42)),
                Glow(x: 0.12, y: 0.88, diameter: 0.75, swing: 0.22, speed: 0.40, phase: 4.4, opacity: 0.38, color: Color(red: 0.10, green: 0.80, blue: 0.70)),
            ]
        }
        return [
            Glow(x: 0.20, y: 0.14, diameter: 0.95, swing: 0.26, speed: 0.35, phase: 0.0, opacity: 0.48, color: Color(red: 0.55, green: 0.75, blue: 1.00)),
            Glow(x: 0.88, y: 0.26, diameter: 0.85, swing: 0.24, speed: 0.28, phase: 1.7, opacity: 0.44, color: Color(red: 0.85, green: 0.65, blue: 1.00)),
            Glow(x: 0.55, y: 0.80, diameter: 1.05, swing: 0.28, speed: 0.22, phase: 3.1, opacity: 0.42, color: Color(red: 1.00, green: 0.65, blue: 0.70)),
            Glow(x: 0.08, y: 0.90, diameter: 0.75, swing: 0.22, speed: 0.40, phase: 4.4, opacity: 0.38, color: Color(red: 0.55, green: 0.95, blue: 0.85)),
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
