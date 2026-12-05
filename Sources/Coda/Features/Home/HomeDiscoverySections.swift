import SwiftUI

struct HomeDiscoverySections: View {
    @ObservedObject var model: HomeDiscoveryModel
    /// Song-row slots sit above the toplists; playlist and radio shelves stay below.
    let songRows: Bool
    /// When set, only this slot renders (the home's top shelf on iOS).
    var onlySlot: HomeDiscoverySlot? = nil
    @EnvironmentObject private var account: AccountStore
    @Environment(\.openDestination) private var openDestination

    var body: some View {
        ForEach(visibleSlots, id: \.self) { slot in
            VStack(alignment: .leading, spacing: 0) {
                SectionHeader(title: LocalizedStringKey(sectionTitle(slot)), action: {
                    openDestination(.homeRecommendation(.discovery(slot)))
                })
                    .frame(maxWidth: .infinity, minHeight: HomeLayout.headerHeight, alignment: .leading)
                    .padding(.bottom, HomeLayout.headerSpacing)
                    .padding(.horizontal, Theme.Layout.contentInset)

                if !account.isLoggedIn, slot.requiresLogin(on: account.provider) {
                    HomeLoginPrompt(message: String(localized: "「\(slot.title)」为个性化内容，需登录后查看"))
                        .padding(.horizontal, Theme.Layout.contentInset)
                } else if model.loadingSlots.contains(slot) {
                    #if os(iOS)
                    if slot.showsSongRows {
                        MusicLibraryLoadingView(rowsPerColumn: songRowLimit, scrollsHorizontally: true,
                                                showsHorizontalPanel: false,
                                                horizontalInset: Theme.Layout.trackListInset,
                                        fixedColumnWidth: Theme.Layout.homeSongColumnWidth)
                    } else {
                        coverShelfSkeleton
                    }
                    #else
                    if slot == .radios {
                        ProgressView()
                            .frame(maxWidth: .infinity, minHeight: 120)
                            .accessibilityLabel("正在加载电台")
                    } else {
                        MusicLibraryLoadingView(rowsPerColumn: songRowLimit, scrollsHorizontally: true,
                                                showsHorizontalPanel: false,
                                                horizontalInset: Theme.Layout.trackListInset,
                                        fixedColumnWidth: Theme.Layout.homeSongColumnWidth)
                    }
                    #endif
                } else if let content = model.contents[slot], !content.isEmpty {
                    contentView(content, slot: slot)
                } else if !model.failedSlots.contains(slot) {
                    Text("暂无内容")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 120)
                }

                if model.failedSlots.contains(slot), account.isLoggedIn || !slot.requiresLogin(on: account.provider) {
                    HStack(spacing: Theme.Spacing.control) {
                        Text("推荐加载失败，请重试").foregroundStyle(.secondary)
                        Button("重试") {
                            Task { await model.load(loggedIn: account.isLoggedIn, force: true) }
                        }
                    }
                    .font(Theme.Typography.secondary)
                    .frame(maxWidth: .infinity, minHeight: 64)
                }
            }
            .accessibilityIdentifier("homeDiscovery-\(slot.rawValue)")
        }
    }

    /// Bodian's module list varies by account; hide the modules it did not send.
    private var visibleSlots: [HomeDiscoverySlot] {
        account.provider.homeDiscoverySlots.filter { slot in
            if let onlySlot {
                guard slot == onlySlot else { return false }
                return model.loadingSlots.contains(slot) || model.failedSlots.contains(slot)
                    || (model.contents[slot].map { !$0.isEmpty } ?? false)
            }
            #if os(iOS)
            // The top shelf renders separately above the toplists.
            if slot == topSlot { return false }
            #endif
            guard slot.showsSongRows == songRows else { return false }
            #if os(iOS)
            // The iOS home shows platform content directly; login-only modules stay hidden.
            if !account.isLoggedIn, slot.requiresLogin(on: account.provider) { return false }
            #endif
            guard account.provider == .bodian, !model.loadingSlots.contains(slot), !model.failedSlots.contains(slot) else { return true }
            if !account.isLoggedIn, slot.requiresLogin(on: account.provider) { return true }
            return model.contents[slot].map { !$0.isEmpty } ?? false
        }
    }

    private func sectionTitle(_ slot: HomeDiscoverySlot) -> String {
        if slot == .trending, account.provider == .kuwo || account.provider == .migu {
            return String(localized: "今日精选")
        }
        return slot.title
    }

    private var topSlot: HomeDiscoverySlot {
        account.provider == .bodian ? .treasurePlaylists : .playlists
    }

    private var songRowLimit: Int {
        #if os(iOS)
        1
        #else
        3
        #endif
    }

    /// Playlist and radio slots load into a cover shelf, so their skeleton
    /// keeps the shelf's card geometry instead of song rows.
    private var coverShelfSkeleton: some View {
        ScenePreservingScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: Theme.Spacing.component) {
                ForEach(0..<6, id: \.self) { _ in
                    VStack(alignment: .leading, spacing: Theme.Spacing.small) {
                        SkeletonView(cornerRadius: HomeLayout.coverCornerRadius)
                            .aspectRatio(1, contentMode: .fit)
                        SkeletonView(cornerRadius: 4).frame(height: 14)
                        SkeletonView(cornerRadius: 4).frame(width: 100, height: 11)
                    }
                    .frame(width: HomeLayout.coverSize)
                }
            }
            .padding(.horizontal, Theme.Layout.contentInset)
        }
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("正在加载歌单")
    }

    @ViewBuilder
    private func contentView(_ content: HomeDiscoveryContent, slot: HomeDiscoverySlot) -> some View {
        switch content {
        case .songs(let songs):
            Rectangle()
                .fill(Color.primary.opacity(0.08))
                .frame(height: 0.5)
                .padding(.bottom, Theme.Spacing.control)
                .padding(.horizontal, Theme.Layout.contentInset)
            MusicTrackPanel(tracks: songs, scrollsHorizontally: true,
                            horizontalRowLimit: songRowLimit, horizontalInset: Theme.Layout.trackListInset, fixedColumnWidth: Theme.Layout.homeSongColumnWidth,
                            showsHorizontalPanel: false, showsRowSeparators: false)
        case .playlists(let playlists):
            HomeCoverShelf(items: playlists, cardWidth: HomeLayout.coverSize) { playlist in
                playlistCard(playlist, subtitle: slot == .radios ? playlist.copywriter ?? playlist.creator?.nickname : nil,
                             size: HomeLayout.coverSize)
            }
        }
    }

    private func playlistCard(_ playlist: PlaylistSummary, subtitle: String? = nil,
                              size: CGFloat = Theme.Layout.cardSize) -> some View {
        NavigationLink(value: Destination.playlist(playlist.id)) {
            PlaylistCoverCard(playlist: playlist, subtitle: subtitle, size: size,
                              cornerRadius: HomeLayout.coverCornerRadius) {
                Task { await play(playlist) }
            }
        }
        .buttonStyle(.interactiveCard)
    }

    private func play(_ playlist: PlaylistSummary) async {
        do {
            let detail = try await NeteaseAPI.playlistDetail(id: playlist.id)
            var tracks = detail.playlist.tracks
            if tracks.isEmpty {
                tracks = try await NeteaseAPI.songDetails(ids: Array(detail.playlist.trackIds.prefix(500).map(\.id))).songs
            }
            guard !Task.isCancelled else { return }
            PlayerService.shared.play(tracks: tracks, source: .playlist(playlist.id),
                                      context: .playlist(id: playlist.id, name: playlist.name))
        } catch {
            ToastCenter.shared.show(error.localizedDescription)
        }
    }
}
