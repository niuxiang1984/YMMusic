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
                            .position(positions(t: t, size: geo.size)[glow.index])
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
        let index: Int
        let diameter: Double
        let speed: Double
        let phase: Double
        let speed2: Double
        let phase2: Double
        let opacity: Double
        let color: Color
    }

    /// Full-screen irregular wander for both mists; when their paths would
    /// bring them together, they are pushed apart so they never overlap.
    private func positions(t: Double, size: CGSize) -> [CGPoint] {
        var points = glows.map { glow in
            CGPoint(
                x: size.width * (0.5 + 0.40 * (0.7 * sin(t * glow.speed + glow.phase)
                    + 0.3 * sin(t * glow.speed2 + glow.phase2))),
                y: size.height * (0.5 + 0.40 * (0.7 * cos(t * glow.speed * 0.83 + glow.phase)
                    + 0.3 * cos(t * glow.speed2 * 1.13 + glow.phase2)))
            )
        }
        guard points.count == 2 else { return points }
        let minDistance = size.width * glows[0].diameter
        let dx = points[1].x - points[0].x
        let dy = points[1].y - points[0].y
        let distance = hypot(dx, dy)
        if distance < minDistance {
            let ux = distance > 0.001 ? dx / distance : 1
            let uy = distance > 0.001 ? dy / distance : 0
            let push = (minDistance - distance) / 2
            points[0].x -= ux * push
            points[0].y -= uy * push
            points[1].x += ux * push
            points[1].y += uy * push
            for index in points.indices {
                points[index].x = min(max(points[index].x, 0), size.width)
                points[index].y = min(max(points[index].y, 0), size.height)
            }
        }
        return points
    }

    private var glows: [Glow] {
        // Two faint mists — pink and pale green — wandering irregularly
        // across the whole screen without overlapping. Dark mode is
        // fainter still than light mode.
        if colorScheme == .dark {
            return [
                Glow(index: 0, diameter: 0.62, speed: 0.31, phase: 0.0, speed2: 0.53, phase2: 1.9, opacity: 0.11, color: Color(red: 1.00, green: 0.82, blue: 0.87)),
                Glow(index: 1, diameter: 0.62, speed: 0.27, phase: 2.4, speed2: 0.47, phase2: 4.1, opacity: 0.10, color: Color(red: 0.75, green: 0.96, blue: 0.85)),
            ]
        }
        return [
            Glow(index: 0, diameter: 0.62, speed: 0.31, phase: 0.0, speed2: 0.53, phase2: 1.9, opacity: 0.18, color: Color(red: 1.00, green: 0.80, blue: 0.85)),
            Glow(index: 1, diameter: 0.62, speed: 0.27, phase: 2.4, speed2: 0.47, phase2: 4.1, opacity: 0.16, color: Color(red: 0.72, green: 0.95, blue: 0.84)),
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
