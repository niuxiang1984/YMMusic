import SwiftUI
#if os(iOS)
import PhotosUI
#endif

#if os(iOS)
// SPDX-License-Identifier: GPL-3.0-only
// Motion adapted from youshen2/MeloX at 09713edb847a0f0a3515a34f779cc630d4fe5985:
// NowPlayingMotionSpec.swift and the shared overlay in NowPlayingView.swift.
// See ThirdPartyNotices/MeloX.md for iOS 16 and renderer adaptations.
private enum PortraitPageMotion {
    static func artwork(reduced: Bool) -> Animation? {
        guard !reduced else { return nil }
        return smooth(duration: 0.30)
    }

    static func lyricsSpatial(reduced: Bool) -> Animation? {
        guard !reduced else { return nil }
        return .interpolatingSpring(mass: 1, stiffness: 350, damping: 40, initialVelocity: 0)
    }

    static func opacity(reduced: Bool) -> Animation? {
        reduced ? nil : .timingCurve(0.42, 0, 0.58, 1, duration: 0.18)
    }

    static func header(presented: Bool, reduced: Bool) -> Animation? {
        guard !reduced else { return nil }
        return smooth(duration: presented ? 0.40 : 0.24).delay(presented ? 0.08 : 0)
    }

    static func smooth(duration: Double) -> Animation {
        if #available(iOS 17, *) { return .smooth(duration: duration) }
        // No-bounce spring fallback for the physical iPad on iPadOS 16.
        return .spring(response: duration, dampingFraction: 1)
    }
}
#endif

/// Immersive full-window now-playing page: artwork-driven flowing backdrop,
/// large artwork on the left, big synced lyrics on the right.
struct NowPlayingView: View {
    let onOpenDestination: (Destination) -> Void
    let backgroundColorScheme: ColorScheme

    @EnvironmentObject private var player: PlayerService
    @EnvironmentObject private var account: AccountStore
    @EnvironmentObject private var settings: SettingsManager
    #if os(macOS)
    @EnvironmentObject private var artworkStore: NowPlayingArtworkStore
    #endif
    #if os(iOS)
    @Environment(\.nowPlayingBackgroundIsExternal) private var backgroundIsExternal
    @Environment(\.dismissNowPlayingAction) private var dismissNowPlayingAction
    @Environment(\.dismissNowPlayingThenAction) private var dismissNowPlayingThenAction
    #endif

    @Environment(\.accessibilityReduceMotion) private var reducePlayerMotion
    @ScaledMetric(relativeTo: .title3) private var iPadMetadataHeight: CGFloat = 56
    #if os(iOS)
    // Restore the last explicit lyric/artwork choice across presentations and launches.
    @AppStorage("player.singleColumnLyricsVisible") private var showsSingleColumnLyrics = true
    @AppStorage("playerStyle") private var playerStyle = "vinyl"
    @AppStorage("customCoverVersion") private var customCoverVersion = 0
    @AppStorage("playerKeepScreenAwake") private var keepScreenAwake = false
    @State private var loadedArtwork = CachedImageState()
    @State private var loadedArtworkColors: ArtworkColors = .fallback
    /// False from track change until the palette extraction lands;
    /// the classic backdrop is palette-driven, so fading the swipe
    /// overlay before this is true exposes the dark fallback colors
    /// for a frame (the classic-mode black flash).
    @State private var artworkColorsReady = false
    /// False while only the cached preview bitmap is applied; the
    /// full-resolution artwork replaces it moments later and its
    /// blurred backdrop differs slightly in brightness, so the
    /// swipe crossfade must not fade until this is true.
    @State private var artworkFullReady = false
    @State private var customCoverLoadedImage: PlatformImage?
    @State private var customCoverLoadedKey = ""
    @State private var portraitLyricsEntrancePresented = true
    @State private var portraitLyricsEntranceStartedAt: ContinuousClock.Instant?
    @State private var portraitLyricsExitStartedAt: ContinuousClock.Instant?
    @State private var portraitPreparedLyricsTrackID: Int?
    @State private var portraitArtworkPageFrame: CGRect = .zero
    @State private var portraitControlsCollapsed = false
    @StateObject private var swipeMotion = SwipeMotionState()
    @State private var swipePrevImage: PlatformImage?
    @State private var swipeNextImage: PlatformImage?
    @State private var swipeTrackAnimating = false
    @State private var swipeTarget: Track?
    @State private var swipeTargetImage: PlatformImage?
    @State private var swipeTargetColors: ArtworkColors = .fallback
    @State private var swipeTargetColorsReady = false
    @AppStorage("playerBackground") private var playerBackgroundMode = "artwork"
    @State private var suppressArtworkAlbumTap = false
    @State private var portraitControlsHeight: CGFloat = 320
    @State private var portraitControlsActivityGeneration = 0
    @State private var portraitControlsInteractionActive = false
    /// The page kept behind the large artwork. Closing a panel to the artwork
    /// keeps that panel until its exit finishes; only then do the lyrics load
    /// behind the artwork, so no switch ever passes through them.
    @State private var portraitPageBehindArtwork: NowPlayingContentPage = .lyrics
    /// The artwork state before the current update; onChange refreshes it
    /// after the render, so a switch away from the artwork still reads true.
    @State private var portraitArtworkWasShown = false
    @Environment(\.accessibilityVoiceOverEnabled) private var playerVoiceOverEnabled
    #endif
    @State private var showLyricsOnMobile = false
    private enum IPadPanel { case lyrics, queue, comments }
    @State private var iPadPanel: IPadPanel = .lyrics
    @State private var iPadComments: SongCommentsStore?
    @State private var playlistTrack: Track?

    var body: some View {
        GeometryReader { geo in
            ZStack {
                #if os(iOS)
                NowPlayingTouchShield()
                    .ignoresSafeArea()
                #endif
                #if os(iOS)
                if !backgroundIsExternal { backdrop }
                #else
                backdrop
                #endif

                #if os(iOS)
                if usesPortraitLayout(size: geo.size) {
                    portraitLayout(size: geo.size)
                } else {
                    regularLayout(size: geo.size)
                }
                #else
                if geo.size.width < WindowLayout.singleColumnPlayerWidth {
                    compactLayout(size: geo.size)
                } else {
                    regularLayout(size: geo.size)
                }
                #endif
            }
            // Pin to the screen width so an intrinsically-wide child can never
            // stretch the ZStack and push the corner overlays off-screen.
            .frame(width: geo.size.width)
            .environment(\.playlistPanelSelected, playlistTrack != nil)
            #if os(macOS)
            .overlay(alignment: .top) {
                DesktopPlayerHandle(close: close)
                    .padding(.top, NowPlayingSplitGeometry.verticalInset(height: geo.size.height))
            }
            #endif

        }
        #if os(iOS)
        // The iPad player is an overlay. A preferredColorScheme would escape
        // to the app window, then flip the browsing page when this view exits.
        .environment(\.colorScheme, .dark)
        .preferredColorScheme(UIDevice.current.userInterfaceIdiom == .pad ? nil : .dark)
        #else
        .environment(\.colorScheme, .dark)
        #endif
        #if os(iOS)
        .modifier(OfflinePlaybackAlert(player: player, onDownloads: { openTrackDestination(.downloaded) },
            enabled: player.showNowPlaying))
        .modifier(MeteredDownloadAlert(enabled: player.showNowPlaying))
        #endif
        #if os(iOS)
        .task(id: currentArtworkURL) {
            await loadArtwork()
        }
        .task(id: player.currentTrack?.id) {
            preloadSwipeNeighbors()
            await player.loadCurrentLyricsIfNeeded()
        }
        .task(id: customCoverKey) {
            loadCustomCover()
        }
        .onAppear { updateIdleTimer() }
        .onChange(of: keepScreenAwake) { _ in updateIdleTimer() }
        .onChange(of: player.showNowPlaying) { _ in updateIdleTimer() }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
        #endif
        .onChange(of: player.currentTrack?.id) { _ in
            if playlistTrack != nil { playlistTrack = player.currentTrack }
            iPadComments = iPadPanel == .comments
                ? player.currentTrack.map { SongCommentsStore(trackID: $0.id) } : nil
        }
        #if os(macOS)
        .onExitCommand {
            close()
        }
        #endif
    }

    private var hasLyricsColumn: Bool {
        if let lyrics = player.lyrics, !lyrics.isEmpty { return true }
        return player.lyrics == nil // still loading — keep layout stable
    }

    private func close() {
        #if os(iOS)
        if let dismissNowPlayingAction {
            dismissNowPlayingAction()
        } else {
            withAnimation(NowPlayingPresentationMetrics.presentationAnimation) {
                player.showNowPlaying = false
            }
        }
        #else
        player.showNowPlaying = false
        #endif
    }

    private func openTrackDestination(_ destination: Destination) {
        #if os(iOS)
        if UIDevice.current.userInterfaceIdiom == .pad,
           player.showNowPlaying,
           let dismissThen = dismissNowPlayingThenAction {
            dismissThen.perform { onOpenDestination(destination) }
            return
        }
        #endif
        onOpenDestination(destination)
    }

    // MARK: - Backdrop

    private var artworkImage: PlatformImage? {
        #if os(macOS)
        artworkStore.artwork
        #else
        (customCoverLoadedKey == customCoverKey ? customCoverLoadedImage : nil)
            ?? loadedArtwork.image(for: currentArtworkURL)
        #endif
    }

    #if os(iOS)
    private func updateIdleTimer() {
        UIApplication.shared.isIdleTimerDisabled = keepScreenAwake && player.showNowPlaying
    }

    private var customCoverKey: String {
        "\(player.currentTrack?.id ?? 0)-\(customCoverVersion)"
    }

    /// Load the custom cover once per track/version. Reading and
    /// decoding the file on every body evaluation (the old computed
    /// property) handed the spinning cover a brand-new image each
    /// frame, forcing constant re-layout and freezing swipe drags.
    private func loadCustomCover() {
        let key = customCoverKey
        guard let trackID = player.currentTrack?.id,
              let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
                .appendingPathComponent("custom-covers/\(trackID).jpg"),
              let data = try? Data(contentsOf: url),
              let image = PlatformImage(data: data) else {
            customCoverLoadedImage = nil
            customCoverLoadedKey = key
            return
        }
        customCoverLoadedImage = image
        customCoverLoadedKey = key
    }
    #endif

    private var colors: ArtworkColors {
        #if os(macOS)
        artworkStore.colors
        #else
        artworkImage == nil ? .fallback : loadedArtworkColors
        #endif
    }

    @ViewBuilder
    private var backdrop: some View {
        ZStack {
            baseBackdrop
            #if os(iOS)
            if playerStyle != "vinyl", let swipeTargetImage, swipeTargetColorsReady {
                NowPlayingFluidBackground(artwork: swipeTargetImage,
                                          artworkKey: swipeTarget?.album.picUrl,
                                          colors: swipeTargetColors, playing: player.isPlaying)
                    .environment(\.colorScheme, backgroundColorScheme)
                    .modifier(SwipeMotionOpacity(motion: swipeMotion))
            }
            #endif
        }
    }

    @ViewBuilder
    private var baseBackdrop: some View {
        #if os(iOS)
        if playerStyle == "vinyl" {
            VinylSwipeBackdrop(artwork: artworkImage,
                               crossfadeImage: playerBackgroundMode == "artwork" ? swipeTargetImage : nil,
                               mistActive: player.isPlaying,
                               motion: swipeMotion)
        } else {
            NowPlayingFluidBackground(artwork: artworkImage, artworkKey: player.currentTrack?.album.picUrl,
                                      colors: colors, playing: player.isPlaying)
                .environment(\.colorScheme, backgroundColorScheme)
        }
        #else
        NowPlayingFluidBackground(artwork: artworkImage, artworkKey: player.currentTrack?.album.picUrl,
                                  colors: colors, playing: player.isPlaying)
            .environment(\.colorScheme, backgroundColorScheme)
        #endif
    }

    #if os(iOS)
    private var currentArtworkURL: URL? {
        player.currentTrack?.album.picUrl?.resizedImageURL(1536)
    }

    private func loadArtwork() async {
        loadedArtworkColors = .fallback
        artworkColorsReady = false
        artworkFullReady = false
        guard let urlString = player.currentTrack?.album.picUrl,
              let url = currentArtworkURL else {
            loadedArtwork = CachedImageState()
            return
        }
        loadedArtwork = CachedImageState(url: url)
        let image = await ImageCache.shared.image(for: url) { preview in
            applyArtwork(preview, for: url, cacheKey: urlString)
        }
        if let image { applyArtwork(image, for: url, cacheKey: urlString) }
        if currentArtworkURL == url { artworkFullReady = true }
    }

    private func applyArtwork(_ image: PlatformImage, for url: URL, cacheKey: String) {
        guard !Task.isCancelled, currentArtworkURL == url else { return }
        loadedArtwork.finish(image, for: url)
        Task.detached(priority: .userInitiated) {
            let colors = ArtworkPalette.extract(from: image, cacheKey: cacheKey)
            await MainActor.run {
                if currentArtworkURL == url {
                    loadedArtworkColors = colors
                    artworkColorsReady = true
                }
            }
        }
    }
    #endif

    // MARK: - Layouts

    /// Slider dimensions shared across devices; the iPhone also uses this spacing rhythm.
    private struct ControlMetrics {
        let scale: CGFloat
        init(width: CGFloat) { scale = min(1.15, max(0.95, width / 356)) }
        init(scale: CGFloat) { self.scale = scale }
        var progressHeight: CGFloat { 52 * scale }
        var progressGap: CGFloat { 12 * scale }
        var transportHeight: CGFloat { 82 * scale }
        var transportGap: CGFloat { 16 * scale }
        var volumeHeight: CGFloat { 32 * scale }
        var utilityGap: CGFloat { 2 * scale }
        var utilityHeight: CGFloat { 50 * scale }
        var trackHeight: CGFloat { 7 * scale }
        var totalHeight: CGFloat { 280 * scale }
    }

    private func playbackControls<Utility: View>(width: CGFloat, animated: Bool = false,
                                                 metrics: ControlMetrics? = nil,
                                                 showsVolume: Bool = true,
                                                 @ViewBuilder utility: () -> Utility) -> some View {
        let metrics = metrics ?? ControlMetrics(width: width)
        return VStack(spacing: 0) {
            controlLayer(animated: animated, offset: 180, showDelay: 0.025, hideDelay: 0.075) {
                NowPlayingScrubber(showsRemainingTime: true, rowHeight: metrics.progressHeight,
                                   trackHeight: metrics.trackHeight)
            }
            Color.clear.frame(height: metrics.progressGap)
            controlLayer(animated: animated, offset: 165, showDelay: 0.05, hideDelay: 0.05) {
                PlayerTransportControls(width: width, height: metrics.transportHeight)
            }
            Color.clear.frame(height: metrics.transportGap)
            if showsVolume {
                controlLayer(animated: animated, offset: 148, showDelay: 0.075, hideDelay: 0.025) {
                    volumeControl(rowHeight: metrics.volumeHeight, trackHeight: metrics.trackHeight)
                }
                Color.clear.frame(height: metrics.utilityGap)
            }
            controlLayer(animated: animated, offset: 128, showDelay: 0.10, hideDelay: 0) {
                utility().frame(height: metrics.utilityHeight)
            }
        }
        .frame(width: width)
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private func controlLayer<Content: View>(animated: Bool, offset: CGFloat,
                                             showDelay: Double, hideDelay: Double,
                                             @ViewBuilder content: () -> Content) -> some View {
        #if os(iOS)
        if animated {
            portraitControlLayer(offset: offset, showDelay: showDelay, hideDelay: hideDelay, content: content)
        } else {
            content()
        }
        #else
        content()
        #endif
    }

    @ViewBuilder
    private func regularLayout(size: CGSize) -> some View {
        #if os(iOS)
        if UIDevice.current.userInterfaceIdiom == .phone {
            phoneRegularLayout(size: size)
        } else {
            iPadRegularLayout(size: size)
        }
        #else
        desktopRegularLayout(size: size)
        #endif
    }

    private func usesPortraitLayout(size: CGSize) -> Bool {
        #if os(iOS)
        return size.width < 600 || size.height > size.width
        #else
        return false
        #endif
    }

    private func singleColumnTrackHeader(width: CGFloat) -> some View {
        HStack(spacing: 12) {
            #if os(iOS)
            portraitArtworkLink(size: 72, expanded: false)
            #else
            artworkView(size: 72, cornerRadius: 12)
            #endif
            NowPlayingTrackInfoRow(
                onOpenDestination: openTrackDestination,
                largeMetadata: true,
                usesPortraitHeaderSizing: true,
                showsActions: false,
                metadataWidth: max(0, width - 72 - 12)
            )
            .frame(maxWidth: .infinity)
        }
        .frame(width: width)
        .frame(minHeight: max(72, iPadMetadataHeight))
        .fixedSize(horizontal: false, vertical: true)
    }

    #if os(iOS)
    /// Shared vertical composition for iPad portrait and iPhone. The viewport
    /// reuses the landscape panels while the controls keep their own space.
    private func portraitLayout(size: CGSize) -> some View {
        portraitControlsAutoHide(portraitLayoutContent(size: size), showsArtwork: portraitShowsArtwork)
    }

    private var portraitShowsArtwork: Bool {
        !showsSingleColumnLyrics && iPadPanel == .lyrics && playlistTrack == nil
    }

    /// The playback controls float over the lyrics and fade out after 3s of
    /// inactivity while playing. Shared by iPhone portrait and landscape.
    private func portraitControlsAutoHide<Content: View>(_ content: Content, showsArtwork: Bool) -> some View {
        content
            .onPreferenceChange(PortraitControlsHeightKey.self) { height in
                if height > 0 { portraitControlsHeight = height }
            }
            // Rotation swaps the layout subtree; keep the remembered collapse
            // state and only restart the idle timer. Artwork mode always shows them.
            .onAppear {
                if showsArtwork { registerPortraitControlsActivity() } else { restartPortraitControlsIdleTimer() }
            }
            .onChange(of: player.showNowPlaying) { shown in
                if shown { registerPortraitControlsActivity() }
            }
            .onChange(of: iPadPanel) { _ in registerPortraitControlsActivity() }
            .onChange(of: playlistTrack?.id) { _ in registerPortraitControlsActivity() }
            .onChange(of: usesPortraitLyricsInterface) { usesLyrics in
                // A track change clears lyrics while the next ones load; keep
                // collapsed controls hidden then. Reveal only for a song without lyrics.
                if usesLyrics || player.lyrics == nil {
                    restartPortraitControlsIdleTimer()
                } else {
                    registerPortraitControlsActivity()
                }
            }
            .onChange(of: player.currentTrack?.id) { _ in restartPortraitControlsIdleTimer() }
            .onChange(of: player.isPlaying) { _ in registerPortraitControlsActivity() }
            .onChange(of: playerVoiceOverEnabled) { _ in registerPortraitControlsActivity() }
            .task(id: portraitControlsActivityGeneration) {
                guard !showsArtwork, player.isPlaying, usesPortraitLyricsInterface, !portraitControlsCollapsed,
                      !playerVoiceOverEnabled, !portraitControlsInteractionActive else { return }
                do { try await Task.sleep(for: .seconds(3)) }
                catch { return }
                guard !Task.isCancelled, usesPortraitLyricsInterface else { return }
                setPortraitControlsVisible(false)
            }
    }

    private func portraitLayoutContent(size: CGSize) -> some View {
        let isNarrow = size.width < 600
        let inset: CGFloat = isNarrow ? 24 : min(72, size.width * 0.06)
        let width = max(0, min(size.width - inset * 2, 960))
        // The header and panels share the progress bar's width, as on Mac.
        let contentWidth = portraitControlsWidth(availableWidth: width)
        let showsFullControls = iPadPanel == .lyrics && playlistTrack == nil
        let showsArtwork = !showsSingleColumnLyrics && showsFullControls
        let lyricsVisible = !showsArtwork && portraitLyricsEntrancePresented
        // Lyrics, comments, queue and playlist are independent pages: the
        // artwork switches straight to a panel and back, never via the lyrics.
        let contentPage = currentContentPage
        let displayedPage = showsArtwork ? portraitPageBehindArtwork : contentPage
        let trackID = player.currentTrack?.id
        let lyricsPrepared = !showsFullControls || player.lyrics?.isEmpty != false
            || portraitPreparedLyricsTrackID == trackID
        return ZStack(alignment: .bottom) {
            // Keep the lyric viewport alive across artwork toggles. Recreating
            // its native text hosts during the transition stalls the first frames.
            VStack(spacing: isNarrow ? Theme.Spacing.small : Theme.Spacing.component) {
                singleColumnTrackHeader(width: contentWidth)
                .offset(y: showsArtwork && !reducePlayerMotion ? 40 : 0)
                .opacity(showsArtwork ? 0 : 1)
                .animation(PortraitPageMotion.header(presented: !showsArtwork, reduced: reducePlayerMotion),
                           value: showsArtwork)

                // Pages crossfade only while the panel is on screen; a page
                // chosen from the artwork is in place before the panel appears.
                playbackContentPanel(page: displayedPage,
                                     animated: !showsArtwork && !portraitArtworkWasShown)
                    .environment(\.nowPlayingLyricsPresented, !showsArtwork)
                    .environment(\.nowPlayingLyricsInitialFocusPrepared, {
                        guard player.currentTrack?.id == trackID else { return }
                        portraitPreparedLyricsTrackID = trackID
                    })
                    .environment(\.nowPlayingLyricsInterface, usesPortraitLyricsInterface ? NowPlayingLyricsInterface(
                        isVisible: !portraitControlsCollapsed,
                        bottomOverlayHeight: portraitControlsHeight,
                        onVisibilityChange: { setPortraitControlsVisible($0) },
                        onInteraction: togglePortraitControlsFromTap
                    ) : nil)
                    .padding(.bottom, usesPortraitLyricsInterface ? 0 : portraitControlsHeight)
                    // As on Mac, lyrics, comments, queue and playlist panels
                    // start at the header's leading edge with no own gutter.
                    .environment(\.nowPlayingFlushPanelEdges, true)
                    .overlay(alignment: .bottomTrailing) {
                        if iPadPanel == .lyrics && playlistTrack == nil {
                            iPadLyricsAnnotationButtons
                                .offset(y: portraitControlsCollapsed ? 64 : -portraitControlsHeight)
                                .scaleEffect(portraitControlsCollapsed ? 0.82 : 1)
                                .opacity(portraitControlsCollapsed ? 0 : 1)
                                .allowsHitTesting(!portraitControlsCollapsed)
                                .accessibilityHidden(portraitControlsCollapsed)
                                .animation(portraitInterfaceAnimation(duration: 0.24,
                                    delay: portraitControlsCollapsed ? 0.10 : 0), value: portraitControlsCollapsed)
                        }
                    }
                    .layoutPriority(-1)
                    .scaleEffect(!lyricsVisible && !reducePlayerMotion ? 0.90 : 1)
                    .animation(PortraitPageMotion.lyricsSpatial(reduced: reducePlayerMotion), value: lyricsVisible)
                    .opacity(lyricsVisible ? 1 : 0)
                    .animation(PortraitPageMotion.opacity(reduced: reducePlayerMotion), value: lyricsVisible)
            }
            .frame(width: contentWidth)
            .allowsHitTesting(!showsArtwork)
            .accessibilityHidden(showsArtwork)

            portraitArtworkContent(width: width)
                .highPriorityGesture(swipeTrackGesture)
                .offset(y: showsArtwork || reducePlayerMotion ? 0 : -300)
                .opacity(showsArtwork ? 1 : 0)
                .allowsHitTesting(showsArtwork)
                .accessibilityHidden(!showsArtwork)
                .animation(reducePlayerMotion ? nil : PortraitPageMotion.smooth(
                    duration: showsArtwork ? 0.22 : 0.24).delay(showsArtwork ? 0.07 : 0), value: showsArtwork)

            // One controls tree remains in place for both content presentations.
            Group {
                if showsFullControls {
                    portraitPlaybackControls(width: width, allowsArtwork: true)
                } else {
                    portraitUtilityBar(allowsArtwork: true)
                        .frame(width: portraitControlsWidth(availableWidth: width),
                               height: ControlMetrics(width: portraitControlsWidth(availableWidth: width)).utilityHeight)
                }
            }
            .background {
                GeometryReader { controls in
                    Color.clear.preference(key: PortraitControlsHeightKey.self, value: controls.size.height)
                }
            }
            .allowsHitTesting(!showsFullControls || !portraitControlsCollapsed)
            .accessibilityHidden(showsFullControls && portraitControlsCollapsed)
        }
        .frame(width: width)
        .background {
            portraitArtworkContent(width: width, measuresArtwork: true)
                .hidden()
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .overlay {
            portraitSharedArtwork(expanded: showsArtwork, headerLeading: (width - contentWidth) / 2)
        }
        .coordinateSpace(name: "NowPlayingPortraitArtwork")
        .onPreferenceChange(PortraitArtworkFrameKey.self) { frame in
            guard frame.width > 0, frame.height > 0,
                  frame.minX.isFinite, frame.minY.isFinite,
                  frame.width.isFinite, frame.height.isFinite else { return }
            if abs(frame.minX - portraitArtworkPageFrame.minX) > 0.5
                || abs(frame.minY - portraitArtworkPageFrame.minY) > 0.5
                || abs(frame.width - portraitArtworkPageFrame.width) > 0.5
                || abs(frame.height - portraitArtworkPageFrame.height) > 0.5 {
                portraitArtworkPageFrame = frame
            }
        }
        .padding(.top, UIDevice.current.userInterfaceIdiom == .pad ? 64 : 34)
        .padding(.bottom, 2)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .onChange(of: contentPage) { page in
            if !showsArtwork { portraitPageBehindArtwork = page }
        }
        .onAppear { portraitArtworkWasShown = showsArtwork }
        .onChange(of: showsArtwork) { expanded in
            portraitArtworkWasShown = expanded
            registerPortraitControlsActivity()
            if !expanded { portraitPageBehindArtwork = contentPage }
            if expanded {
                portraitLyricsExitStartedAt = .now
                portraitLyricsEntrancePresented = false
                portraitLyricsEntranceStartedAt = nil
            } else {
                // Reversing an unfinished exit continues immediately.
                let reversesExit = portraitLyricsExitStartedAt.map {
                    $0.duration(to: .now) < .seconds(0.18)
                } ?? false
                portraitLyricsEntrancePresented = reversesExit || reducePlayerMotion
                portraitLyricsEntranceStartedAt = .now
            }
        }
        .task(id: showsArtwork) {
            guard showsArtwork, portraitPageBehindArtwork != .lyrics else { return }
            do { try await Task.sleep(for: .seconds(0.6)) } catch { return }
            guard showsArtwork else { return }
            portraitPageBehindArtwork = .lyrics
        }
        .task(id: PortraitLyricsEntranceID(expanded: showsArtwork, trackID: trackID, prepared: lyricsPrepared)) {
            guard !showsArtwork, !portraitLyricsEntrancePresented else { return }
            await Task.yield()
            let start = portraitLyricsEntranceStartedAt ?? .now
            let deadline = start.advanced(by: .seconds(reducePlayerMotion ? 0 : lyricsPrepared ? 0.07 : 0.35))
            do {
                let remaining = ContinuousClock.now.duration(to: deadline)
                if remaining > .zero { try await Task.sleep(for: remaining) }
                try Task.checkCancellation()
            } catch { return }
            portraitLyricsEntrancePresented = true
        }
        .accessibilityIdentifier("portraitNowPlaying")
    }

    /// Artwork occupies the space above metadata and the same playback controls.
    /// Its size follows the available height so small phones keep every control reachable.
    private func portraitArtworkContent(width: CGFloat, measuresArtwork: Bool = false) -> some View {
        GeometryReader { available in
            let controlsWidth = portraitControlsWidth(availableWidth: width)
            let metrics = ControlMetrics(width: controlsWidth)
            let showsVolume = UIDevice.current.userInterfaceIdiom != .phone
            let controlsHeight = metrics.progressHeight + metrics.progressGap
                + metrics.transportHeight + metrics.transportGap
                + (showsVolume ? metrics.volumeHeight + metrics.utilityGap : 0)
                + metrics.utilityHeight
            let lyricPreviewHeight: CGFloat = 80
            let coverSize = max(0, min(width,
                available.size.height - controlsHeight - iPadMetadataHeight - lyricPreviewHeight - 24))
            VStack(spacing: 0) {
                portraitArtworkLink(size: coverSize, expanded: true)
                    .background {
                        if measuresArtwork {
                            GeometryReader { geometry in
                                Color.clear.preference(key: PortraitArtworkFrameKey.self,
                                    value: geometry.frame(in: .named("NowPlayingPortraitArtwork")))
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                NowPlayingTrackInfoRow(
                    onOpenDestination: openTrackDestination,
                    metadataOnly: true,
                    largeMetadata: true,
                    usesPortraitHeaderSizing: true,
                    subtitleFontOverride: playerStyle == "vinyl" ? .system(size: 15) : nil
                )
                .frame(width: controlsWidth, alignment: .center)
                .frame(minHeight: iPadMetadataHeight)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 2)
                .padding(.bottom, 18)
                .modifier(SwipeMetaVisibility(motion: swipeMotion, animating: swipeTrackAnimating))
                PortraitLyricPreview()
                    .frame(width: controlsWidth, height: lyricPreviewHeight)
                    .padding(.bottom, 2)
                    .modifier(SwipeMetaVisibility(motion: swipeMotion, animating: swipeTrackAnimating))
                Color.clear.frame(height: controlsHeight)
                    .accessibilityHidden(true)
            }
            .frame(width: width, height: available.size.height)
        }
    }

    /// One overlay travels between the stationary artwork-page measurement and
    /// the 72pt song header; page details animate independently underneath it.
    @ViewBuilder
    private func portraitSharedArtwork(expanded: Bool, headerLeading: CGFloat) -> some View {
        if portraitArtworkPageFrame.width > 0 {
            let frame = expanded ? portraitArtworkPageFrame : CGRect(x: headerLeading, y: 0, width: 72, height: 72)
            let pausedInset = playerStyle != "vinyl" && expanded && !player.isPlaying ? frame.width * (1 - 0.74) / 2 : 0
            let displayedFrame = frame.insetBy(dx: pausedInset, dy: pausedInset)
            Group {
                if playerStyle == "vinyl", expanded {
                    VinylArtworkView(image: vinylArtworkImage, isPlaying: player.isPlaying,
                                     duration: player.duration,
                                     motion: swipeMotion,
                                     previousImage: swipePrevImage, nextImage: swipeNextImage,
                                     spinResetID: player.currentTrack?.id, isBuffering: player.isBuffering)
                } else {
                    NowPlayingPortraitArtwork(image: artworkImage, isArtworkPage: expanded, isPlaying: player.isPlaying)
                        .modifier(SwipeMotionOffset(motion: swipeMotion, enabled: expanded))
                }
            }
                .frame(width: displayedFrame.width, height: displayedFrame.height)
                .position(x: displayedFrame.midX, y: displayedFrame.midY)
                .animation(PortraitPageMotion.artwork(reduced: reducePlayerMotion), value: expanded)
                .animation(reducePlayerMotion ? nil : PortraitPageMotion.smooth(duration: 0.48),
                           value: player.isPlaying)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    /// Horizontal swipe on the artwork changes track, like the reference
    /// player: the disc (or classic cover) follows the finger while the
    /// backdrop crossfades to the target track's artwork; past the
    /// threshold the disc slides out, the track changes, and the next
    /// disc slides in from the other side. The tonearm never moves.
    private var swipeTrackGesture: some Gesture {
        DragGesture(minimumDistance: 18)
            .onChanged { value in
                guard !swipeTrackAnimating, !reducePlayerMotion else { return }
                let translation = value.translation
                guard abs(translation.width) > abs(translation.height) else { return }
                // A horizontal drag is a track swipe, never an album tap.
                suppressArtworkAlbumTap = true
                let target = swipePeekTrack(next: translation.width < 0)
                if let target {
                    let pageWidth = swipeMotion.pageWidth > 0 ? swipeMotion.pageWidth : 520
                    let clamped = min(max(translation.width, -pageWidth), pageWidth)
                    if swipeTarget?.id != target.id {
                        swipeTarget = target
                        swipeTargetImage = translation.width < 0 ? swipeNextImage : swipePrevImage
                        if swipeTargetImage == nil { preloadSwipeTarget(target) }
                    }
                    swipeMotion.offsetX = clamped
                    swipeMotion.backdropOpacity = min(1, abs(clamped) / (pageWidth * 0.55))
                } else {
                    swipeTarget = nil
                    swipeTargetImage = nil
                    swipeMotion.backdropOpacity = 0
                    swipeMotion.offsetX = translation.width * 0.25
                }
            }
            .onEnded { value in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                    suppressArtworkAlbumTap = false
                }
                let translation = value.translation
                let predicted = value.predictedEndTranslation
                let horizontal = abs(translation.width) > abs(translation.height)
                let committed = horizontal
                    && (abs(translation.width) > 70 || abs(predicted.width) > 160)
                guard committed, let target = swipePeekTrack(next: translation.width < 0) else {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                        swipeMotion.offsetX = 0
                        swipeMotion.backdropOpacity = 0
                    }
                    swipeTarget = nil
                    swipeTargetImage = nil
                    return
                }
                let goNext = translation.width < 0
                guard !reducePlayerMotion else {
                    swipeMotion.offsetX = 0
                    swipeMotion.backdropOpacity = 0
                    swipeTarget = nil
                    swipeTargetImage = nil
                    if goNext { player.swipeToNext() } else { player.swipeToPrevious() }
                    return
                }
                swipeTrackAnimating = true
                preloadSwipeTarget(target)
                let pageWidth = swipeMotion.pageWidth > 0 ? swipeMotion.pageWidth : 520
                if playerStyle == "vinyl" {
                    // Paging: slide the container one page so the
                    // pre-rendered neighbor disc lands centered, then
                    // swap the track and recenter invisibly. A timing
                    // curve lands exactly on the page boundary at its
                    // end; a spring swapped mid-settle left a residual
                    // offset that read as a small jump at the swap.
                    withAnimation(.timingCurve(0.22, 1, 0.36, 1, duration: 0.36)) {
                        swipeMotion.offsetX = goNext ? -pageWidth : pageWidth
                        swipeMotion.backdropOpacity = 1
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.36) {
                        if goNext { player.swipeToNext() } else { player.swipeToPrevious() }
                        swipeMotion.offsetX = 0
                        preloadSwipeNeighbors()
                    }
                } else {
                    let exitX: CGFloat = goNext ? -520 : 520
                    withAnimation(.easeOut(duration: 0.22)) {
                        swipeMotion.offsetX = exitX
                        swipeMotion.backdropOpacity = 1
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) {
                        if goNext { player.swipeToNext() } else { player.swipeToPrevious() }
                        swipeMotion.offsetX = -exitX
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
                            withAnimation(.spring(response: 0.45, dampingFraction: 0.88)) {
                                swipeMotion.offsetX = 0
                            }
                        }
                    }
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + (playerStyle == "vinyl" ? 0.36 : 0.22)) {
                    Task { @MainActor in
                        // Keep the overlay until the real backdrop has loaded
                        // the same artwork; fading earlier exposes the
                        // fallback backdrop for a frame and reads as a flash.
                        for _ in 0..<40 {
                            if player.currentTrack?.id == target.id, artworkImage != nil, artworkColorsReady, artworkFullReady { break }
                            try? await Task.sleep(nanoseconds: 50_000_000)
                        }
                        // Fade between identical images: point the
                        // crossfade at the loaded artwork (already
                        // blurred for the base layer) so removing it
                        // cannot shift brightness.
                        if player.currentTrack?.id == target.id, let artworkImage {
                            swipeTargetImage = artworkImage
                        }
                        try? await Task.sleep(nanoseconds: 450_000_000)
                        // Re-align once more: the full-resolution bitmap
                        // may have replaced the preview during the hold.
                        if player.currentTrack?.id == target.id, let artworkImage {
                            swipeTargetImage = artworkImage
                        }
                        withAnimation(.easeOut(duration: 0.25)) {
                            swipeMotion.backdropOpacity = 0
                        }
                        try? await Task.sleep(nanoseconds: 250_000_000)
                        swipeTarget = nil
                        swipeTargetImage = nil
                        swipeTrackAnimating = false
                    }
                }
            }
    }

    private func swipePeekTrack(next: Bool) -> Track? {
        next ? player.swipeNextTrack : player.swipePreviousTrack
    }

    /// The centered disc after a swipe swap: the preloaded target
    /// cover fills in until the real artwork state lands, so the
    /// disc never flashes its placeholder mid-settle.
    private var vinylArtworkImage: PlatformImage? {
        if let artworkImage { return artworkImage }
        if swipeTarget?.id == player.currentTrack?.id { return swipeTargetImage }
        return nil
    }

    /// Neighbor covers load ahead of any swipe, so paging only
    /// translates already-rendered discs.
    private func preloadSwipeNeighbors() {
        let previous = player.swipePreviousTrack
        let next = player.swipeNextTrack
        if previous?.id != next?.id || previous != nil {
            Task { @MainActor in
                if let previous {
                    let image = await swipeCoverImage(for: previous)
                    if player.swipePreviousTrack?.id == previous.id { swipePrevImage = image }
                } else {
                    swipePrevImage = nil
                }
                if let next {
                    let image = await swipeCoverImage(for: next)
                    if player.swipeNextTrack?.id == next.id { swipeNextImage = image }
                } else {
                    swipeNextImage = nil
                }
            }
        }
    }

    /// Neighbor/target covers prefer the track's custom cover file,
    /// matching what the centered disc will show after the swap.
    private func swipeCoverImage(for track: Track) async -> PlatformImage? {
        if let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
            .appendingPathComponent("custom-covers/\(track.id).jpg"),
           let data = try? Data(contentsOf: url),
           let image = PlatformImage(data: data) {
            return image
        }
        guard let url = track.album.picUrl?.resizedImageURL(1536) else { return nil }
        return await ImageCache.shared.image(for: url) { _ in }
    }

    private func preloadSwipeTarget(_ track: Track) {
        guard swipeTarget?.id != track.id else { return }
        swipeTarget = track
        swipeTargetImage = nil
        swipeTargetColorsReady = false
        Task { @MainActor in
            let image = await swipeCoverImage(for: track)
            if swipeTarget?.id == track.id {
                swipeTargetImage = image
                if let image {
                    // Palette extraction is CPU work; running it on the
                    // main actor here hitched the drag that triggered it.
                    let colors = await Task.detached(priority: .utility) {
                        ArtworkPalette.extractUncached(from: image)
                    }.value
                    if swipeTarget?.id == track.id {
                        swipeTargetColors = colors
                        swipeTargetColorsReady = true
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func portraitArtworkLink(size: CGFloat, expanded: Bool) -> some View {
        if let album = player.currentTrack?.album, album.id != 0 {
            Button {
                guard !suppressArtworkAlbumTap else {
                    suppressArtworkAlbumTap = false
                    return
                }
                openTrackDestination(.album(album.id))
            } label: {
                Color.clear
                    .frame(width: size, height: size)
                    .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
            .noFocusRing()
            .accessibilityLabel("打开专辑：\(album.name)")
            .accessibilityIdentifier(expanded ? "portraitLargeArtwork" : "portraitSmallArtwork")
        } else {
            // Keep the artwork area hit-testable so the swipe gesture
            // still receives drags for tracks without an album link.
            Color.clear.frame(width: size, height: size)
                .contentShape(Rectangle())
                .accessibilityHidden(true)
        }
    }

    private var usesPortraitLyricsInterface: Bool {
        iPadPanel == .lyrics && playlistTrack == nil && player.lyrics?.isEmpty == false
    }

    private func portraitControlsWidth(availableWidth: CGFloat) -> CGFloat {
        UIDevice.current.userInterfaceIdiom == .pad
            ? max(0, availableWidth) : max(0, min(availableWidth - 16, 420))
    }

    private func portraitPlaybackControls(width: CGFloat, allowsArtwork: Bool,
                                          metrics: ControlMetrics? = nil) -> some View {
        let controlsWidth = portraitControlsWidth(availableWidth: width)
        let showsVolume = !(UIDevice.current.userInterfaceIdiom == .phone && allowsArtwork)
        return playbackControls(width: controlsWidth, animated: true, metrics: metrics,
                                showsVolume: showsVolume) {
            portraitUtilityBar(allowsArtwork: allowsArtwork)
        }
        .background {
            Color.clear.contentShape(Rectangle()).onTapGesture {}
        }
        .background {
            NowPlayingControlsTouchObserver(isEnabled: !portraitControlsCollapsed) { active in
                portraitControlsInteractionActive = active
            }
        }
        .onChange(of: portraitControlsInteractionActive) { _ in
            // Cancel the pending hide on touch-down; start a fresh idle interval
            // on release (including gesture cancellation), even after a long hold.
            registerPortraitControlsActivity()
        }
    }

    private func portraitControlLayer<Content: View>(
        offset: CGFloat, showDelay: Double, hideDelay: Double,
        @ViewBuilder content: () -> Content
    ) -> some View {
        content()
            .offset(y: portraitControlsCollapsed && !reducePlayerMotion ? offset : 0)
            .opacity(portraitControlsCollapsed ? 0 : 1)
            .animation(portraitInterfaceAnimation(duration: 0.24,
                delay: portraitControlsCollapsed ? hideDelay : showDelay), value: portraitControlsCollapsed)
    }

    private func portraitInterfaceAnimation(duration: Double, delay: Double = 0) -> Animation? {
        guard !reducePlayerMotion else { return nil }
        if #available(iOS 17, *) {
            return .smooth(duration: duration).delay(delay)
        }
        // SwiftUI's smooth spring is unavailable on the deployment target.
        return .timingCurve(0.4, 0, 0.2, 1, duration: duration).delay(delay)
    }

    private func registerPortraitControlsActivity() {
        portraitControlsActivityGeneration &+= 1
        withAnimation(portraitInterfaceAnimation(duration: 0.34)) {
            portraitControlsCollapsed = false
        }
    }

    /// Restarts the 3s idle interval without revealing collapsed controls.
    private func restartPortraitControlsIdleTimer() {
        portraitControlsActivityGeneration &+= 1
    }

    /// A tap on blank lyric space toggles the controls. Hiding by hand also
    /// works while paused; VoiceOver keeps them visible.
    private func togglePortraitControlsFromTap() {
        guard !portraitControlsCollapsed, usesPortraitLyricsInterface, !playerVoiceOverEnabled,
              !portraitControlsInteractionActive else {
            registerPortraitControlsActivity()
            return
        }
        portraitControlsActivityGeneration &+= 1
        withAnimation(portraitInterfaceAnimation(duration: 0.34)) {
            portraitControlsCollapsed = true
        }
    }

    private func setPortraitControlsVisible(_ visible: Bool) {
        if visible {
            registerPortraitControlsActivity()
        } else {
            guard player.isPlaying, usesPortraitLyricsInterface, !playerVoiceOverEnabled,
                  !portraitControlsCollapsed, !portraitControlsInteractionActive else { return }
            portraitControlsActivityGeneration &+= 1
            withAnimation(portraitInterfaceAnimation(duration: 0.34)) {
                portraitControlsCollapsed = true
            }
        }
    }

    private func portraitUtilityBar(allowsArtwork: Bool) -> some View {
        HStack(spacing: 0) {
            if allowsArtwork {
                portraitPanelButtons(allowsArtwork: allowsArtwork, distributed: true)
                portraitTrackActionButtons(distributed: true)
            } else {
                CurrentPlaybackDeviceButton()
                    .layoutPriority(-1)
                Spacer(minLength: 12)
                portraitPanelButtons(allowsArtwork: allowsArtwork)
            }
        }
    }

    private func portraitPanelButtons(allowsArtwork: Bool, distributed: Bool = false) -> some View {
        HStack(spacing: distributed ? 0 : Theme.Spacing.small) {
            iPadPanelButton("text.bubble", label: "歌曲评论", selected: iPadPanel == .comments && playlistTrack == nil) {
                if let track = player.currentTrack, iPadComments?.trackID != track.id {
                    iPadComments = SongCommentsStore(trackID: track.id)
                }
                iPadPanel = iPadPanel == .comments && playlistTrack == nil ? .lyrics : .comments
                playlistTrack = nil
            }
            .disabled(player.currentTrack == nil)
            .frame(maxWidth: distributed ? .infinity : nil)
            iPadPanelButton("list.bullet", label: "待播清单", selected: iPadPanel == .queue && playlistTrack == nil) {
                iPadPanel = iPadPanel == .queue && playlistTrack == nil ? .lyrics : .queue
                playlistTrack = nil
            }
            .frame(maxWidth: distributed ? .infinity : nil)
            iPadPanelButton("quote.bubble", label: "歌词",
                            selected: iPadPanel == .lyrics && playlistTrack == nil
                                && (!allowsArtwork || showsSingleColumnLyrics)) {
                // Only the resident page layers animate. Do not propagate
                // a layout animation into the lyric glyphs or volume slider.
                var transaction = Transaction(animation: nil)
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    portraitControlsCollapsed = false
                }
                if allowsArtwork {
                    showsSingleColumnLyrics = iPadPanel == .lyrics && playlistTrack == nil
                        ? !showsSingleColumnLyrics : true
                }
                playlistTrack = nil
                iPadPanel = .lyrics
            }
            .accessibilityValue(iPadPanel == .lyrics && playlistTrack == nil
                && (!allowsArtwork || showsSingleColumnLyrics) ? "已显示" : "已收起")
            .accessibilityHint(allowsArtwork ? "切换歌词与大封面" : "显示歌词")
            .accessibilityIdentifier("portraitLyricsToggle")
            .frame(maxWidth: distributed ? .infinity : nil)
        }
        .fixedSize(horizontal: !distributed, vertical: false)
    }

    @ViewBuilder
    private func portraitTrackActionButtons(distributed: Bool = false) -> some View {
        if let track = player.currentTrack {
            HStack(spacing: distributed ? 0 : Theme.Spacing.small) {
                Button { togglePlaylistPanel() } label: {
                    Image("PlaylistAdd")
                        .renderingMode(.template)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 22, height: 22)
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(.white.opacity(playlistTrack == nil ? 0 : 0.16))
                                .padding(3)
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.pressable)
                .accessibilityAddTraits(playlistTrack == nil ? [] : [.isSelected])
                .accessibilityLabel("添加到歌单")
                .accessibilityIdentifier("portraitAddToPlaylistButton")
                .frame(maxWidth: distributed ? .infinity : nil)
                PlayerFavoriteButton(trackID: track.id, size: 22, side: 44, tint: .white)
                    .accessibilityIdentifier("portraitFavoriteButton")
                    .frame(maxWidth: distributed ? .infinity : nil)
                NowPlayingTrackMoreMenu(track: track, onOpenDestination: openTrackDestination)
                    .frame(maxWidth: distributed ? .infinity : nil)
            }
            .fixedSize(horizontal: !distributed, vertical: false)
        }
    }

    #endif

    private var currentContentPage: NowPlayingContentPage {
        if let playlistTrack { return .playlist(playlistTrack) }
        switch iPadPanel {
        case .lyrics: return .lyrics
        case .queue: return .queue
        case .comments: return .comments
        }
    }

    private var playbackContentPanel: some View {
        playbackContentPanel(page: currentContentPage, animated: true)
    }

    /// Shows exactly one page. Only the outgoing and incoming pages take part
    /// in a switch; nothing else is mounted underneath.
    private func playbackContentPanel(page: NowPlayingContentPage, animated: Bool) -> some View {
        ZStack {
            switch page {
            case .playlist(let track):
                NowPlayingAddToPlaylistColumn(track: track) { playlistTrack = nil }
                    .id(track.id)
                    .transition(.opacity)
            case .comments:
                if let track = player.currentTrack, let comments = iPadComments,
                   comments.trackID == track.id {
                    SongCommentsColumn(track: track, model: comments)
                        .id(track.id)
                        .transition(.opacity)
                }
            case .queue:
                IOSInlinePlaybackQueueView()
                    .transition(.opacity)
            case .lyrics:
                lyricsPanelContent
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(animated ? .easeInOut(duration: 0.24) : nil, value: page)
    }

    @ViewBuilder
    private var lyricsPanelContent: some View {
        if hasLyricsColumn || player.lyrics?.isInstrumental == true {
            lyricsColumn
        } else {
            VStack(spacing: Theme.Spacing.control) {
                Image(systemName: "quote.bubble")
                    .font(.system(size: 32, weight: .light))
                Text("暂无歌词")
                    .font(.subheadline)
            }
            .foregroundStyle(.white.opacity(0.5))
        }
    }

    private func iPadRegularLayout(size: CGSize) -> some View {
        #if os(macOS)
        let allowsHidingVolume = true
        #else
        let allowsHidingVolume = false
        #endif
        // Cover, controls and gaps are solved together so tall viewports
        // scale and center the column instead of leaving a hole above the footer.
        let plan = NowPlayingSplitColumnPlan(size: size, metadataHeight: iPadMetadataHeight,
                                             allowsHidingVolume: allowsHidingVolume)
        let layout = plan.geometry
        let footerHeight = plan.footerHeight
        return HStack(spacing: 0) {
            playbackControlColumn(plan: plan, columnWidth: layout.halfWidth,
                                  onAddToPlaylist: togglePlaylistPanel)
                .frame(height: layout.contentHeight, alignment: .top)
            VStack(spacing: Theme.Spacing.small) {
                playbackContentPanel
                    .environment(\.nowPlayingFlushPanelEdges, true)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                HStack {
                    Spacer(minLength: 0)
                    splitLyricsAnnotationButtons
                }
                .frame(height: footerHeight, alignment: .bottom)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("splitPlayerRightFooter")
            }
            .frame(width: layout.panelWidth, height: layout.contentHeight)
            .padding(.trailing, layout.horizontalInset)
        }
        .frame(width: size.width, height: layout.contentHeight, alignment: .top)
        .padding(.top, layout.top)
        .padding(.bottom, layout.verticalInset)
        .frame(width: size.width, height: size.height, alignment: .top)
    }

    #if os(iOS)
    /// iPhone landscape: the left column only carries the artwork and song
    /// actions; the right column mirrors portrait, with the playback controls
    /// floating over the lyrics and fading out after 3s of inactivity.
    private func phoneRegularLayout(size: CGSize) -> some View {
        // Same split rules as iPad and Mac: the halves meet at the centered
        // handle, and the cover keeps equal margins on both sides.
        let metadataSpacing: CGFloat = 14
        func geometry(reserving reserved: CGFloat) -> NowPlayingSplitGeometry {
            NowPlayingSplitGeometry(size: size, reservedLeftHeight: reserved,
                                    handleWidth: NowPlayingPresentationMetrics.indicatorWidth,
                                    handleToContentSpacing: 16,
                                    preferredHorizontalInset: 20)
        }
        // Content height does not depend on the reserved height.
        let contentHeight = geometry(reserving: 0).contentHeight
        // Landscape height is scarce; size the controls by height so the
        // lyrics keep a usable band while the controls are showing.
        let metrics = ControlMetrics(scale: min(1, max(0.72, contentHeight * 0.62 / 280)))
        // The song row shares its center line with the right column's bottom
        // utility bar (device, comments, queue, lyrics), so the playlist and
        // favorite buttons sit level with them. A taller row may reach into
        // the bottom inset rather than shrink the cover.
        let rowBottomInset = max(-geometry(reserving: 0).verticalInset,
                                 (metrics.utilityHeight - iPadMetadataHeight) / 2)
        let rowHeight = iPadMetadataHeight + metadataSpacing + rowBottomInset
        let layout = geometry(reserving: rowHeight)
        let leftWidth = layout.halfWidth
        let rightWidth = layout.panelWidth
        let isVinyl = playerStyle == "vinyl"
        let coverSize = max(0, min(layout.playerWidth, isVinyl ? contentHeight : contentHeight - rowHeight))
        let content = HStack(spacing: 0) {
            VStack(spacing: 0) {
                if isVinyl {
                    VinylArtworkView(image: vinylArtworkImage, isPlaying: player.isPlaying,
                                     duration: player.duration,
                                     discScale: 0.935, verticalOffset: 0, tonearmScale: 0.87, tonearmPivotXOffset: 0.04,
                                     motion: swipeMotion,
                                     previousImage: swipePrevImage, nextImage: swipeNextImage,
                                     spinResetID: player.currentTrack?.id, isBuffering: player.isBuffering)
                        .frame(width: coverSize, height: coverSize)
                        .accessibilityIdentifier("landscapePlayerArtwork")
                } else {
                    artworkView(size: coverSize)
                        .modifier(SwipeMotionOffset(motion: swipeMotion, enabled: true))
                        .accessibilityIdentifier("landscapePlayerArtwork")
                    Spacer(minLength: metadataSpacing)
                    NowPlayingTrackInfoRow(onOpenDestination: openTrackDestination,
                                           largeMetadata: true, movesMoreToDeviceRow: true,
                                           showsMoreBesideFavorite: true,
                                           onAddToPlaylist: togglePlaylistPanel)
                        .frame(width: coverSize, height: iPadMetadataHeight)
                        .offset(y: -rowBottomInset)
                }
            }
            .frame(width: leftWidth, height: contentHeight)
            .highPriorityGesture(swipeTrackGesture)

            Group {
                if isVinyl, iPadPanel == .lyrics, playlistTrack == nil {
                    vinylLandscapeColumn(width: rightWidth, metrics: metrics)
                } else {
                    landscapeLyricsColumn(width: rightWidth, metrics: metrics)
                }
            }
                .frame(width: rightWidth, height: contentHeight)
                .padding(.trailing, layout.horizontalInset)
        }
        .frame(width: size.width, height: contentHeight, alignment: .top)
        .padding(.top, layout.top)
        .padding(.bottom, layout.verticalInset)
        .frame(width: size.width, height: size.height, alignment: .top)
        .background {
            // All blank page space, including the margins and safe-area
            // edges, toggles the controls like blank lyric space. The
            // artwork, buttons and lyric lines keep their own taps.
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture { togglePortraitControlsFromTap() }
                .ignoresSafeArea()
                .accessibilityHidden(true)
        }
        .accessibilityIdentifier("landscapeNowPlaying")
        return portraitControlsAutoHide(content, showsArtwork: false)
    }

    /// Vinyl landscape: metadata and the three-line lyric preview above the
    /// same playback controls as portrait. While the controls are hidden,
    /// the preview grows to six lines and the metadata block centers.
    private func vinylLandscapeColumn(width: CGFloat, metrics: ControlMetrics) -> some View {
        let controlsWidth = width + 16
        let collapsed = portraitControlsCollapsed
        return ZStack(alignment: .bottom) {
            VStack(spacing: 0) {
                if collapsed {
                    Spacer(minLength: 0)
                }
                NowPlayingTrackInfoRow(
                    onOpenDestination: openTrackDestination,
                    metadataOnly: true,
                    largeMetadata: true,
                    usesPortraitHeaderSizing: true,
                    subtitleFontOverride: .system(size: 22.5),
                    titleFontOverride: .system(size: 30, weight: .semibold)
                )
                .frame(width: controlsWidth, alignment: .center)
                .frame(minHeight: iPadMetadataHeight)
                .fixedSize(horizontal: false, vertical: true)
                .modifier(SwipeMetaVisibility(motion: swipeMotion, animating: swipeTrackAnimating))
                PortraitLyricPreview(lineCount: collapsed ? 6 : 3, fontScale: 1.5)
                    .frame(width: controlsWidth, height: collapsed ? 243 : 120)
                    .padding(.top, 10)
                    .modifier(SwipeMetaVisibility(motion: swipeMotion, animating: swipeTrackAnimating))
                Spacer(minLength: 0)
            }
            .frame(maxHeight: .infinity)
            portraitPlaybackControls(width: controlsWidth, allowsArtwork: true, metrics: metrics)
                .background {
                    GeometryReader { controls in
                        Color.clear.preference(key: PortraitControlsHeightKey.self, value: controls.size.height)
                    }
                }
                // Hidden controls must not swallow the tap that brings them back.
                .allowsHitTesting(!portraitControlsCollapsed)
                .accessibilityHidden(portraitControlsCollapsed)
        }
        .animation(portraitInterfaceAnimation(duration: 0.34), value: portraitControlsCollapsed)
    }

    private func landscapeLyricsColumn(width: CGFloat, metrics: ControlMetrics) -> some View {
        // portraitControlsWidth subtracts 16pt on iPhone; add it back so the
        // controls span the whole column.
        let controlsWidth = width + 16
        let showsFullControls = iPadPanel == .lyrics && playlistTrack == nil
        return ZStack(alignment: .bottom) {
            playbackContentPanel
                .environment(\.nowPlayingLyricsInterface, usesPortraitLyricsInterface ? NowPlayingLyricsInterface(
                    isVisible: !portraitControlsCollapsed,
                    bottomOverlayHeight: portraitControlsHeight,
                    onVisibilityChange: { setPortraitControlsVisible($0) },
                    onInteraction: togglePortraitControlsFromTap
                ) : nil)
                .padding(.bottom, usesPortraitLyricsInterface ? 0 : portraitControlsHeight)
                .environment(\.nowPlayingFlushPanelEdges, true)
                .overlay(alignment: .bottomTrailing) {
                    if iPadPanel == .lyrics && playlistTrack == nil {
                        iPadLyricsAnnotationButtons
                            .offset(y: portraitControlsCollapsed ? 64 : -portraitControlsHeight)
                            .scaleEffect(portraitControlsCollapsed ? 0.82 : 1)
                            .opacity(portraitControlsCollapsed ? 0 : 1)
                            .allowsHitTesting(!portraitControlsCollapsed)
                            .accessibilityHidden(portraitControlsCollapsed)
                            .animation(portraitInterfaceAnimation(duration: 0.24,
                                delay: portraitControlsCollapsed ? 0.10 : 0), value: portraitControlsCollapsed)
                    }
                }

            // Playlist, comments and queue panels keep only the bottom bar, as in portrait.
            Group {
                if showsFullControls {
                    portraitPlaybackControls(width: controlsWidth, allowsArtwork: false, metrics: metrics)
                } else {
                    portraitUtilityBar(allowsArtwork: false)
                        .frame(width: portraitControlsWidth(availableWidth: controlsWidth),
                               height: metrics.utilityHeight)
                }
            }
            .background {
                GeometryReader { controls in
                    Color.clear.preference(key: PortraitControlsHeightKey.self, value: controls.size.height)
                }
            }
            .allowsHitTesting(!showsFullControls || !portraitControlsCollapsed)
            .accessibilityHidden(showsFullControls && portraitControlsCollapsed)
        }
    }
    #endif

    private func lyricsPanelSelected(singleColumn: Bool) -> Bool {
        #if os(macOS)
        return iPadPanel == .lyrics && playlistTrack == nil
            && (!singleColumn || showLyricsOnMobile)
        #else
        return iPadPanel == .lyrics && playlistTrack == nil
        #endif
    }

    private func playbackPanelButtons(singleColumn: Bool = false) -> some View {
        HStack(spacing: Theme.Spacing.small) {
                iPadPanelButton("text.bubble", label: "歌曲评论", selected: iPadPanel == .comments && playlistTrack == nil) {
                    if let track = player.currentTrack, iPadComments?.trackID != track.id {
                        iPadComments = SongCommentsStore(trackID: track.id)
                    }
                    iPadPanel = iPadPanel == .comments && playlistTrack == nil ? .lyrics : .comments
                    playlistTrack = nil
                }
                .disabled(player.currentTrack == nil)
                iPadPanelButton("list.bullet", label: "播放队列", selected: iPadPanel == .queue && playlistTrack == nil) {
                    iPadPanel = iPadPanel == .queue && playlistTrack == nil ? .lyrics : .queue
                    playlistTrack = nil
                }
                iPadPanelButton("quote.bubble", label: "歌词", selected: lyricsPanelSelected(singleColumn: singleColumn)) {
                    #if os(macOS)
                    // A second tap returns the single-column player to its large artwork.
                    showLyricsOnMobile = singleColumn ? !lyricsPanelSelected(singleColumn: true) : true
                    #else
                    showLyricsOnMobile = true
                    #endif
                    playlistTrack = nil
                    iPadPanel = .lyrics
                }
        }
    }

    private var splitLyricsAnnotationButtons: some View {
        HStack(spacing: Theme.Spacing.small) {
            if iPadPanel == .lyrics && playlistTrack == nil {
                lyricsAnnotationButtonContents
            }
        }
        .frame(height: 44)
        .accessibilityIdentifier("splitLyricsAnnotationControls")
    }

    private func togglePlaylistPanel() {
        playlistTrack = playlistTrack == nil ? player.currentTrack : nil
    }

    private var iPadLyricsAnnotationButtons: some View {
        VStack(spacing: Theme.Spacing.small) {
            lyricsAnnotationButtonContents
        }
    }

    @ViewBuilder
    private var lyricsAnnotationButtonContents: some View {
        if hasLyricsRomaji {
            iPadPanelButton("", label: "罗马音",
                            selected: settings.lyricsAnnotation == .romaji,
                            customIcon: Image("LyricsRomaji").renderingMode(.template)) {
                settings.lyricsAnnotation = settings.lyricsAnnotation == .romaji ? .off : .romaji
            }
            .accessibilityValue(settings.lyricsAnnotation == .romaji ? "已显示" : "已隐藏")
            .accessibilityHint("切换罗马音的显示")
            .accessibilityIdentifier("iPadLyricsRomajiButton")
        }
        if hasLyricsTranslation {
            iPadPanelButton("translate", label: "歌词翻译",
                            selected: settings.showLyricsTranslation,
                            customIcon: Image("LyricsLanguages").renderingMode(.template)) {
                settings.showLyricsTranslation.toggle()
            }
            .accessibilityValue(settings.showLyricsTranslation ? "已显示" : "已隐藏")
            .accessibilityHint("切换歌词翻译的显示")
            .accessibilityIdentifier("iPadLyricsTranslationButton")
        }
    }

    private var hasLyricsRomaji: Bool {
        player.lyrics?.lines.contains { line in
            guard let romaji = line.romaji else { return false }
            return !romaji.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        } == true
    }

    private var hasLyricsTranslation: Bool {
        player.lyrics?.lines.contains { line in
            guard let translation = line.translation else { return false }
            return !translation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        } == true
    }

    private func iPadPanelButton(_ icon: String, label: String, selected: Bool,
                                 customIcon: Image? = nil,
                                 action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Group {
                if let customIcon {
                    customIcon.resizable()
                        .scaledToFit()
                        .frame(width: 28, height: 20)
                } else {
                    Image(systemName: icon)
                        .font(.system(size: 20, weight: .medium))
                }
            }
                .foregroundStyle(.white.opacity(selected ? 1 : 0.65))
                .frame(width: 44, height: 44)
                .background {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(.white.opacity(selected ? 0.16 : 0))
                        .padding(3)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .animation(reducePlayerMotion ? nil : .easeInOut(duration: 0.2), value: selected)
        .accessibilityLabel(label)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    private func playbackControlColumn(plan: NowPlayingSplitColumnPlan, columnWidth: CGFloat,
                                       onAddToPlaylist: (() -> Void)? = nil) -> some View {
        let controlsWidth = plan.controlsWidth
        let trackHeight = 7 * min(1.1, plan.scale)
        return VStack(spacing: 0) {
            Color.clear.frame(height: plan.topPadding)
            artworkView(size: plan.coverSize)
                .accessibilityIdentifier("splitPlayerArtwork")
                .padding(.bottom, plan.artworkGap)
            VStack(spacing: 0) {
                NowPlayingTrackInfoRow(onOpenDestination: openTrackDestination,
                                       largeMetadata: true, movesMoreToDeviceRow: true,
                                       showsMoreBesideFavorite: true,
                                       metadataScale: plan.scale * iPadMetadataHeight
                                           / NowPlayingSplitColumnPlan.baseMetadataHeight,
                                       onAddToPlaylist: onAddToPlaylist)
                    .frame(height: plan.metadataHeight)
                    .padding(.bottom, plan.metadataGap)
                NowPlayingScrubber(showsRemainingTime: true, rowHeight: plan.progressHeight,
                                   trackHeight: trackHeight)
                    .padding(.bottom, plan.progressGap)
                PlayerTransportControls(width: controlsWidth, height: plan.transportHeight,
                                        maxGlyphScale: plan.scale)
                if plan.showsVolume {
                    volumeControl(rowHeight: plan.volumeHeight, trackHeight: trackHeight)
                        .padding(.top, plan.transportGap)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(width: controlsWidth)
            Spacer(minLength: NowPlayingSplitColumnPlan.minimumFooterGap)
            HStack {
                CurrentPlaybackDeviceButton()
                    .layoutPriority(-1)
                Spacer(minLength: 0)
                playbackPanelButtons()
            }
            .frame(width: controlsWidth, height: 44)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("splitPlayerLeftFooter")
        }
        .frame(width: columnWidth)
    }

    private func volumeControl(rowHeight: CGFloat,
                               trackHeight: CGFloat = NowPlayingSliderStyle.trackHeight) -> some View {
        HStack(spacing: Theme.Spacing.control) {
            Image(systemName: "speaker.fill").font(.system(size: 13))
            #if os(iOS) && !targetEnvironment(simulator)
            IOSSystemVolumeSlider(trackHeight: trackHeight, showsLevelIcon: true).frame(height: rowHeight)
            #else
            // The simulator has no system volume route (MPVolumeView shows
            // "No Volume Available"), so drive the in-app gain there instead.
            PlayerSlider(fraction: Double(player.volume), trackHeight: trackHeight,
                         onChanged: { player.volume = Float($0) },
                         onEnded: { player.volume = Float($0) })
                .frame(height: rowHeight)
            PlayerVolumeIcon(volume: Double(player.volume))
            #endif
        }
        .foregroundStyle(.white.opacity(0.6))
        .frame(height: rowHeight)
    }

    private func desktopRegularLayout(size: CGSize) -> some View {
        iPadRegularLayout(size: size)
    }

    private func compactLayout(size: CGSize) -> some View {
        let width = max(0, min(size.width - 64, 420))
        let artworkDim = max(0, min(width, size.height - 420))
        let metrics = ControlMetrics(width: width)
        let showsContentPanel = showLyricsOnMobile || playlistTrack != nil || iPadPanel != .lyrics
        return VStack(spacing: Theme.Spacing.small) {
            if showsContentPanel {
                singleColumnTrackHeader(width: width)
                playbackContentPanel
                    .environment(\.nowPlayingFlushPanelEdges, true)
                    .frame(maxHeight: .infinity)
            } else {
                artworkView(size: artworkDim)
                    .frame(maxHeight: .infinity)
            }
            if !showsContentPanel {
                NowPlayingTrackInfoRow(onOpenDestination: openTrackDestination,
                                       largeMetadata: true, usesPortraitHeaderSizing: true,
                                       movesMoreToDeviceRow: true, showsMoreBesideFavorite: true,
                                       onAddToPlaylist: togglePlaylistPanel)
            }
            NowPlayingScrubber(showsRemainingTime: true, rowHeight: metrics.progressHeight,
                               trackHeight: metrics.trackHeight)
                .frame(width: width)
            PlayerTransportControls(width: width)
            volumeControl(rowHeight: metrics.volumeHeight, trackHeight: metrics.trackHeight)
            HStack {
                CurrentPlaybackDeviceButton(showsName: false)
                Spacer()
                playbackPanelButtons(singleColumn: true)
            }
        }
        .frame(width: width)
        .padding(.top, 34)
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Views

    private func artworkView(size: CGFloat, cornerRadius: CGFloat? = nil) -> some View {
        Group {
            if let album = player.currentTrack?.album, album.id != 0, !album.name.isEmpty {
                Button {
                    openTrackDestination(.album(album.id))
                } label: {
                    artworkSurface(size: size, cornerRadius: cornerRadius)
                }
                .buttonStyle(.plain)
                .noFocusRing()
                .accessibilityLabel("打开专辑：\(album.name)")
            } else {
                artworkSurface(size: size, cornerRadius: cornerRadius)
            }
        }
    }

    private func artworkSurface(size: CGFloat, cornerRadius: CGFloat? = nil) -> some View {
        ZStack {
            Rectangle()
                .fill(.white.opacity(0.06))
                .overlay(
                    Image(systemName: "music.note")
                        .font(.system(size: 48, weight: .light))
                        .foregroundStyle(.white.opacity(0.3))
                )
            if let artworkImage {
                Color.clear.overlay {
                    Image(platformImage: artworkImage)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                }
                .transition(.opacity)
            }
        }
        .clipped()
        .modifier(PlayerArtworkFrame(size: size, style: .detail, cornerRadius: cornerRadius))
        .shadow(color: .black.opacity(0.45), radius: 36, y: 18)
        .animation(.easeIn(duration: 0.25), value: artworkImage != nil)
        .scaleEffect(player.isPlaying ? 1 : 0.95)
        .animation(AppAnimation.bouncy, value: player.isPlaying)
    }

    // MARK: - Lyrics column

    @ViewBuilder
    private var lyricsColumn: some View {
        if let lyrics = player.lyrics, !lyrics.isEmpty {
            AppleMusicLyricsColumn(lyrics: lyrics)
                .id(player.currentTrack?.id)
        } else if player.lyrics?.isInstrumental == true {
            VStack(spacing: 10) {
                Image(systemName: "music.quarternote.3")
                    .font(.system(size: 36, weight: .light))
                    .foregroundStyle(.white.opacity(0.4))
                Text("纯音乐，请欣赏")
                    .font(.system(size: 15))
                    .foregroundStyle(.white.opacity(0.6))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if player.lyrics != nil {
            Text("暂无歌词")
                .foregroundStyle(.white.opacity(0.6))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(spacing: Theme.Spacing.control) {
                #if os(iOS)
                if player.lyricsLoadFailed {
                    Text("歌词加载失败")
                        .foregroundStyle(.white.opacity(0.6))
                    Button("重新加载") {
                        Task { await player.loadCurrentLyricsIfNeeded() }
                    }
                    .buttonStyle(.bordered)
                    .tint(.white)
                } else {
                    ProgressView().controlSize(.small).tint(.white)
                }
                #else
                ProgressView().controlSize(.small).tint(.white)
                #endif
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }


}


/// The main lyric line. Renders karaoke-style per-character highlighting from
/// verbatim (`yrc`) timings, driven live by the player, when the line is active
/// and verbatim data exists; otherwise a plain line.
///
/// Whether the line carries furigana is `LyricText`'s decision; the wipe is
/// handed down as per-character opacity so it reads the same either way.
struct LyricMainText: View {
    let line: LyricLine
    let isActive: Bool
    let size: CGFloat
    let weight: Font.Weight
    let verbatim: Bool
    var inactiveOpacity: Double = 0.45

    var body: some View {
        let words = line.words ?? []
        let karaoke = isActive && verbatim && !words.isEmpty
        // The same static typesetting owns row geometry in both modes. Per-
        // frame karaoke drawing is an overlay and cannot resize the scroll rows.
        LyricText(
            line: line, size: size, weight: weight,
            color: .white.opacity(isActive ? 1 : (verbatim ? min(inactiveOpacity, 0.25) : inactiveOpacity))
        )
        .opacity(karaoke ? 0 : 1)
        .overlay(alignment: .topLeading) {
            if karaoke {
                ActiveKaraokeLyricText(line: line, words: words, size: size, weight: weight)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .accessibilityRepresentation { Text(line.text.isEmpty ? "♪" : line.text) }
    }

    /// One opacity per character of `line.text`: sung characters are bright,
    /// the current one fades in, unsung stay dim.
    static func alphas(for line: LyricLine, words: [LyricWord], at time: TimeInterval) -> [Double] {
        let syllables = words.map {
            LyricSyllable(text: $0.text, startTime: $0.start, endTime: $0.end)
        }
        let timing = TimedLyricTextBuilder.attributes(from: syllables)
        let alphas = timing.map {
            let progress = LyricHighlightRevealProgress.progress(
                playbackTime: time, timing: $0, detectionMode: .character,
                durationThreshold: 0.95)
            return 0.28 + 0.72 * progress
        }
        let joined = words.map(\.text).joined()
        guard joined.count != line.text.count else { return alphas }
        let leading = joined.count - joined.drop(while: \.isWhitespace).count
        return Array(alphas.dropFirst(leading).prefix(line.text.count))
    }
}

private struct ActiveKaraokeLyricText: View {
    let line: LyricLine
    let words: [LyricWord]
    let size: CGFloat
    let weight: Font.Weight
    var alignment: NSTextAlignment = .left
    @EnvironmentObject private var player: PlayerService
    @ObservedObject private var cursor = PlayerService.shared.lyricsCursor
    @ObservedObject private var windowVisibility = MainWindowVisibility.shared
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.nowPlayingLyricsPresented) private var lyricsPresented

    private var allowsAnimation: Bool {
        #if os(iOS)
        // KaraokeLineView suspends on didEnterBackground and resumes on
        // didBecomeActive itself. On iPadOS 16 the scenePhase environment
        // inside the equatable lyric row stays `.background` after returning,
        // which froze the active line's wipe.
        return true
        #else
        // A visible Mac window keeps singing when another app takes focus.
        return scenePhase != .background
        #endif
    }

    var body: some View {
        // Native display-link drawing on iOS too: SwiftUI never receives a
        // playback tick or re-lays out LazyVStack during a karaoke wipe.
        KaraokeLyricLine(
            line: line, words: words, size: size, weight: weight,
            alignment: alignment,
            playing: lyricsPresented && player.isPlaying && windowVisibility.isVisible && allowsAnimation
        )
        .padding(-8) // Native drawing reserves room for glow and lifted ascenders.
        .id(cursor.seekRevision)
    }
}

private struct PortraitLyricPreview: View {
    @EnvironmentObject private var player: PlayerService
    @ObservedObject private var cursor = PlayerService.shared.lyricsCursor
    var lineCount = 3
    var fontScale: CGFloat = 1

    var body: some View {
        VStack(spacing: 6) {
            if let lyrics = player.lyrics, !lyrics.lines.isEmpty {
                let active = cursor.activeIndex
                    ?? lyrics.activeIndex(at: player.progress - player.lyricsTimeOffset)
                    ?? 0
                let start = min(max(active - (lineCount - 1) / 2, 0),
                                max(lyrics.lines.count - lineCount, 0))
                ForEach(0..<lineCount, id: \.self) { slot in
                    let index = start + slot
                    if index == active, index < lyrics.lines.count,
                       let words = lyrics.lines[index].words, !words.isEmpty {
                        ActiveKaraokeLyricText(line: lyrics.lines[index], words: words,
                                               size: 17 * fontScale, weight: .semibold,
                                               alignment: .center)
                            .frame(maxWidth: .infinity, minHeight: 22 * fontScale)
                    } else {
                        // Same fade as the classic lyrics column: played
                        // lines sit at 0.30, upcoming lines step down from
                        // 0.525, with a matching blur by distance.
                        let distance = index - active
                        let fade = index == active ? 1.0
                            : (distance < 0 ? 0.30 : max(0.30, 0.58 - Double(abs(distance)) * 0.055))
                        Text(index < lyrics.lines.count ? lyrics.lines[index].text : " ")
                            .font(.system(size: (index == active ? 17 : 15) * fontScale,
                                          weight: index == active ? .semibold : .regular))
                            .foregroundStyle(.white.opacity(fade))
                            .blur(radius: index == active ? 0 : min(3.5, CGFloat(abs(distance)) * 0.65))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .frame(maxWidth: .infinity, minHeight: 22 * fontScale)
                    }
                }
            } else {
                Color.clear.frame(height: (CGFloat(lineCount) * 28 - 6) * fontScale)
            }
        }
        .multilineTextAlignment(.center)
        .accessibilityHidden(true)
    }
}

// MARK: - Track info row

private struct NowPlayingTrackInfoRow: View {
    @EnvironmentObject private var player: PlayerService
    @EnvironmentObject private var account: AccountStore
    @Environment(\.playlistPanelSelected) private var playlistPanelSelected
    @State private var showAddToPlaylist = false
    let onOpenDestination: (Destination) -> Void
    var metadataOnly = false
    var actionsOnly = false
    var largeMetadata = false
    var usesPortraitHeaderSizing = false
    var showsActions = true
    var movesMoreToDeviceRow = false
    var showsMoreBesideFavorite = false
    var metadataWidth: CGFloat? = nil
    /// Vinyl mode sets the artist line to the lyric preview's size.
    var subtitleFontOverride: Font? = nil
    var titleFontOverride: Font? = nil
    /// Split player: metadata text follows the cover scale (Dynamic Type included).
    var metadataScale: CGFloat? = nil
    var onAddToPlaylist: (() -> Void)? = nil

    private var titleFont: Font {
        if let titleFontOverride { return titleFontOverride }
        if let metadataScale { return .system(size: 17 * metadataScale, weight: .semibold) }
        return usesPortraitHeaderSizing ? .title3.weight(.semibold) : (largeMetadata ? Theme.Typography.cardTitle : Theme.Typography.trackTitle)
    }

    private var subtitleFont: Font {
        if let subtitleFontOverride { return subtitleFontOverride }
        if let metadataScale { return .system(size: 15 * metadataScale) }
        return usesPortraitHeaderSizing ? .title3 : Theme.Typography.secondary
    }

    var body: some View {
        Group {
            if metadataOnly {
                metadata(alignment: .center, textAlignment: .center)
                    .padding(.horizontal, 48)
            } else if actionsOnly {
                if let track = player.currentTrack {
                    HStack {
                        favoriteButton(for: track)
                        Spacer()
                        NowPlayingTrackMoreMenu(track: track, onOpenDestination: onOpenDestination)
                    }
                }
            } else {
                HStack(spacing: Theme.Spacing.small) {
                    metadata(alignment: .leading, textAlignment: .leading)
                        .frame(width: metadataWidth, alignment: .leading)
                        .clipped()
                        .frame(maxWidth: .infinity, alignment: .leading)

                    if showsActions, let track = player.currentTrack {
                        if movesMoreToDeviceRow {
                            addToPlaylistButton
                        }
                        favoriteButton(for: track)
                        if !movesMoreToDeviceRow || showsMoreBesideFavorite {
                            NowPlayingTrackMoreMenu(track: track, onOpenDestination: onOpenDestination)
                        }
                    }
                }
            }
        }
        .sheet(isPresented: $showAddToPlaylist) {
            if let track = player.currentTrack {
                AddToPlaylistSheet(track: track)
            }
        }
    }

    private func metadata(
        alignment: HorizontalAlignment,
        textAlignment: TextAlignment
    ) -> some View {
        VStack(alignment: alignment, spacing: usesPortraitHeaderSizing ? 2 : Theme.Spacing.tight) {
            HStack(spacing: 6) {
                Text(player.currentTrack?.name ?? "")
                    .font(titleFont)
                    .foregroundStyle(.white)
                    .lineLimit(1)
            }
            if let track = player.currentTrack {
                NowPlayingTrackDestinationLinks(
                    track: track,
                    font: subtitleFont,
                    color: .white.opacity(0.62),
                    onOpenDestination: onOpenDestination
                )
            }
        }
        .multilineTextAlignment(textAlignment)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("immersiveTrackMetadata")
    }

    private var addToPlaylistButton: some View {
        Button {
            if let onAddToPlaylist { onAddToPlaylist() }
            else { showAddToPlaylist = true }
        } label: {
            Image("PlaylistAdd")
                .renderingMode(.template)
                .resizable()
                .scaledToFit()
                .frame(width: 22, height: 22)
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .background {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(.white.opacity((playlistPanelSelected || showAddToPlaylist) ? 0.16 : 0))
                        .padding(3)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .accessibilityAddTraits((playlistPanelSelected || showAddToPlaylist) ? .isSelected : [])
        .accessibilityLabel("添加到歌单")
        .accessibilityIdentifier("iPadAddToPlaylistButton")
    }

    private func favoriteButton(for track: Track) -> some View {
        PlayerFavoriteButton(trackID: track.id, size: 22, side: 44, tint: .white)
            .accessibilityIdentifier("immersiveFavoriteButton")
    }
}

struct NowPlayingTrackMoreMenu: View {
    @EnvironmentObject private var player: PlayerService
    let track: Track
    var tint: Color = .white.opacity(0.88)
    var accessibilityID = "immersiveMoreMenu"
    var showsLyricsAdjustment = true
    var showsPlaybackControls = false
    var showsPlaybackPanels = false
    var usesPortraitStyle = true
    var onAddToPlaylist: (() -> Void)? = nil
    var onOpenDestination: ((Destination) -> Void)? = nil
    @EnvironmentObject private var account: AccountStore

    #if os(iOS)
    @AppStorage("playerStyle") private var playerStyle = "vinyl"
    @AppStorage("playerBackground") private var playerBackground = "artwork"
    @AppStorage("playerBackgroundCustomVersion") private var playerBackgroundCustomVersion = 0
    @AppStorage("customCoverVersion") private var customCoverVersion = 0
    @AppStorage("playerKeepScreenAwake") private var keepScreenAwake = false
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @State private var showsMorePopover = false
    @State private var morePanel: MorePanel = .root
    @ObservedObject private var downloads = DownloadManager.shared
    @State private var downloadQualities: [AudioQualityOption] = []
    @State private var downloadQualitiesLoading = false
    @State private var showsPhotoPicker = false
    @State private var photoPickerPurpose = "background"
    @State private var photoPickerItem: PhotosPickerItem?
    #endif

    #if os(macOS)
    @EnvironmentObject private var settings: SettingsManager
    @State private var showsMorePopover = false
    #endif

    var body: some View {
        #if os(macOS)
        Button { showsMorePopover.toggle() } label: {
            moreButtonLabel
        }
        .buttonStyle(.pressable)
        .popover(isPresented: $showsMorePopover, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
                if showsPlaybackPanels {
                    Button {
                        player.activePanel = player.activePanel == .lyrics ? nil : .lyrics
                        showsMorePopover = false
                    } label: { Label("歌词", systemImage: "quote.bubble") }
                    Button {
                        settings.showDesktopLyrics.toggle()
                        showsMorePopover = false
                    } label: { Label("桌面歌词", systemImage: "inset.filled.bottomthird.square") }
                    Button {
                        player.activePanel = player.activePanel == .queue ? nil : .queue
                        showsMorePopover = false
                    } label: { Label("播放列表", systemImage: "list.bullet") }
                    .disabled(player.isFMMode)
                    Divider()
                }
                menuContents
            }
            .padding(12)
            .frame(width: 286)
            .buttonStyle(LyricsMoreMenuRowStyle())
            // Submenus reuse the row button style so they match the other rows.
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .labelStyle(.titleAndIcon)
        }
        .accessibilityLabel("更多操作")
        .accessibilityIdentifier(accessibilityID)
        #else
        Button { morePanel = .root; showsMorePopover = true } label: {
            moreButtonLabel
        }
        .buttonStyle(.pressable)
        .frame(width: 44, height: 44)
        .contentShape(Rectangle())
        .accessibilityLabel("更多操作")
        .accessibilityIdentifier(accessibilityID)
        .popover(isPresented: $showsMorePopover, arrowEdge: .bottom) {
            morePanelView
                .compactAdaptationNone()
        }
        .photosPicker(isPresented: $showsPhotoPicker, selection: $photoPickerItem, matching: .images)
        .onChange(of: photoPickerItem) { item in
            guard let item else { return }
            let purpose = photoPickerPurpose
            Task {
                guard let data = try? await item.loadTransferable(type: Data.self),
                      let image = PlatformImage(data: data),
                      let jpeg = image.jpegData(compressionQuality: 0.85),
                      let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
                if purpose == "cover" {
                    let directory = documents.appendingPathComponent("custom-covers", isDirectory: true)
                    try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                    try? jpeg.write(to: directory.appendingPathComponent("\(track.id).jpg"), options: .atomic)
                    customCoverVersion += 1
                    NowPlayingManager.shared.refreshArtwork(for: track)
                } else {
                    try? jpeg.write(to: documents.appendingPathComponent("player-background.jpg"), options: .atomic)
                    playerBackground = "custom"
                    playerBackgroundCustomVersion += 1
                }
            }
        }
        #endif
    }

    #if os(iOS)
    private var customCoverURL: URL? {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
            .appendingPathComponent("custom-covers/\(track.id).jpg")
    }

    private var hasCustomCover: Bool {
        _ = customCoverVersion
        guard let customCoverURL else { return false }
        return FileManager.default.fileExists(atPath: customCoverURL.path)
    }
    #endif

    private var moreButtonLabel: some View {
        Image(systemName: "ellipsis")
            .font(usesPortraitStyle ? .title3.weight(.semibold) : .system(size: 22, weight: .medium))
            .foregroundStyle(usesPortraitStyle ? .white : tint)
            .frame(width: usesPortraitStyle ? 40 : 44, height: usesPortraitStyle ? 40 : 44)
            .contentShape(Circle())
    }

    #if os(iOS)
    private enum MorePanel {
        case root, lyricsSource, sleepTimer, playerStyle, background, artists, downloadQuality
    }

    /// Menu-style popup: the root panel lists the complete directory, and
    /// grouped entries open a second-level panel instead of a system menu
    /// that truncates the list.
    private var morePanelView: some View {
        ScrollViewReader { proxy in
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                switch morePanel {
                case .root:
                    rootPanelRows
                case .lyricsSource:
                    panelHeader("歌词来源")
                    lyricsSourceRows
                case .sleepTimer:
                    panelHeader("睡眠定时")
                    sleepTimerRows
                case .playerStyle:
                    panelHeader("播放器样式")
                    checkRow("唱片", systemImage: "opticaldisc", selected: playerStyle == "vinyl") {
                        playerStyle = "vinyl"
                    }
                    checkRow("经典", systemImage: "square", selected: playerStyle == "classic") {
                        playerStyle = "classic"
                    }
                case .background:
                    panelHeader("背景")
                    checkRow("封面模糊", systemImage: "photo", selected: playerBackground == "artwork") {
                        playerBackground = "artwork"
                    }
                    checkRow("自定义图片", systemImage: "photo.on.rectangle", selected: playerBackground == "custom") {
                        presentPhotoPicker(purpose: "background")
                    }
                    checkRow("跟随主题", systemImage: "circle.lefthalf.filled", selected: playerBackground == "theme") {
                        playerBackground = "theme"
                    }
                case .downloadQuality:
                    panelHeader("下载音质")
                    downloadQualityRows
                case .artists:
                    panelHeader("前往歌手")
                    ForEach(track.artists.filter { $0.id != 0 }) { artist in
                        panelRow(artist.name, systemImage: "music.mic") {
                            openDestination(.artist(artist.id))
                        }
                    }
                }
            }
            .padding(.vertical, 8)
            .id("morePanelTop")
        }
        .onAppear { proxy.scrollTo("morePanelTop", anchor: .top) }
        .onChange(of: morePanel) { _ in proxy.scrollTo("morePanelTop", anchor: .top) }
        .task(id: morePanel == .downloadQuality) {
            if morePanel == .downloadQuality { await loadDownloadQualities() }
        }
        }
        .frame(width: 320, height: morePanelHeight)
        .preferredColorScheme(.dark)
    }

    private var morePanelHeight: CGFloat {
        // The popover frame follows the screen height so it always fits
        // on screen; the options themselves are not cut off, they scroll
        // inside starting from the first option. Every panel uses the
        // same height so the frame never shifts between panels. In
        // landscape the anchor sits low with the control bar shown, so
        // the frame leaves more room above it.
        if verticalSizeClass == .compact {
            return max(240, UIScreen.main.bounds.height - 120)
        }
        return min(560, max(260, UIScreen.main.bounds.height - 64))
    }

    @ViewBuilder
    private var rootPanelRows: some View {
        if usesPortraitStyle {
            portraitRootRows
        } else {
            standardRootRows
        }
    }

    @ViewBuilder
    private var portraitRootRows: some View {
        if showsPlaybackControls {
            playbackControls
            Divider()
        }
        panelRow("歌词来源", systemImage: "quote.bubble", chevron: true) {
            morePanel = .lyricsSource
        }
        .disabled(player.currentTrack == nil)
        if showsLyricsAdjustment {
            lyricsTimingButtons
                .padding(.horizontal, 16)
                .frame(height: 44)
        }
        Divider()
        panelRow("睡眠定时", systemImage: "timer", subtitle: sleepTimerStatus, chevron: true) {
            morePanel = .sleepTimer
        }
        panelRow("播放器样式", systemImage: "play.rectangle",
                 subtitle: playerStyle == "vinyl" ? "唱片" : "经典", chevron: true) {
            morePanel = .playerStyle
        }
        panelRow("背景", systemImage: "photo.artframe",
                 subtitle: playerBackground == "artwork" ? "封面模糊" : (playerBackground == "custom" ? "自定义图片" : "跟随主题"),
                 chevron: true) {
            morePanel = .background
        }
        keepAwakeRow
        panelRow("自定义封面", systemImage: "photo.badge.plus") {
            presentPhotoPicker(purpose: "cover")
        }
        if hasCustomCover {
            panelRow("恢复默认封面", systemImage: "arrow.uturn.backward") {
                if let url = customCoverURL { try? FileManager.default.removeItem(at: url) }
                customCoverVersion += 1
                NowPlayingManager.shared.refreshArtwork(for: track)
                showsMorePopover = false
            }
        }
        Divider()
        if track.album.id != 0 {
            let album = track.album
            panelRow("前往专辑：" + album.name, systemImage: "music.note.list") {
                openDestination(.album(album.id))
            }
        }
        if track.artists.contains(where: { $0.id != 0 }) {
            panelRow("前往歌手", systemImage: "music.mic", chevron: true) {
                morePanel = .artists
            }
        }
        Divider()
        if let url = track.musicShareURL {
            ShareLink(item: url) { Label("分享", systemImage: "square.and.arrow.up") }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .frame(height: 40)
        }
        if track.supportsDownload {
            panelRow("下载", systemImage: "arrow.down.circle", chevron: true) {
                morePanel = .downloadQuality
            }
        }
    }

    @ViewBuilder
    private var standardRootRows: some View {
        if showsPlaybackControls {
            playbackControls
            Divider()
        }
        panelRow("复制链接", systemImage: "link") {
            Platform.copyToPasteboard(string: track.musicShareURL?.absoluteString ?? "")
            ToastCenter.shared.show(String(localized: "链接已复制"))
            showsMorePopover = false
        }
        Divider()
        panelRow("睡眠定时", systemImage: "timer", subtitle: sleepTimerStatus, chevron: true) {
            morePanel = .sleepTimer
        }
        keepAwakeRow
        panelRow("歌词来源", systemImage: "quote.bubble", chevron: true) {
            morePanel = .lyricsSource
        }
        .disabled(player.currentTrack == nil)
        if showsLyricsAdjustment {
            lyricsTimingButtons
                .padding(.horizontal, 16)
                .frame(height: 44)
        }
        Divider()
        if track.supportsDownload {
            panelRow("下载", systemImage: "arrow.down.circle", chevron: true) {
                morePanel = .downloadQuality
            }
        }
    }

    private var keepAwakeRow: some View {
        HStack {
            Label("播放页长亮", systemImage: "sun.max")
            Spacer()
            Toggle("", isOn: $keepScreenAwake)
                .labelsHidden()
        }
        .frame(height: 40)
        .padding(.horizontal, 16)
    }

    private func panelHeader(_ title: String) -> some View {
        Button { morePanel = .root } label: {
            HStack(spacing: 6) {
                Image(systemName: "chevron.left")
                Text(title).font(.headline)
                Spacer()
            }
            .frame(height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
    }

    private func panelRow(_ title: String, systemImage: String, subtitle: String? = nil,
                          chevron: Bool = false, action: @escaping () -> Void) -> some View {
        Button { action() } label: {
            HStack {
                Label(title, systemImage: systemImage)
                    .lineLimit(1)
                Spacer()
                if let subtitle {
                    Text(subtitle)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if chevron {
                    Image(systemName: "chevron.right")
                        .foregroundStyle(.secondary)
                }
            }
            .frame(height: 40)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
    }

    @ViewBuilder
    private var downloadQualityRows: some View {
        if let job = downloads.jobsByTrackID[track.id], job.status == .complete {
            panelRow("移除下载", systemImage: "trash") {
                Task { await downloads.deleteLocalAudio(trackID: track.id) }
                showsMorePopover = false
            }
        } else if let job = downloads.jobsByTrackID[track.id],
                  [.queued, .resolving, .downloading, .verifying, .waitingNetwork].contains(job.status) {
            panelRow("取消下载", systemImage: "xmark") {
                Task { await downloads.cancel(job.id) }
                showsMorePopover = false
            }
        } else {
            panelRow("总是最高", systemImage: "arrow.down.circle") {
                enqueueDownload(quality: .jymaster)
            }
            ForEach(downloadQualities) { option in
                panelRow(option.title, systemImage: "arrow.down.circle") {
                    enqueueDownload(quality: option.quality)
                }
            }
            if downloadQualitiesLoading {
                Text("正在获取可下载音质…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 16)
                    .padding(.top, 6)
            } else if downloadQualities.isEmpty {
                Text("未获取到音质列表，可用「总是最高」下载")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 16)
                    .padding(.top, 6)
            }
        }
    }

    private func enqueueDownload(quality: AudioQuality) {
        showsMorePopover = false
        MeteredDownloadCenter.shared.request(bulk: false, count: 1, network: downloads.network) { metered in
            Task { await downloads.enqueue(track: track, quality: quality.rawValue, allowsMetered: metered) }
        }
    }

    @MainActor
    private func loadDownloadQualities() async {
        downloadQualitiesLoading = true
        defer { downloadQualitiesLoading = false }
        if let source = player.currentUnblockSourceID {
            downloadQualities = AudioQualityOption.unified(
                await UnblockResolver.qualityOptions(for: track, source: source))
            return
        }
        downloadQualities = AudioQualityOption.unified(
            (try? await NeteaseAPI.songAudioQualityOptions(id: track.id)) ?? [])
    }

    @ViewBuilder
    private var lyricsSourceRows: some View {
        ForEach(LyricsSource.allCases) { source in
            Button {
                Task { await player.selectLyricsSource(source) }
                showsMorePopover = false
            } label: {
                HStack {
                    Text(source.title)
                    Spacer()
                    if source == player.lyricsSource {
                        Image(systemName: "checkmark")
                    }
                }
                .frame(height: 40)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 16)
        }
        if !lyricsSourceStatus.isEmpty {
            Text(lyricsSourceStatus)
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 16)
                .padding(.top, 6)
        }
    }

    private var lyricsSourceStatus: String {
        let mode = LyricsSource.saved(for: player.currentTrack?.id ?? 0)
        if mode == .automatic && player.lyricsSourceLoading { return "自动优选中…" }
        guard let source = player.resolvedLyricsSource else { return "" }
        let wordTimed = player.lyrics?.lines.contains { ($0.words?.count ?? 0) > 1 } == true
        let format = player.lyrics?.isInstrumental == true ? "纯音乐" : (wordTimed ? "逐字歌词" : "逐行歌词")
        return "当前：\(source.title) · \(format)"
    }

    @ViewBuilder
    private var sleepTimerRows: some View {
        if let sleepTimerStatus {
            Label(sleepTimerStatus, systemImage: "timer")
                .foregroundStyle(.secondary)
                .padding(.horizontal, 16)
                .frame(height: 40)
        }
        ForEach([15, 30, 45, 60, 90], id: \.self) { minutes in
            panelRow(String(localized: "\(minutes) 分钟"), systemImage: "timer") {
                player.sleepTimer.schedule(afterMinutes: minutes)
                showsMorePopover = false
            }
            .disabled(!player.hasCurrentTrack)
        }
        panelRow("当前歌曲结束时停止", systemImage: "music.note") {
            player.sleepTimer.scheduleAtEndOfCurrentTrack()
            showsMorePopover = false
        }
        .disabled(!player.hasCurrentTrack)
        if player.sleepTimer.state.isActive {
            Button("取消睡眠定时", role: .destructive) {
                player.sleepTimer.cancel()
                showsMorePopover = false
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .frame(height: 40)
        }
    }

    private var sleepTimerStatus: String? {
        switch player.sleepTimer.state {
        case .inactive:
            return nil
        case .countdown(let deadline):
            return String.localizedStringWithFormat(
                String(localized: "剩余 %@"),
                Formatters.duration(max(0, deadline.timeIntervalSinceNow))
            )
        case .endOfCurrentTrack:
            return String(localized: "将在当前歌曲结束时停止")
        }
    }

    private func checkRow(_ title: String, systemImage: String, selected: Bool,
                          action: @escaping () -> Void) -> some View {
        Button {
            action()
            showsMorePopover = false
        } label: {
            HStack {
                Label(title, systemImage: systemImage)
                Spacer()
                if selected {
                    Image(systemName: "checkmark")
                }
            }
            .frame(height: 40)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
    }

    private func presentPhotoPicker(purpose: String) {
        photoPickerPurpose = purpose
        showsMorePopover = false
        Task {
            try? await Task.sleep(for: .milliseconds(350))
            showsPhotoPicker = true
        }
    }

    private func openDestination(_ destination: Destination) {
        showsMorePopover = false
        Task {
            try? await Task.sleep(for: .milliseconds(300))
            onOpenDestination?(destination)
        }
    }
    #endif

    @ViewBuilder
    private var menuContents: some View {
        if usesPortraitStyle {
            portraitMenuContents
        } else {
            standardMenuContents
        }
    }

    @ViewBuilder
    private var portraitMenuContents: some View {
        if showsPlaybackControls {
            playbackControls
            Divider()
        }
        LyricsSourceMenu()
        if showsLyricsAdjustment {
            lyricsTimingControls
        }
        #if os(iOS)
        Divider()
        SleepTimerMenu(player: player)
        Menu {
            Button { playerStyle = "vinyl" } label: {
                Label("唱片", systemImage: playerStyle == "vinyl" ? "checkmark" : "opticaldisc")
            }
            Button { playerStyle = "classic" } label: {
                Label("经典", systemImage: playerStyle == "classic" ? "checkmark" : "square")
            }
        } label: { Label("播放器样式", systemImage: "play.rectangle") }
        Menu {
            Button { playerBackground = "artwork" } label: {
                Label("封面模糊", systemImage: playerBackground == "artwork" ? "checkmark" : "photo")
            }
            Button { photoPickerPurpose = "background"; showsPhotoPicker = true } label: {
                Label("自定义图片", systemImage: playerBackground == "custom" ? "checkmark" : "photo.on.rectangle")
            }
            Button { playerBackground = "theme" } label: {
                Label("跟随主题", systemImage: playerBackground == "theme" ? "checkmark" : "circle.lefthalf.filled")
            }
        } label: { Label("背景", systemImage: "photo.artframe") }
        Button { photoPickerPurpose = "cover"; showsPhotoPicker = true } label: {
            Label("自定义封面", systemImage: "photo.badge.plus")
        }
        if hasCustomCover {
            Button {
                if let url = customCoverURL { try? FileManager.default.removeItem(at: url) }
                customCoverVersion += 1
                NowPlayingManager.shared.refreshArtwork(for: track)
            } label: {
                Label("恢复默认封面", systemImage: "arrow.uturn.backward")
            }
        }
        #endif
        Divider()
        if track.album.id != 0 {
            let album = track.album
            Button { onOpenDestination?(.album(album.id)) } label: {
                Label("前往专辑：" + album.name, systemImage: "music.note.list")
            }
        }
        Menu {
            ForEach(track.artists.filter { $0.id != 0 }) { artist in
                Button(artist.name) { onOpenDestination?(.artist(artist.id)) }
            }
        } label: { Label("前往歌手", systemImage: "music.mic") }
        Divider()
        if let url = track.musicShareURL {
            ShareLink(item: url) { Label("分享", systemImage: "square.and.arrow.up") }
        }
        TrackDownloadActions(track: track, showsIcons: true)
    }

    @ViewBuilder
    private var standardMenuContents: some View {
        if showsPlaybackControls {
            playbackControls
            Divider()
        }
        Button {
            Platform.copyToPasteboard(string: track.musicShareURL?.absoluteString ?? "")
            ToastCenter.shared.show(String(localized: "链接已复制"))
            #if os(macOS)
            showsMorePopover = false
            #endif
        } label: {
            Label("复制链接", systemImage: "link")
        }

        #if os(iOS)
        Divider()
        SleepTimerMenu(player: player)
        #endif

        Divider()
        LyricsSourceMenu()
        if showsLyricsAdjustment {
            lyricsTimingControls
        }

        Divider()
        TrackDownloadActions(track: track, showsIcons: true)
    }

    @ViewBuilder
    private var playbackControls: some View {
        if player.isFMMode {
            Button { player.fmTrash() } label: {
                Label("不喜欢，换一首", systemImage: "trash")
            }
        } else {
            #if os(macOS)
            Button { player.cycleQueueOrder() } label: {
                Label(player.queueOrder.controlHelp, systemImage: player.queueOrder.symbolName)
            }
            #else
            Toggle(isOn: Binding(get: { player.shuffleEnabled }, set: { _ in player.toggleShuffle() })) {
                Label("随机播放", systemImage: "shuffle")
            }
            #endif
            Button { player.cycleRepeatMode() } label: {
                Label(player.repeatMode == .one ? "单曲循环" : (player.repeatMode == .off ? "循环关闭" : "列表循环"),
                      systemImage: player.repeatMode == .one ? "repeat.1" : "repeat")
            }
        }
        #if os(iOS)
        Button {
            player.activePanel = player.activePanel == .queue ? nil : .queue
        } label: {
            Label("播放列表", systemImage: "list.bullet")
        }
        .disabled(player.isFMMode)
        #endif
    }

    @ViewBuilder
    private var lyricsTimingControls: some View {
        #if os(iOS)
        if #available(iOS 16.4, *) {
            lyricsTimingButtons.menuActionDismissBehavior(.disabled)
        } else {
            lyricsTimingButtons
        }
        #else
        VStack(alignment: .leading, spacing: 10) {
            Text("歌词时间调节")
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack(spacing: 6) {
                timingButton("-0.2s", symbol: "arrow.left") {
                    player.adjustLyricsTiming(by: -2)
                }
                timingButton("还原", symbol: "arrow.counterclockwise") {
                    player.setLyricsTiming(steps: 0)
                }
                timingButton("+0.2s", symbol: "arrow.right") {
                    player.adjustLyricsTiming(by: 2)
                }
            }
        }
        .padding(.vertical, 4)
        .disabled(player.lyrics?.isEmpty != false || player.currentTrack?.id != track.id)
        #endif
    }

    #if os(macOS)
    private func timingButton(_ title: LocalizedStringKey, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 7) {
                Image(systemName: symbol)
                    .font(.system(size: 21, weight: .medium))
                    .frame(height: 25)
                Text(title)
                    .font(.system(size: 11))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .contentShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
        .accessibilityLabel(title)
    }
    #endif

    #if os(iOS)
    private var lyricsTimingButtons: some View {
        // Custom row instead of ControlGroup: in the popover panel the
        // ControlGroup drops the text under the icons, hiding the
        // -0.2s / +0.2s markers.
        HStack(spacing: 8) {
            Button {
                player.adjustLyricsTiming(by: -2)
            } label: {
                lyricsTimingLabel("-0.2s", image: "LyricsTimingEarlier")
            }
            .accessibilityLabel("歌词快了，延后零点二秒")

            Button {
                player.setLyricsTiming(steps: 0)
            } label: {
                lyricsTimingLabel("还原", image: "LyricsTimingReset")
            }
            .accessibilityLabel("还原歌词时间")

            Button {
                player.adjustLyricsTiming(by: 2)
            } label: {
                lyricsTimingLabel("+0.2s", image: "LyricsTimingLater")
            }
            .accessibilityLabel("歌词慢了，提前零点二秒")
        }
        .buttonStyle(.plain)
        .disabled(player.lyrics?.isEmpty != false || player.currentTrack?.id != track.id)
    }

    private func lyricsTimingLabel(_ title: String, image: String) -> some View {
        VStack(spacing: 3) {
            Image(image)
                .renderingMode(.template)
                .resizable()
                .scaledToFit()
                .frame(width: 20, height: 20)
                .foregroundStyle(.white)
            Text(title)
                .font(.system(size: 11))
                .foregroundStyle(.white)
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
    }
    #endif

}


#if os(macOS)
private struct LyricsMoreMenuRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .contentShape(RoundedRectangle(cornerRadius: 6))
            .background(configuration.isPressed ? Color.primary.opacity(0.1) : .clear,
                        in: RoundedRectangle(cornerRadius: 6))
    }
}
#endif

// MARK: - Scrubber (white-on-dark variant)

struct NowPlayingScrubber: View {
    var showsRemainingTime = false
    var rowHeight: CGFloat = 44
    var trackHeight: CGFloat = NowPlayingSliderStyle.trackHeight
    var tint: Color = .white
    var showsQualityControl = true
    var alignsWithTrackSummary = false
    @EnvironmentObject private var player: PlayerService
    @ObservedObject private var clock = PlayerService.shared.clock
    @ObservedObject private var windowVisibility = MainWindowVisibility.shared
    @Environment(\.scenePhase) private var scenePhase

    @State private var isDragging = false
    @State private var dragProgress: Double = 0
    @State private var dragDuration: TimeInterval = 0
    @State private var dragTrackID: Int?
    @State private var cancelledDuringGesture = false

    private var updatesContinuously: Bool {
        player.isPlaying && !player.isBuffering && !isDragging
            && windowVisibility.isVisible && scenePhase != .background
    }

    var body: some View {
        // Read the engine clock without publishing per-frame playback updates
        // to the rest of the player. 30 Hz moves the fill under a point per
        // step; display rate (120 Hz on ProMotion) re-rendered the dock and the
        // player every frame, stalling window and presentation animations.
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !updatesContinuously)) { _ in
            let duration = isDragging ? dragDuration : player.duration
            let position = isDragging ? dragProgress : player.livePlaybackTime
            let elapsed = position.isFinite ? max(position, 0) : clock.progress
            let fraction = duration.isFinite && duration > 0 ? min(elapsed / duration, 1) : 0
            scrubber(fraction: fraction, elapsed: elapsed)
        }
        .frame(height: rowHeight)
        // Keep quality controls outside the seek gesture's subtree.
        .overlay(alignment: .bottom) {
            if showsQualityControl {
                NowPlayingQualityControl()
                    .frame(width: 148, height: 24)
                    .contentShape(Rectangle())
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("nowPlayingProgress")
        .onChange(of: player.currentTrack?.id) { _ in
            if isDragging {
                cancelledDuringGesture = true
                cancelScrubbing()
            }
        }
        .onDisappear { cancelScrubbing() }
    }

    private func scrubber(fraction: Double, elapsed: TimeInterval) -> some View {
        GeometryReader { geo in
            VStack(spacing: 5) {
                PlayerSlider(fraction: fraction, fillColor: tint,
                             trackColor: tint.opacity(NowPlayingSliderStyle.trackOpacity),
                             trackHeight: trackHeight, onChanged: { value in
                    guard !cancelledDuringGesture else { return }
                    if !isDragging {
                        guard player.duration.isFinite, player.duration > 0 else { return }
                        dragDuration = player.duration
                        dragTrackID = player.currentTrack?.id
                        isDragging = true
                        player.isScrubbing = true
                    }
                    guard dragTrackID == player.currentTrack?.id else {
                        cancelledDuringGesture = true
                        cancelScrubbing()
                        return
                    }
                    dragProgress = value * dragDuration
                }, onEnded: { value in
                    if isDragging, dragTrackID == player.currentTrack?.id {
                        player.seek(to: value * dragDuration)
                    }
                    cancelScrubbing()
                    cancelledDuringGesture = false
                }, onCancelled: {
                    cancelScrubbing()
                    cancelledDuringGesture = false
                })
                .frame(height: 24)
                // The dock title is centered 9.5pt above the summary's midpoint.
                .offset(y: alignsWithTrackSummary ? -(16 + 3) / 2 : 0)

                if !alignsWithTrackSummary {
                    timeLabels(elapsed: elapsed)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .overlay {
                if alignsWithTrackSummary {
                    // Match the dock's 18pt title + 3pt gap above its 16pt artist line.
                    timeLabels(elapsed: elapsed).offset(y: (18 + 3) / 2)
                }
            }
        }
    }

    private func timeLabels(elapsed: TimeInterval) -> some View {
        HStack {
            Text(Formatters.duration(elapsed))
                .accessibilityIdentifier("nowPlayingElapsedTime")
            Spacer()
            if showsRemainingTime {
                Text("−" + Formatters.duration(max(0, player.duration - elapsed)))
                    .accessibilityIdentifier("nowPlayingRemainingTime")
            } else {
                Text(Formatters.duration(player.duration))
            }
        }
        .font(Theme.Typography.caption.monospacedDigit())
        .foregroundStyle(tint.opacity(0.55))
    }

    private func cancelScrubbing() {
        guard isDragging else { return }
        isDragging = false
        dragTrackID = nil
        dragDuration = 0
        player.isScrubbing = false
    }


}

// MARK: - Mini lyrics (compact now-playing)


/// Shared by the iPad/iPhone detail controls and the desktop detail menu.
#if os(iOS)
private extension View {
    @ViewBuilder
    func compactAdaptationNone() -> some View {
        if #available(iOS 16.4, *) {
            self.presentationCompactAdaptation(.none)
        } else {
            self
        }
    }
}
#endif

private struct LyricsSourceMenu: View {
    @EnvironmentObject private var player: PlayerService

    private var selectedSourceTitle: String {
        let mode = LyricsSource.saved(for: player.currentTrack?.id ?? 0)
        if mode == .automatic && player.lyricsSourceLoading { return "自动优选中…" }
        guard let source = player.resolvedLyricsSource else { return "" }
        let wordTimed = player.lyrics?.lines.contains { ($0.words?.count ?? 0) > 1 } == true
        let format = player.lyrics?.isInstrumental == true ? "纯音乐" : (wordTimed ? "逐字歌词" : "逐行歌词")
        return "当前：\(source.title) · \(format)"
    }

    var body: some View {
        Menu {
            ForEach(LyricsSource.allCases) { source in
                Button {
                    Task { await player.selectLyricsSource(source) }
                } label: {
                    if source == player.lyricsSource {
                        Label(source.title, systemImage: "checkmark")
                    } else {
                        Text(source.title)
                    }
                }
            }
            if !selectedSourceTitle.isEmpty {
                Divider()
                Text(selectedSourceTitle)
            }
        } label: {
            Label(player.lyricsSourceLoading ? "歌词来源（加载中…）" : "歌词来源", systemImage: "quote.bubble")
        }
        .disabled(player.currentTrack == nil)
        .accessibilityIdentifier("lyricsSourceMenu")
    }
}

#if os(iOS)
private struct PortraitControlsHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}
#endif

enum NowPlayingContentPage: Equatable {
    case lyrics, queue, comments
    case playlist(Track)
}

private struct PlaylistPanelSelectedKey: EnvironmentKey {
    static let defaultValue = false
}

private extension EnvironmentValues {
    var playlistPanelSelected: Bool {
        get { self[PlaylistPanelSelectedKey.self] }
        set { self[PlaylistPanelSelectedKey.self] = newValue }
    }
}

#if os(macOS)
/// The player's top handle: click to close, or drag down to pull the player
/// away and release past the threshold to close it.
private struct DesktopPlayerHandle: View {
    let close: () -> Void
    @Environment(\.desktopNowPlayingDrag) private var drag
    @State private var isDragging = false
    @State private var isHovering = false

    var body: some View {
        Capsule().fill(.white.opacity(isDragging || isHovering ? 0.6 : 0.38))
            .frame(width: 44, height: NowPlayingSplitGeometry.handleHeight)
            .frame(width: 120, height: 24, alignment: .top)
            .contentShape(Rectangle())
            .animation(.easeOut(duration: 0.15), value: isDragging || isHovering)
            .onHover { isHovering = $0 }
            .gesture(
                // Global space: the surface moves under the pointer while dragging.
                DragGesture(minimumDistance: 0, coordinateSpace: .global)
                    .onChanged { value in
                        let moved = abs(value.translation.height) > 3 || abs(value.translation.width) > 3
                        guard isDragging || moved else { return }
                        isDragging = true
                        drag?.changed(value.translation.height)
                    }
                    .onEnded { value in
                        guard isDragging else {
                            close()
                            return
                        }
                        isDragging = false
                        let shouldClose = drag?.ended(value.translation.height,
                                                      value.predictedEndTranslation.height) ?? false
                        if shouldClose { close() }
                    }
            )
            .accessibilityElement()
            .accessibilityLabel("收起播放页")
            .accessibilityHint("向下拖动或点按以收起")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { close() }
    }
}
#endif

/// Swipe motion lives outside the player page's state: writing these
/// published values re-renders only the disc, cover and backdrop that
/// observe them, not the whole NowPlayingView on every drag frame.
final class SwipeMotionState: ObservableObject {
    @Published var offsetX: CGFloat = 0
    @Published var backdropOpacity: Double = 0
    /// Width of one disc page, reported by the artwork view so the
    /// gesture can page exactly one disc over.
    @Published var pageWidth: CGFloat = 0
}

private struct SwipeMotionOffset: ViewModifier {
    @ObservedObject var motion: SwipeMotionState
    var enabled: Bool

    func body(content: Content) -> some View {
        content.offset(x: enabled ? motion.offsetX : 0)
    }
}

private struct SwipeMotionOpacity: ViewModifier {
    @ObservedObject var motion: SwipeMotionState

    func body(content: Content) -> some View {
        content.opacity(motion.backdropOpacity)
    }
}

/// Title and lyric blocks vanish the moment a swipe starts and only
/// return once the incoming disc has settled, so the old song's text
/// never rides along with the sliding disc.
private struct SwipeMetaVisibility: ViewModifier {
    @ObservedObject var motion: SwipeMotionState
    var animating: Bool

    func body(content: Content) -> some View {
        let hidden = animating || motion.offsetX != 0
        content
            .opacity(hidden ? 0 : 1)
            .animation(hidden ? nil : .easeOut(duration: 0.25), value: hidden)
            .allowsHitTesting(!hidden)
            .accessibilityHidden(hidden)
    }
}

#if os(iOS)
private struct VinylSwipeBackdrop: View {
    let artwork: PlatformImage?
    let crossfadeImage: PlatformImage?
    let mistActive: Bool
    @ObservedObject var motion: SwipeMotionState

    var body: some View {
        VinylBackgroundView(artwork: artwork,
                            crossfadeImage: crossfadeImage,
                            crossfadeOpacity: motion.backdropOpacity,
                            mistActive: mistActive && motion.offsetX == 0 && motion.backdropOpacity == 0,
                            mistShown: mistActive)
    }
}
#endif
