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
        // Two large, faint mists — pink and pale green — drifting on slow
        // sinusoidal paths, like Sollin's ambient flow.
        if colorScheme == .dark {
            return [
                Glow(x: 0.25, y: 0.22, diameter: 1.35, swing: 0.24, speed: 0.30, phase: 0.0, opacity: 0.30, color: Color(red: 0.95, green: 0.45, blue: 0.55)),
                Glow(x: 0.80, y: 0.75, diameter: 1.30, swing: 0.22, speed: 0.24, phase: 2.4, opacity: 0.28, color: Color(red: 0.35, green: 0.85, blue: 0.60)),
            ]
        }
        return [
            Glow(x: 0.25, y: 0.22, diameter: 1.35, swing: 0.24, speed: 0.30, phase: 0.0, opacity: 0.30, color: Color(red: 1.00, green: 0.72, blue: 0.78)),
            Glow(x: 0.80, y: 0.75, diameter: 1.30, swing: 0.22, speed: 0.24, phase: 2.4, opacity: 0.28, color: Color(red: 0.62, green: 0.92, blue: 0.78)),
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
