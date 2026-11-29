import SwiftUI

#if os(iOS)
/// Vinyl player style: the drawn disc + tonearm artwork. The disc spins
/// while playing; the tonearm rests off the disc when paused, lands on the
/// outer groove when playback starts, and walks inward with progress.
struct VinylArtworkView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let image: PlatformImage?
    let isPlaying: Bool
    let progressFraction: Double

    @State private var spinAngle: Double = 0

    var body: some View {
        GeometryReader { geometry in
            let size = min(geometry.size.width, geometry.size.height)
            ZStack {
                Ellipse()
                    .fill(Color.black.opacity(0.45))
                    .frame(width: size * 0.94, height: size * 0.94)
                    .blur(radius: size * 0.05)
                    .offset(y: size * 0.045)
                ZStack {
                    Image("VinylDisc")
                        .resizable()
                        .scaledToFit()
                    cover(size: size)
                    Circle()
                        .fill(Color.black.opacity(0.85))
                        .overlay(Circle().stroke(Color.white.opacity(0.7), lineWidth: 1.5))
                        .frame(width: size * 0.045, height: size * 0.045)
                }
                .frame(width: size, height: size)
                .rotationEffect(.degrees(spinAngle))
                tonearm(size: size)
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .task(id: isPlaying && !reduceMotion) {
            guard isPlaying, !reduceMotion else { return }
            while !Task.isCancelled {
                spinAngle += 1.8
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
    }

    @ViewBuilder
    private func cover(size: CGFloat) -> some View {
        let diameter = size * 0.63
        ZStack {
            Circle().fill(Color.white.opacity(0.08))
            if let image {
                Image(platformImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                Image(systemName: "music.note")
                    .font(.system(size: size * 0.12, weight: .light))
                    .foregroundStyle(.white.opacity(0.35))
            }
        }
        .frame(width: diameter, height: diameter)
        .clipShape(Circle())
    }

    private func tonearm(size: CGFloat) -> some View {
        // Tonearm artwork is 580x3280 with its pivot at (284, 724).
        let height = size * 0.76
        let width = height * 580 / 3280
        let anchor = UnitPoint(x: 284.0 / 580.0, y: 724.0 / 3280.0)
        let pivotX = size * 1.0
        let pivotY = size * 0.04
        // 0° rests just off the disc edge; playing walks the needle from
        // the outer groove (5°) to the inner groove (19°), stopping at
        // the cover's edge.
        let angle: Double = isPlaying ? 5 + 14 * min(max(progressFraction, 0), 1) : 0
        return Image("VinylTonearm")
            .resizable()
            .scaledToFit()
            .frame(width: width, height: height)
            .rotationEffect(.degrees(angle), anchor: anchor)
            .position(x: pivotX + (0.5 - anchor.x) * width,
                      y: pivotY + (0.5 - anchor.y) * height)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.7), value: angle)
    }
}

/// Background for the vinyl style: blurred artwork by default, a custom
/// picture, or the theme's black/white when there is no artwork.
struct VinylBackgroundView: View {
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage("playerBackground") private var background = "artwork"
    @AppStorage("playerBackgroundCustomVersion") private var customVersion = 0

    let artwork: PlatformImage?

    var body: some View {
        ZStack {
            Color(uiColor: .systemBackground)
            if background == "custom", let custom = customImage {
                Image(platformImage: custom)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .overlay(tintOverlay)
            } else if background != "theme", let artwork {
                Image(platformImage: artwork)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .blur(radius: 60)
                    .overlay(tintOverlay)
            }
        }
        .ignoresSafeArea()
    }

    /// Light mode brightens the artwork colors toward white; dark mode
    /// keeps the current deeper tint.
    private var tintOverlay: Color {
        colorScheme == .dark ? Color.black.opacity(0.2) : Color.white.opacity(0.35)
    }

    private var customImage: PlatformImage? {
        _ = customVersion
        guard let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
            .appendingPathComponent("player-background.jpg"),
              let data = try? Data(contentsOf: url) else { return nil }
        return PlatformImage(data: data)
    }
}
#endif
