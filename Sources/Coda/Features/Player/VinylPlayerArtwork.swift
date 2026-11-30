import SwiftUI

#if os(iOS)
/// Vinyl player style: the drawn disc + tonearm artwork. Only the cover
/// spins while playing; the disc itself stays still. The tonearm rests off
/// the disc when paused, lands on the outer groove when playback starts,
/// and walks inward with progress.
struct VinylArtworkView: View {
    let image: PlatformImage?
    let isPlaying: Bool
    let duration: TimeInterval
    /// Disc diameter as a fraction of the frame's shorter side.
    var discScale: CGFloat = 0.80
    /// Vertical center offset as a fraction of the shorter side;
    /// landscape centers the disc and tonearm with 0.
    var verticalOffset: CGFloat = 0.06

    var body: some View {
        GeometryReader { geometry in
            let size = min(geometry.size.width, geometry.size.height)
            // Portrait sits the disc lower so the tonearm's
            // counterweight keeps headroom; landscape centers it.
            let discSize = size * discScale
            let center = CGPoint(x: geometry.size.width / 2,
                                 y: geometry.size.height / 2 + size * verticalOffset)
            ZStack {
                Ellipse()
                    .fill(Color.black.opacity(0.8))
                    .frame(width: discSize * 0.94, height: discSize * 0.94)
                    .blur(radius: discSize * 0.045)
                    .position(x: center.x, y: center.y + discSize * 0.04)
                Image("VinylDisc")
                    .resizable()
                    .scaledToFit()
                    .frame(width: discSize, height: discSize)
                    .position(x: center.x, y: center.y)
                // The spinning cover and the tonearm are separate views so
                // their per-frame and per-tick updates never re-render the
                // static disc and shadow layers.
                SpinningCover(image: image, isPlaying: isPlaying, size: discSize)
                    .position(x: center.x, y: center.y)
                Circle()
                    .fill(Color.black.opacity(0.85))
                    .overlay(Circle().stroke(Color.white.opacity(0.7), lineWidth: 1.5))
                    .frame(width: discSize * 0.045, height: discSize * 0.045)
                    .position(x: center.x, y: center.y)
                TonearmView(isPlaying: isPlaying, duration: duration,
                            size: discSize, center: center)
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
    }
}

/// The center cover, spinning while playing. Its TimelineView is scoped
/// to this view alone, and the cover is rasterized once via drawingGroup
/// so each frame only rotates a cached layer.
private struct SpinningCover: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let image: PlatformImage?
    let isPlaying: Bool
    let size: CGFloat

    @State private var accumulatedAngle: Double = 0
    @State private var playingSince: Date?

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 120.0,
                                paused: !isPlaying || reduceMotion)) { timeline in
            cover
                .drawingGroup()
                .rotationEffect(.degrees(spinAngle(at: timeline.date)))
        }
        .onAppear { updateSpinClock(playing: isPlaying && !reduceMotion) }
        .onChange(of: isPlaying) { playing in
            updateSpinClock(playing: playing && !reduceMotion)
        }
        .onChange(of: reduceMotion) { reduced in
            updateSpinClock(playing: isPlaying && !reduced)
        }
    }

    private var cover: some View {
        let diameter = size * 0.63
        return ZStack {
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
                .stroke(Color.white.opacity(0.24), lineWidth: max(1, size * 0.002))
                .padding(max(3, size * 0.03))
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
}

/// The tonearm observes the playback clock itself: progress publishes on
/// the clock, not on PlayerService, so a fraction passed in from the
/// parent only refreshes when the parent happens to re-render.
private struct TonearmView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var clock = PlayerService.shared.clock

    let isPlaying: Bool
    let duration: TimeInterval
    let size: CGFloat
    let center: CGPoint

    var body: some View {
        // Tonearm artwork is 580x3280 with its pivot at (284, 724).
        let height = size * 0.76
        let width = height * 580 / 3280
        let anchor = UnitPoint(x: 284.0 / 580.0, y: 724.0 / 3280.0)
        let pivotX = center.x + size * 0.5
        let pivotY = center.y - size * 0.46
        // -5° rests fully clear of the disc; playing walks the needle from
        // the outer groove (5°) to the inner groove (19°), stopping at
        // the cover's edge.
        let fraction = duration > 0 ? clock.progress / duration : 0
        let angle: Double = isPlaying ? 5 + 14 * min(max(fraction, 0), 1) : -5
        return Image("VinylTonearm")
            .resizable()
            .scaledToFit()
            .frame(width: width, height: height)
            .rotationEffect(.degrees(angle), anchor: anchor)
            .position(x: pivotX + (0.5 - anchor.x) * width,
                      y: pivotY + (0.5 - anchor.y) * height)
            // Animate only the play/pause swing; progress-driven movement
            // follows the clock directly without restarting an animation.
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.7), value: isPlaying)
    }
}


/// Faint white flowing light drifting over the blurred player backdrop.
private struct WhiteFlowingLight: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: reduceMotion)) { context in
            let t = reduceMotion ? 0 : context.date.timeIntervalSinceReferenceDate
            GeometryReader { geo in
                ZStack {
                    mist(t: t, size: geo.size, speed: 0.38, phase: 0.6, opacity: 0.22)
                    mist(t: t, size: geo.size, speed: 0.30, phase: 3.4, opacity: 0.18)
                }
            }
        }
        .allowsHitTesting(false)
    }

    private func mist(t: Double, size: CGSize, speed: Double, phase: Double, opacity: Double) -> some View {
        Circle()
            .fill(Color.white.opacity(opacity))
            .frame(width: size.width * 1.1, height: size.width * 1.1)
            .blur(radius: 80)
            .position(
                x: size.width * (0.5 + 0.38 * sin(t * speed + phase)),
                y: size.height * (0.5 + 0.38 * cos(t * speed * 0.83 + phase))
            )
    }
}

/// Background for the vinyl style: blurred artwork by default, a custom
/// picture, the theme's flowing-light backdrop when there is no artwork,
/// or the theme's black/white when the user picks it.
struct VinylBackgroundView: View {
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage("playerBackground") private var background = "artwork"
    @AppStorage("playerBackgroundCustomVersion") private var customVersion = 0

    let artwork: PlatformImage?

    var body: some View {
        ZStack {
            Color(uiColor: .systemBackground)
            if background == "custom", let custom = customImage {
                backdropImage(custom, blur: 0)
            } else if background != "theme", let artwork {
                backdropImage(artwork, blur: 72)
            } else if artwork == nil {
                FlowingLightBackground()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .ignoresSafeArea()
    }

    /// The image rides in an overlay so its fill-scaled layout size can
    /// never stretch the backdrop (and with it the player ZStack, which
    /// pushed the landscape content down).
    private func backdropImage(_ image: PlatformImage, blur: CGFloat) -> some View {
        Color.clear
            .overlay {
                Image(platformImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .blur(radius: blur)
            }
            .overlay { ZStack { tintOverlay; WhiteFlowingLight() } }
            .clipped()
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
                    Color.white.opacity(0.74),
                    Color(red: 1.0, green: 0.88, blue: 0.84).opacity(0.42),
                    Color.black.opacity(0.04)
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
