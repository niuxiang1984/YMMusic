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
                                x: geo.size.width * (glow.x + glow.swing * (0.7 * sin(t * glow.speed + glow.phase)
                                    + 0.3 * sin(t * glow.speed2 + glow.phase2))),
                                y: geo.size.height * (glow.y + glow.swing * 0.8 * (0.7 * cos(t * glow.speed * 0.83 + glow.phase)
                                    + 0.3 * cos(t * glow.speed2 * 1.13 + glow.phase2)))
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
        let speed2: Double
        let phase2: Double
        let opacity: Double
        let color: Color
    }

    private var glows: [Glow] {
        // Two faint mists — pink (top-left) and pale green (bottom-right) —
        // wandering irregularly inside their own corners so they never
        // overlap. Dark mode is fainter still than light mode.
        if colorScheme == .dark {
            return [
                Glow(x: 0.22, y: 0.18, diameter: 0.62, swing: 0.055, speed: 0.31, phase: 0.0, speed2: 0.53, phase2: 1.9, opacity: 0.11, color: Color(red: 1.00, green: 0.82, blue: 0.87)),
                Glow(x: 0.78, y: 0.78, diameter: 0.62, swing: 0.055, speed: 0.27, phase: 2.4, speed2: 0.47, phase2: 4.1, opacity: 0.10, color: Color(red: 0.75, green: 0.96, blue: 0.85)),
            ]
        }
        return [
            Glow(x: 0.22, y: 0.18, diameter: 0.62, swing: 0.055, speed: 0.31, phase: 0.0, speed2: 0.53, phase2: 1.9, opacity: 0.18, color: Color(red: 1.00, green: 0.80, blue: 0.85)),
            Glow(x: 0.78, y: 0.78, diameter: 0.62, swing: 0.055, speed: 0.27, phase: 2.4, speed2: 0.47, phase2: 4.1, opacity: 0.16, color: Color(red: 0.72, green: 0.95, blue: 0.84)),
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
