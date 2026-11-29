import SwiftUI

#if os(iOS)
/// Vinyl player style: the drawn disc + tonearm artwork. Only the cover
/// spins while playing; the disc itself stays still. The tonearm rests off
/// the disc when paused, lands on the outer groove when playback starts,
/// and walks inward with progress.
struct VinylArtworkView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let image: PlatformImage?
    let isPlaying: Bool
    let progressFraction: Double

    @State private var accumulatedAngle: Double = 0
    @State private var playingSince: Date?

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60.0,
                                paused: !isPlaying || reduceMotion)) { timeline in
            GeometryReader { geometry in
                let size = min(geometry.size.width, geometry.size.height)
                ZStack {
                    Ellipse()
                        .fill(Color.black.opacity(0.45))
                        .frame(width: size * 0.94, height: size * 0.94)
                        .blur(radius: size * 0.05)
                        .offset(y: size * 0.025)
                    Image("VinylDisc")
                        .resizable()
                        .scaledToFit()
                        .frame(width: size, height: size)
                    cover(size: size)
                        .rotationEffect(.degrees(spinAngle(at: timeline.date)))
                    Circle()
                        .fill(Color.black.opacity(0.85))
                        .overlay(Circle().stroke(Color.white.opacity(0.7), lineWidth: 1.5))
                        .frame(width: size * 0.045, height: size * 0.045)
                    tonearm(size: size)
                }
                .frame(width: geometry.size.width, height: geometry.size.height)
            }
        }
        .onAppear { updateSpinClock(playing: isPlaying && !reduceMotion) }
        .onChange(of: isPlaying) { playing in
            updateSpinClock(playing: playing && !reduceMotion)
        }
        .onChange(of: reduceMotion) { reduced in
            updateSpinClock(playing: isPlaying && !reduced)
        }
    }

    private func spinAngle(at date: Date) -> Double {
        guard let playingSince else { return accumulatedAngle }
        return accumulatedAngle + date.timeIntervalSince(playingSince) * 36
    }

    private func updateSpinClock(playing: Bool) {
        let now = Date()
        if playing {
            if playingSince == nil { playingSince = now }
        } else {
            accumulatedAngle = spinAngle(at: now)
            playingSince = nil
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
        .overlay {
            Circle()
                .stroke(Color.white.opacity(0.85), lineWidth: max(1.5, size * 0.004))
                .padding(max(1, size * 0.003))
        }
        .overlay {
            Circle()
                .stroke(Color.white.opacity(0.28), lineWidth: 1)
                .scaleEffect(1.018)
        }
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
                    .blur(radius: 72)
                    .overlay(tintOverlay)
            }
        }
        .ignoresSafeArea()
    }

    /// Light mode lifts the artwork into a pale top-to-bottom wash like
    /// the reference player; dark mode keeps the current deeper tint.
    @ViewBuilder
    private var tintOverlay: some View {
        if colorScheme == .dark {
            Color.black.opacity(0.2)
        } else {
            LinearGradient(
                colors: [
                    Color.white.opacity(0.58),
                    Color(red: 1.0, green: 0.86, blue: 0.82).opacity(0.30),
                    Color.black.opacity(0.10)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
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
