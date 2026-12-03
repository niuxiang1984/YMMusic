import SwiftUI
import UIKit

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
    /// Tonearm geometry scale; landscape keeps the tonearm at its
    /// earlier size while the disc grows.
    var tonearmScale: CGFloat = 0.80
    /// Tonearm pivot shift right, as a fraction of the shorter side.
    var tonearmPivotXOffset: CGFloat = 0
    /// Horizontal slide for track-change swipes: the disc, cover and
    /// shadow move together while the tonearm stays put. Observed
    /// directly so a swipe re-renders only this artwork, never the
    /// whole player page.
    @ObservedObject var motion: SwipeMotionState
    /// Pre-rendered neighbor covers for paging swipes: the incoming
    /// disc is already on screen beside the current one, so a swipe
    /// only translates the container and never swaps artwork
    /// mid-animation.
    var previousImage: PlatformImage?
    var nextImage: PlatformImage?
    /// Current track identity: when it changes, the cover's rotation
    /// restarts from upright instead of inheriting the previous
    /// track's angle.
    var spinResetID: Int?
    /// While buffering the cover stays still; rotation starts only
    /// once audio is actually playing.
    var isBuffering: Bool = false

    var body: some View {
        GeometryReader { geometry in
            let size = min(geometry.size.width, geometry.size.height)
            // Portrait sits the disc lower so the tonearm's
            // counterweight keeps headroom; landscape centers it.
            let discSize = size * discScale
            let center = CGPoint(x: geometry.size.width / 2,
                                 y: geometry.size.height / 2 + size * verticalOffset)
            ZStack {
                // The disc group slides by transform only: repositioning
                // every layer each frame re-laid out the spinning cover
                // and read as a hitch. The shadow is a radial gradient
                // (a live blur re-renders every frame while sliding),
                // kept as dark as the original blurred ellipse.
                // The clip region extends past the artwork column so
                // the disc shadow is never cut at the column edge;
                // disc and shadow sizes stay unchanged.
                let clipPad = discSize * 0.12
                let clipCenter = CGPoint(x: center.x + clipPad, y: center.y + clipPad)
                // Neighbors sit one full clip width away so no disc
                // edge peeks into the expanded clip region at rest.
                let pageWidth = geometry.size.width + clipPad * 2
                ZStack {
                    discUnit(previousImage, discSize: discSize, spinning: true)
                        .position(x: clipCenter.x - pageWidth, y: clipCenter.y)
                    discUnit(image, discSize: discSize, spinning: true)
                        .position(x: clipCenter.x, y: clipCenter.y)
                    discUnit(nextImage, discSize: discSize, spinning: true)
                        .position(x: clipCenter.x + pageWidth, y: clipCenter.y)
                }
                .frame(width: geometry.size.width + clipPad * 2,
                       height: geometry.size.height + clipPad * 2)
                .offset(x: motion.offsetX)
                .clipped()
                .onAppear { motion.pageWidth = geometry.size.width + discSize * 0.24 }
                .onChange(of: geometry.size.width) { motion.pageWidth = $0 + discSize * 0.24 }
                // The ZStack takes the padded container's size, so the
                // tonearm must use the padded center too; the plain
                // center shifted the whole arm up-left by clipPad and
                // parked the needle on the disc.
                TonearmView(isPlaying: isPlaying && !isBuffering, duration: duration,
                            size: size * tonearmScale, discSize: discSize,
                            center: clipCenter,
                            pivotXOffset: size * tonearmPivotXOffset)
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
    }

    /// One disc: a static radial-gradient shadow sits behind the disc
    /// image and slides with it. The gradient fades to zero at its own
    /// edge, so nothing is clipped; being a static fill it costs no
    /// per-frame work while sliding. Only the centered disc's cover spins.
    @ViewBuilder
    private func discUnit(_ cover: PlatformImage?, discSize: CGFloat, spinning: Bool) -> some View {
        ZStack {
            Ellipse()
                .fill(Color.black.opacity(0.23))
                .frame(width: discSize * 1.04, height: discSize * 1.04)
                .blur(radius: discSize * 0.06)
                .offset(x: discSize * -0.03, y: discSize * 0.034)
            Ellipse()
                .fill(Color.black.opacity(0.36))
                .frame(width: discSize * 1.01, height: discSize * 1.01)
                .blur(radius: discSize * 0.022)
                .offset(x: discSize * -0.021, y: discSize * 0.025)
            Image("VinylDisc")
                .resizable()
                .scaledToFit()
                .frame(width: discSize, height: discSize)
            // Neighbors render through the same cover view, paused
            // upright, so the swap to the centered spinning cover is
            // pixel-identical (ring, placeholder, text) with no pop.
            // Button/auto track changes crossfade the cover like the
            // classic artwork does; swipe changes keep the paging
            // motion (the incoming disc already shows this cover).
            SpinningCover(image: cover, isPlaying: spinning && isPlaying && !isBuffering, size: discSize,
                          resetID: spinning ? spinResetID : nil)
                .id(cover.map(ObjectIdentifier.init))
                .transition(.opacity)
                .animation(.easeInOut(duration: 0.5), value: cover.map(ObjectIdentifier.init))
            Circle()
                .fill(Color.black.opacity(0.85))
                .overlay(Circle().stroke(Color.white.opacity(0.7), lineWidth: 1.5))
                .frame(width: discSize * 0.045, height: discSize * 0.045)
        }
        .frame(width: discSize, height: discSize)
    }
}

/// The center cover, spinning while playing. Rotation runs as a Core
/// Animation layer animation, so the compositor turns a cached layer
/// without any per-frame SwiftUI re-rendering.
private struct SpinningCover: UIViewRepresentable {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let image: PlatformImage?
    let isPlaying: Bool
    let size: CGFloat
    var resetID: Int?

    func makeUIView(context: Context) -> SpinningCoverView {
        let view = SpinningCoverView()
        view.setImage(image)
        view.setResetID(resetID)
        view.setSpinning(isPlaying && !reduceMotion)
        return view
    }

    func updateUIView(_ view: SpinningCoverView, context: Context) {
        view.setImage(image)
        view.setResetID(resetID)
        view.setSpinning(isPlaying && !reduceMotion)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: SpinningCoverView, context: Context) -> CGSize? {
        let diameter = size * 0.63
        return CGSize(width: diameter, height: diameter)
    }
}

private final class SpinningCoverView: UIView {
    private let imageView = UIImageView()
    private let backgroundLayer = CAShapeLayer()
    private let ringLayer = CAShapeLayer()
    private let topTextLabel = UILabel()
    private let bottomTextLabel = UILabel()
    private var hasArtwork = false
    private var placeholderSide: CGFloat = 0
    private var lastResetID: Int?
    private var didSetResetID = false
    private var spinAngle: CGFloat = 0
    private var isSpinning = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundLayer.fillColor = UIColor.white.withAlphaComponent(0.08).cgColor
        layer.addSublayer(backgroundLayer)
        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        addSubview(imageView)
        // The etched disc text lives in this rotating view, under the
        // artwork, so it turns with the cover and stays hidden when a
        // real cover is showing.
        for label in [topTextLabel, bottomTextLabel] {
            label.text = "Yimi Music"
            label.textAlignment = .center
            label.textColor = UIColor.white.withAlphaComponent(0.38)
            insertSubview(label, belowSubview: imageView)
        }
        ringLayer.fillColor = UIColor.clear.cgColor
        ringLayer.strokeColor = UIColor.white.withAlphaComponent(0.24).cgColor
        layer.addSublayer(ringLayer)
        // Returning from the background can drop layer animations
        // without any SwiftUI update; re-apply the spin state then.
        NotificationCenter.default.addObserver(
            self, selector: #selector(appDidBecomeActive),
            name: UIApplication.didBecomeActiveNotification, object: nil)
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let diameter = bounds.width
        backgroundLayer.path = UIBezierPath(ovalIn: bounds).cgPath
        let discSize = diameter / 0.63
        let padding = max(3, discSize * 0.03)
        ringLayer.lineWidth = max(1, discSize * 0.002)
        ringLayer.path = UIBezierPath(ovalIn: bounds.insetBy(dx: padding, dy: padding)).cgPath
        let topFontSize = discSize * 11 / 976
        let bottomFontSize = discSize * 10 / 976
        topTextLabel.font = .systemFont(ofSize: topFontSize)
        bottomTextLabel.font = .systemFont(ofSize: bottomFontSize)
        let textWidth = discSize * 0.22
        topTextLabel.frame = CGRect(x: (diameter - textWidth) / 2,
                                    y: diameter / 2 - discSize * 228 / 976 - topFontSize * 0.75,
                                    width: textWidth, height: topFontSize * 1.5)
        bottomTextLabel.frame = CGRect(x: (diameter - textWidth) / 2,
                                       y: diameter / 2 + discSize * 224 / 976 - bottomFontSize * 0.75,
                                       width: textWidth, height: bottomFontSize * 1.5)
        if hasArtwork {
            imageView.frame = bounds
            imageView.contentMode = .scaleAspectFill
            imageView.clipsToBounds = true
            imageView.layer.cornerRadius = diameter / 2
        } else {
            // Size the placeholder note to the blank circle inside the
            // disc's etched text (hole diameter 420 of the 976 disc).
            let side = discSize * 420 / 976
            imageView.frame = CGRect(x: (diameter - side) / 2,
                                     y: (diameter - side) / 2,
                                     width: side, height: side)
            imageView.contentMode = .scaleAspectFit
            imageView.clipsToBounds = false
            imageView.layer.cornerRadius = 0
            if placeholderSide != side {
                placeholderSide = side
                imageView.image = placeholderImage(side: side)
            }
        }
    }

    func setImage(_ image: UIImage?) {
        // updateUIView runs on every parent re-render (each swipe
        // frame); reassigning the same image and forcing layout there
        // recomputed every layer path per frame.
        if let image {
            guard !hasArtwork || imageView.image !== image else { return }
            hasArtwork = true
            imageView.image = image
        } else {
            guard hasArtwork else { return }
            hasArtwork = false
            placeholderSide = 0
        }
        setNeedsLayout()
    }

    /// Beans-style angle continuity: the spin phase is shared by
    /// every cover (epoch-synced animation), so an incoming disc
    /// starts at the outgoing disc's exit angle and keeps turning.
    /// Track changes never reset the phase. The model transform
    /// always stays identity; rotation lives only in the animation.
    func setResetID(_ id: Int?) {
        lastResetID = id
        didSetResetID = true
    }

    private var desiredSpinning = false

    func setSpinning(_ spinning: Bool) {
        desiredSpinning = spinning
        applySpinState()
    }

    private func applySpinState() {
        if desiredSpinning {
            if layer.animation(forKey: "spin") != nil {
                if layer.speed == 0 {
                    // Resume the paused animation from its frozen phase.
                    let pausedTime = layer.timeOffset
                    layer.speed = 1
                    layer.timeOffset = 0
                    layer.beginTime = 0
                    layer.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) - pausedTime
                }
            } else {
                layer.speed = 1
                layer.timeOffset = 0
                layer.beginTime = 0
                let animation = CABasicAnimation(keyPath: "transform.rotation.z")
                animation.fromValue = 0
                animation.byValue = Double.pi * 2
                animation.duration = 10
                animation.repeatCount = .infinity
                animation.timingFunction = CAMediaTimingFunction(name: .linear)
                // Phase locked to the media clock, so a recreated cover
                // (crossfade identity change) continues the previous
                // cover's angle instead of restarting upright.
                let now = layer.convertTime(CACurrentMediaTime(), from: nil)
                animation.beginTime = now - CACurrentMediaTime().truncatingRemainder(dividingBy: 10)
                layer.add(animation, forKey: "spin")
            }
            isSpinning = true
        } else {
            guard layer.animation(forKey: "spin") != nil, layer.speed != 0 else {
                isSpinning = false
                return
            }
            layer.timeOffset = layer.convertTime(CACurrentMediaTime(), from: nil)
            layer.speed = 0
            isSpinning = false
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { applySpinState() }
    }

    @objc private func appDidBecomeActive() {
        applySpinState()
    }

    private func placeholderImage(side: CGFloat) -> UIImage? {
        let configuration = UIImage.SymbolConfiguration(pointSize: side, weight: .light)
        return UIImage(systemName: "music.note", withConfiguration: configuration)?
            .withTintColor(.white.withAlphaComponent(0.35), renderingMode: .alwaysOriginal)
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
    let discSize: CGFloat
    let center: CGPoint
    let pivotXOffset: CGFloat

    var body: some View {
        // Tonearm artwork is 580x3280 with its pivot at (284, 724).
        let height = size * 0.76
        let width = height * 580 / 3280
        let anchor = UnitPoint(x: 284.0 / 580.0, y: 724.0 / 3280.0)
        let pivotX = center.x + size * 0.5 + pivotXOffset
        let pivotY = center.y - size * 0.46
        // The tonearm keeps its own size and pivot, but its angles are
        // solved from the disc's radius: it rests clear of the disc,
        // lands on the outer groove, and walks to the inner groove
        // just outside the cover as progress advances.
        let fraction = duration > 0 ? clock.progress / duration : 0
        let restAngle = angle(forRadius: discSize / 2 + size * 0.055)
        let startAngle = angle(forRadius: discSize * 0.458)
        let endAngle = angle(forRadius: discSize * 0.325)
        let angle: Double = isPlaying
            ? startAngle + (endAngle - startAngle) * min(max(fraction, 0), 1)
            : restAngle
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
            // A track change moves the needle back to the outer groove;
            // ease that jump instead of snapping. Progress ticks do not
            // change duration, so they stay unanimated.
            .animation(reduceMotion ? nil : .easeOut(duration: 0.35), value: duration)
    }

    /// Rotation angle that puts the needle tip at the given distance
    /// from the disc center. The needle tip sits at (260, 3245) in the
    /// artwork's 580x3280 coordinates, relative to the pivot (284, 724).
    private func angle(forRadius target: CGFloat) -> Double {
        let scale = Double(size) * 0.76 / 3280
        let needleX = Double(260 - 284) * scale
        let needleY = Double(3245 - 724) * scale
        let pivotX = Double(size) * 0.5 + Double(pivotXOffset)
        let pivotY = Double(size) * -0.46
        let a = pivotX * needleX + pivotY * needleY
        let b = pivotY * needleX - pivotX * needleY
        let targetValue = Double(target)
        let c = (targetValue * targetValue - pivotX * pivotX - pivotY * pivotY
            - needleX * needleX - needleY * needleY) / 2
        let magnitude = hypot(a, b)
        guard magnitude > 0 else { return 5 }
        let ratio = min(max(c / magnitude, -1), 1)
        let phase = atan2(b, a)
        let offset = acos(ratio)
        let candidates = [phase + offset, phase - offset].map {
            normalizedDegrees($0 * 180 / Double.pi)
        }
        return candidates.min { abs($0 - 5) < abs($1 - 5) } ?? 5
    }

    private func normalizedDegrees(_ degrees: Double) -> Double {
        var value = degrees.truncatingRemainder(dividingBy: 360)
        if value > 180 { value -= 360 }
        if value < -180 { value += 360 }
        return value
    }
}


/// Faint white flowing light drifting over the blurred player backdrop.
private struct WhiteFlowingLight: View {
    /// Motion gate: false freezes the mists in place (swipe, settle).
    let active: Bool
    /// Visibility gate: false fades the mists out (paused).
    var shown: Bool = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false
    @State private var accumulated: Double = 0
    @State private var activeSince: Date?

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: reduceMotion || activeSince == nil)) { context in
            // The phase only advances while active, and the mists stay
            // visible frozen through a swipe: fading them out mid-swipe
            // darkened the backdrop as the disc landed.
            let t = !reduceMotion ? accumulated + (activeSince.map { context.date.timeIntervalSince($0) } ?? 0) : 0
            GeometryReader { geo in
                ZStack {
                    mist(t: t, size: geo.size, speed: 0.38, phase: 0.6, opacity: 0.22)
                    mist(t: t, size: geo.size, speed: 0.30, phase: 3.4, opacity: 0.18)
                }
            }
        }
        .opacity(appeared && shown ? 1 : 0)
        .animation(.easeInOut(duration: 0.8), value: appeared && shown)
        .allowsHitTesting(false)
        .task(id: active) {
            if active {
                try? await Task.sleep(nanoseconds: 350_000_000)
                guard !Task.isCancelled else { return }
                if activeSince == nil { activeSince = Date() }
                appeared = true
            } else if let since = activeSince {
                accumulated += Date().timeIntervalSince(since)
                activeSince = nil
            }
        }
    }

    private func mist(t: Double, size: CGSize, speed: Double, phase: Double, opacity: Double) -> some View {
        Circle()
            .fill(Color.white.opacity(opacity))
            // Short side, so the mists keep their portrait size in landscape.
            .frame(width: min(size.width, size.height) * 1.1, height: min(size.width, size.height) * 1.1)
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

/// Pre-blurred backdrop snapshots. A live full-screen blur re-renders
/// on every animation frame and its edges bleed transparent at the
/// screen ends; a cached snapshot (downscaled, blurred once with
/// clamped edges) crossfades as a plain image and looks identical
/// however the track was changed.
final class BackdropBlurCache {
    static let shared = BackdropBlurCache()

    /// The entry retains its source image: keying by ObjectIdentifier
    /// alone let a freed artwork's identifier be reused by the next
    /// song's artwork, which then inherited the previous song's
    /// blurred backdrop.
    private final class Entry {
        let source: PlatformImage
        let blurred: PlatformImage

        init(source: PlatformImage, blurred: PlatformImage) {
            self.source = source
            self.blurred = blurred
        }
    }

    private let cache = NSCache<NSNumber, Entry>()

    func blurred(_ image: PlatformImage) -> PlatformImage {
        let key = NSNumber(value: UInt(bitPattern: ObjectIdentifier(image)))
        if let hit = cache.object(forKey: key), hit.source === image { return hit.blurred }
        let result = render(image) ?? image
        cache.setObject(Entry(source: image, blurred: result), forKey: key)
        return result
    }

    private func render(_ image: PlatformImage) -> PlatformImage? {
        guard let cg = image.cgImageForBackdrop else { return nil }
        // Canonical 512 canvas for every source size: a preview bitmap
        // blurred at its native 300px darkened differently from the
        // full-size decode, which stepped the backdrop brightness
        // when the crossfade handed over to the base layer.
        let maxSide: CGFloat = 512
        let scale = maxSide / max(CGFloat(cg.width), CGFloat(cg.height))
        let size = CGSize(width: max(1, CGFloat(cg.width) * scale), height: max(1, CGFloat(cg.height) * scale))
        let ci = CIImage(cgImage: cg)
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            .clampedToExtent()
            .applyingGaussianBlur(sigma: 18)
            .cropped(to: CGRect(origin: .zero, size: size))
        let context = CIContext(options: [.useSoftwareRenderer: false])
        guard let out = context.createCGImage(ci, from: ci.extent) else { return nil }
        #if os(iOS)
        return UIImage(cgImage: out)
        #else
        return NSImage(cgImage: out, size: size)
        #endif
    }
}

private extension PlatformImage {
    var cgImageForBackdrop: CGImage? {
        #if os(iOS)
        return cgImage
        #else
        var rect = CGRect(origin: .zero, size: size)
        return cgImage(forProposedRect: &rect, context: nil, hints: nil)
        #endif
    }
}

struct VinylBackgroundView: View {
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage("playerBackground") private var background = "artwork"
    @AppStorage("playerBackgroundCustomVersion") private var customVersion = 0

    let artwork: PlatformImage?
    /// Swipe crossfade: the incoming artwork fades in over the current
    /// one inside this single backdrop, so tint and white mists render
    /// once (a second stacked backdrop doubled the tint into a dark
    /// mist flash and doubled the full-screen blur cost).
    var crossfadeImage: PlatformImage?
    var crossfadeOpacity: Double = 0
    var mistActive: Bool = true
    var mistShown: Bool = true
    /// Button/auto track changes crossfade the backdrop like the
    /// classic fluid background; the outgoing artwork fades out over
    /// the incoming one instead of swapping in one frame.
    @State private var previousArtwork: PlatformImage?
    @State private var previousOpacity: Double = 0
    @State private var displayedArtwork: PlatformImage?

    var body: some View {
        ZStack {
            Color(uiColor: .systemBackground)
            if background == "custom", let custom = customImage {
                backdropImage(custom, blur: 0)
            } else if background != "theme", let shownArtwork = artwork ?? displayedArtwork {
                backdropImage(shownArtwork, blur: 72)
            } else if background != "theme", let crossfadeImage {
                backdropImage(crossfadeImage, blur: 72)
            } else if artwork == nil {
                FlowingLightBackground()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .ignoresSafeArea()
        .onChange(of: artwork.map(ObjectIdentifier.init)) { _ in
            // Keep the outgoing artwork while the next loads (artwork
            // goes nil first), and let the swipe crossfade own the
            // transition during a swipe (crossfadeOpacity > 0) so the
            // two fades never stack into a brightness dip.
            guard let artwork else { return }
            guard let currentDisplayed = displayedArtwork, currentDisplayed !== artwork else {
                displayedArtwork = artwork
                return
            }
            displayedArtwork = artwork
            guard crossfadeOpacity == 0 else { return }
            previousArtwork = currentDisplayed
            previousOpacity = 1
            withAnimation(.easeInOut(duration: 0.5)) { previousOpacity = 0 }
        }
    }

    /// The image rides in an overlay so its fill-scaled layout size can
    /// never stretch the backdrop (and with it the player ZStack, which
    /// pushed the landscape content down).
    private func backdropImage(_ image: PlatformImage, blur: CGFloat) -> some View {
        Color.clear
            .overlay {
                Image(platformImage: blur > 0 ? BackdropBlurCache.shared.blurred(image) : image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            }
            .overlay {
                if let previousArtwork, background == "artwork" {
                    Image(platformImage: blur > 0 ? BackdropBlurCache.shared.blurred(previousArtwork) : previousArtwork)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .opacity(previousOpacity)
                }
            }
            .overlay {
                if let crossfadeImage, background == "artwork" {
                    Image(platformImage: blur > 0 ? BackdropBlurCache.shared.blurred(crossfadeImage) : crossfadeImage)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .opacity(crossfadeOpacity)
                }
            }
            .overlay { ZStack { tintOverlay; WhiteFlowingLight(active: mistActive, shown: mistShown) } }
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
