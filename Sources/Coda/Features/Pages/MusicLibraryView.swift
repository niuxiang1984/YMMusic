import SwiftUI

/// 音乐库 tab: local favorites and playlists, modeled on Sollin's library
/// page. Favorites live on-device, so nothing here needs an account.
struct MusicLibraryView: View {
    var body: some View {
        #if os(iOS)
        MusicLibraryContent()
        #else
        EmptyView()
        #endif
    }
}

#if os(iOS)
private struct MusicLibraryContent: View {
    @EnvironmentObject private var account: AccountStore
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var favorites = LocalFavoritesStore.shared
    @Environment(\.openDestination) private var openDestination
    private let player = PlayerService.shared
    private var phoneLayout = PhonePageLayout()

    private var createdPlaylists: [PlaylistSummary] {
        account.isLoggedIn ? account.createdPlaylists : []
    }

    var body: some View {
        ScenePreservingScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.section) {
                playlistsSection
                favoritesSection
                PlayerClearanceSpacer()
            }
            .padding(.horizontal, phoneLayout.contentInset)
            .pageHeaderTopPadding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background { HomeBackground(colorScheme: colorScheme) }
        .appRootNavigationTitle(String(localized: "音乐库"))
    }

    private var playlistsSection: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.component) {
            HStack {
                Text("我的歌单 (\(createdPlaylists.count))")
                    .font(Font.title3.weight(.bold))
                Spacer()
                Button("查看更多") { openDestination(.daily) }
                    .font(Theme.Typography.body)
                    .foregroundStyle(Theme.accent)
            }
            ScenePreservingScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: Theme.Spacing.component) {
                    dailyCard
                    ForEach(createdPlaylists) { playlist in
                        Button { openDestination(.playlist(playlist.id)) } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                CachedAsyncImage(url: playlist.coverURL?.resizedImageURL(384))
                                    .frame(width: 150, height: 150)
                                    .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous))
                                Text(playlist.name)
                                    .font(Theme.Typography.body.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Text("自建歌单 · \(playlist.trackCount) 首")
                                    .font(Theme.Typography.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .frame(width: 150, alignment: .leading)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private var dailyCard: some View {
        Button { openDestination(.daily) } label: {
            VStack(alignment: .leading, spacing: 6) {
                ZStack(alignment: .bottomLeading) {
                    LinearGradient(colors: [Color(red: 0.10, green: 0.16, blue: 0.30),
                                            Color(red: 0.35, green: 0.20, blue: 0.45)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(Calendar.current.component(.month, from: Date()))月")
                            .font(Theme.Typography.caption)
                        Text("\(Calendar.current.component(.day, from: Date()))")
                            .font(.system(size: 44, weight: .bold))
                        Text("今日推荐")
                            .font(Theme.Typography.caption)
                    }
                    .foregroundStyle(.white)
                    .padding(12)
                }
                .frame(width: 150, height: 150)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous))
                Text("每日推荐")
                    .font(Theme.Typography.body.weight(.semibold))
                    .foregroundStyle(.primary)
                Text("为你挑选")
                    .font(Theme.Typography.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(width: 150, alignment: .leading)
        }
        .buttonStyle(.plain)
    }

    private var favoritesSection: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.component) {
            Text("收藏歌曲 (\(favorites.tracks.count))")
                .font(Font.title3.weight(.bold))
            if favorites.tracks.isEmpty {
                Text("还没有收藏的歌曲，点歌曲旁的心形即可收藏，不用登录。")
                    .font(Theme.Typography.body)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 12)
            } else {
                ForEach(favorites.tracks) { track in
                    favoriteRow(track)
                }
            }
        }
    }

    private func favoriteRow(_ track: Track) -> some View {
        HStack(spacing: Theme.Spacing.component) {
            Button {
                player.play(tracks: favorites.tracks, source: .none, startAt: track)
            } label: {
                HStack(spacing: Theme.Spacing.component) {
                    CachedAsyncImage(url: track.album.picUrl?.resizedImageURL(256))
                        .frame(width: 56, height: 56)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(track.name)
                            .font(Theme.Typography.body.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Text("\(track.artistNames) · \(platformName(track))")
                            .font(Theme.Typography.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Menu {
                Button("下一首播放") { player.addToPlayNext(track) }
                Button("取消收藏", role: .destructive) { favorites.remove(track.id) }
            } label: {
                Image(systemName: "ellipsis")
                    .frame(width: 36, height: 44)
                    .contentShape(Rectangle())
            }
            .foregroundStyle(.secondary)
        }
    }

    private func platformName(_ track: Track) -> String {
        switch track.platformSong?.source {
        case .qq: return "QQ音乐"
        case .kugou: return "酷狗音乐"
        case .qishui: return "汽水音乐"
        case .bodian: return "波点音乐"
        default: return "网易云音乐"
        }
    }
}
#endif
