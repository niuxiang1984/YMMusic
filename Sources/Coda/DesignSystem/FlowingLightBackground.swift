import SwiftUI

/// Animated aurora-style backdrop for the iOS home: soft color glows drift
/// across the base background, with a pastel set for light mode and a deep
/// set for dark mode. Freezes when Reduce Motion is on.
struct FlowingLightBackground: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drift = false

    var body: some View {
        GeometryReader { geo in
            ZStack {
                baseColor
                ForEach(Array(glows.enumerated()), id: \.offset) { index, glow in
                    Circle()
                        .fill(glow.color.opacity(glow.opacity))
                        .frame(width: geo.size.width * glow.diameter,
                               height: geo.size.width * glow.diameter)
                        .blur(radius: 60)
                        .position(
                            x: geo.size.width * (glow.x + (drift ? glow.swing : -glow.swing)),
                            y: geo.size.height * (glow.y + (drift ? glow.swing * 0.6 : -glow.swing * 0.6))
                        )
                }
            }
        }
        .ignoresSafeArea()
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 5).repeatForever(autoreverses: true)) {
                drift = true
            }
        }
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
        let opacity: Double
        let color: Color
    }

    private var glows: [Glow] {
        if colorScheme == .dark {
            return [
                Glow(x: 0.20, y: 0.16, diameter: 0.95, swing: 0.22, opacity: 0.42, color: Color(red: 0.16, green: 0.55, blue: 0.95)),
                Glow(x: 0.85, y: 0.30, diameter: 0.85, swing: 0.20, opacity: 0.38, color: Color(red: 0.55, green: 0.30, blue: 0.95)),
                Glow(x: 0.55, y: 0.78, diameter: 1.05, swing: 0.24, opacity: 0.34, color: Color(red: 0.95, green: 0.30, blue: 0.42)),
                Glow(x: 0.12, y: 0.88, diameter: 0.75, swing: 0.18, opacity: 0.30, color: Color(red: 0.10, green: 0.80, blue: 0.70)),
            ]
        }
        return [
            Glow(x: 0.20, y: 0.14, diameter: 0.95, swing: 0.22, opacity: 0.38, color: Color(red: 0.55, green: 0.75, blue: 1.00)),
            Glow(x: 0.88, y: 0.26, diameter: 0.85, swing: 0.20, opacity: 0.34, color: Color(red: 0.85, green: 0.65, blue: 1.00)),
            Glow(x: 0.55, y: 0.80, diameter: 1.05, swing: 0.24, opacity: 0.32, color: Color(red: 1.00, green: 0.65, blue: 0.70)),
            Glow(x: 0.08, y: 0.90, diameter: 0.75, swing: 0.18, opacity: 0.28, color: Color(red: 0.55, green: 0.95, blue: 0.85)),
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
