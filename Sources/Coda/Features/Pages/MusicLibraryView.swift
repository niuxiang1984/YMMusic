import SwiftUI
import UniformTypeIdentifiers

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
    @ObservedObject private var localPlaylists = LocalPlaylistsStore.shared
    @Environment(\.openDestination) private var openDestination
    @State private var showCreate = false
    @State private var showImport = false
    @State private var platformFavorites: [Track] = []
    @State private var newPlaylistName = ""
    private let player = PlayerService.shared
    private var phoneLayout = PhonePageLayout()

    private var createdPlaylists: [PlaylistSummary] {
        account.isLoggedIn ? account.createdPlaylists : []
    }

    private var playlistCount: Int {
        localPlaylists.playlists.count + createdPlaylists.count
    }

    private var displayedFavorites: [Track] {
        var seen = Set<Int>()
        return (favorites.tracks + platformFavorites).filter { seen.insert($0.id).inserted }
    }

    private var platformFavoritesTaskID: String {
        "\(account.provider.rawValue)-\(account.isLoggedIn)-\(account.likedSongsPlaylist?.id ?? 0)-\(account.libraryRevision)-\(account.likedTrackIDs.count)"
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
        .task(id: platformFavoritesTaskID) { await loadPlatformFavorites() }
        .panelLargeTitle(String(localized: "音乐库"), leading: true)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button { showCreate = true } label: {
                        Label("新建歌单", systemImage: "plus")
                    }
                    Button { showImport = true } label: {
                        Label("导入外部歌单", systemImage: "square.and.arrow.down")
                    }
                    Button { presentLocalImporter(folder: false) } label: {
                        Label("导入歌曲", systemImage: "music.note")
                    }
                    Button { presentLocalImporter(folder: true) } label: {
                        Label("导入文件夹", systemImage: "folder")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .alert("新建歌单", isPresented: $showCreate) {
            TextField("歌单名称", text: $newPlaylistName)
            Button("取消", role: .cancel) { newPlaylistName = "" }
            Button("创建") {
                let name = newPlaylistName.trimmingCharacters(in: .whitespacesAndNewlines)
                if !name.isEmpty { localPlaylists.create(name: name) }
                newPlaylistName = ""
            }
        }
        .sheet(isPresented: $showImport) {
            ImportPlaylistSheet()
        }
    }

    /// Presenting the importer in the same runloop as the menu dismissal
    /// gets swallowed; wait for the menu to finish closing first.
    private func presentLocalImporter(folder: Bool) {
        if folder {
            importFoldersFromDocuments()
            return
        }
        Task {
            try? await Task.sleep(nanoseconds: 350_000_000)
            LocalImportPickerPresenter.shared.present(folderMode: false) { urls in
                guard !urls.isEmpty else { return }
                Task {
                    let tracks = await LocalImportedMusicStore.shared.importFiles(urls)
                    addImported(tracks, name: String(localized: "本地导入"))
                }
            }
        }
    }

    /// Sideloaded builds cannot confirm a folder in the system document
    /// picker (the picker opens but folder selection never completes), so
    /// folder import scans the app's Documents folder instead: the user
    /// drops folders into Files > Yimi Music and each becomes a playlist.
    private func importFoldersFromDocuments() {
        Task {
            guard let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
            let excluded: Set<String> = ["Downloads", "ImportedMusic", "custom-covers"]
            let entries = (try? FileManager.default.contentsOfDirectory(
                at: documents, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
            let folders = entries.filter { url in
                !excluded.contains(url.lastPathComponent)
                    && (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
            }
            var importedAny = false
            for folder in folders {
                let tracks = await LocalImportedMusicStore.shared.importFolder(folder)
                if !tracks.isEmpty {
                    importedAny = true
                    addImported(tracks, name: folder.lastPathComponent)
                }
            }
            if !importedAny {
                ToastCenter.shared.show(String(localized: "把文件夹放到“文件”App 的 Yimi Music 文件夹里，再点导入文件夹"))
            }
        }
    }

    private func addImported(_ tracks: [Track], name: String) {
        guard !tracks.isEmpty else {
            ToastCenter.shared.show(String(localized: "没有可导入的歌曲"))
            return
        }
        if let existing = localPlaylists.playlists.first(where: { $0.name == name && $0.sourceLabel == "本地导入" }) {
            for track in tracks { localPlaylists.addTrack(track, to: existing.id) }
        } else {
            localPlaylists.addImported(LocalPlaylist(name: name, coverURL: tracks.first?.album.picUrl,
                                                     tracks: tracks, sourceLabel: "本地导入"))
        }
        ToastCenter.shared.show(String(localized: "已导入 \(tracks.count) 首歌曲"))
    }

    private var playlistsSection: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.component) {
            HStack {
                Text("我的歌单 (\(playlistCount))")
                    .font(Font.title3.weight(.bold))
                Spacer()
                NavigationLink {
                    DailyRecommendView()
                } label: {
                    Text("查看更多")
                        .font(Theme.Typography.body)
                        .foregroundStyle(Theme.accent)
                }
            }
            ScenePreservingScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: Theme.Spacing.component) {
                    dailyCard
                    ForEach(localPlaylists.playlists) { playlist in
                        NavigationLink {
                            LocalPlaylistDetailView(playlistID: playlist.id)
                        } label: {
                            playlistCard(cover: playlist.coverURL, name: playlist.name,
                                         subtitle: "\(playlist.sourceLabel) · \(playlist.tracks.count) 首")
                        }
                        .buttonStyle(.plain)
                    }
                    ForEach(createdPlaylists) { playlist in
                        Button { openDestination(.playlist(playlist.id)) } label: {
                            playlistCard(cover: playlist.coverURL, name: playlist.name,
                                         subtitle: "自建歌单 · \(playlist.trackCount) 首")
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func playlistCard(cover: String?, name: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            CachedAsyncImage(url: cover?.resizedImageURL(384))
                .frame(width: 150, height: 150)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous))
            Text(name)
                .font(Theme.Typography.body.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
            Text(subtitle)
                .font(Theme.Typography.caption)
                .foregroundStyle(.secondary)
        }
        .frame(width: 150, alignment: .leading)
    }

    private var dailyCard: some View {
        NavigationLink {
            DailyRecommendView()
        } label: {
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
                Text("30 首 · 为你挑选")
                    .font(Theme.Typography.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(width: 150, alignment: .leading)
        }
        .buttonStyle(.plain)
    }

    private func loadPlatformFavorites() async {
        guard account.isLoggedIn else {
            platformFavorites = []
            return
        }
        if account.provider == .qq {
            if let favorites = try? await PlatformMusicAPI.shared.favorites() {
                platformFavorites = favorites
            }
            return
        }
        guard let liked = account.likedSongsPlaylist else {
            platformFavorites = []
            return
        }
        let content = PlaylistContent(playlistID: liked.id)
        await content.load(summary: liked)
        platformFavorites = content.orderedTracks.isEmpty ? content.tracks : content.orderedTracks
    }

    private var favoritesSection: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.component) {
            Text("收藏歌曲 (\(displayedFavorites.count))")
                .font(Font.title3.weight(.bold))
            if displayedFavorites.isEmpty {
                Text("还没有收藏的歌曲，点歌曲旁的心形即可收藏，不用登录。")
                    .font(Theme.Typography.body)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 12)
            } else {
                ForEach(displayedFavorites) { track in
                    favoriteRow(track)
                }
            }
        }
    }

    private func favoriteRow(_ track: Track) -> some View {
        HStack(spacing: Theme.Spacing.component) {
            Button {
                player.play(tracks: displayedFavorites, source: .none, startAt: track)
            } label: {
                HStack(spacing: Theme.Spacing.component) {
                    TrackCoverImage(track: track, pixelSize: 256)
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
                if !localPlaylists.playlists.isEmpty {
                    Menu("添加到歌单") {
                        ForEach(localPlaylists.playlists) { playlist in
                            Button(playlist.name) { localPlaylists.addTrack(track, to: playlist.id) }
                        }
                    }
                }
                Button("取消收藏", role: .destructive) { Task { await account.toggleFavorite(track: track) } }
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
        case .kuwo: return "酷我音乐"
        case .migu: return "咪咕音乐"
        default: return "网易云音乐"
        }
    }
}

private struct LocalPlaylistDetailView: View {
    let playlistID: UUID
    @ObservedObject private var store = LocalPlaylistsStore.shared
    private let player = PlayerService.shared
    @State private var showRename = false
    @State private var renameText = ""

    private var playlist: LocalPlaylist? {
        store.playlists.first { $0.id == playlistID }
    }

    var body: some View {
        ScenePreservingScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.component) {
                if let playlist {
                    HStack {
                        Text("\(playlist.tracks.count) 首")
                            .font(Theme.Typography.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button {
                            player.play(tracks: playlist.tracks, source: .none)
                        } label: {
                            Label("播放全部", systemImage: "play.fill")
                        }
                        .disabled(playlist.tracks.isEmpty)
                        Button {
                            if !player.shuffleEnabled { player.toggleShuffle() }
                            player.play(tracks: playlist.tracks, source: .none,
                                        startAt: playlist.tracks.randomElement())
                        } label: {
                            Label("随机播放", systemImage: "shuffle")
                        }
                        .disabled(playlist.tracks.isEmpty)
                    }
                    if playlist.tracks.isEmpty {
                        Text("歌单还是空的，在收藏歌曲里点「…」添加到歌单。")
                            .font(Theme.Typography.body)
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 12)
                    }
                    ForEach(playlist.tracks) { track in
                        HStack(spacing: Theme.Spacing.component) {
                            Button {
                                player.play(tracks: playlist.tracks, source: .none, startAt: track)
                            } label: {
                                HStack(spacing: Theme.Spacing.component) {
                                    TrackCoverImage(track: track, pixelSize: 256)
                                        .frame(width: 52, height: 52)
                                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(track.name)
                                            .font(Theme.Typography.body.weight(.semibold))
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                        Text(track.artistNames)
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
                                Button("从歌单移除", role: .destructive) {
                                    store.removeTrack(track.id, from: playlistID)
                                }
                            } label: {
                                Image(systemName: "ellipsis")
                                    .frame(width: 36, height: 44)
                                    .contentShape(Rectangle())
                            }
                            .foregroundStyle(.secondary)
                        }
                    }
                }
                PlayerClearanceSpacer()
            }
            .padding(.horizontal, Theme.Spacing.phonePage)
            .pageHeaderTopPadding(8)
        }
        .background { HomeBackground(colorScheme: .light) }
        .appRootNavigationTitle(playlist?.name ?? "歌单")
        .alert("修改歌单名称", isPresented: $showRename) {
            TextField("歌单名称", text: $renameText)
            Button("保存") { store.rename(playlistID, name: renameText) }
            Button("取消", role: .cancel) {}
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button("修改歌单名称", role: .destructive) {
                        renameText = playlist?.name ?? ""
                        showRename = true
                    }
                    Button("删除歌单", role: .destructive) { store.remove(playlistID) }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
    }
}

private struct ImportPlaylistSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = LocalPlaylistsStore.shared
    @State private var provider: MusicProvider = .netease
    @State private var linkText = ""
    @State private var isImporting = false
    @State private var errorText: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("平台", selection: $provider) {
                        Text("网易云").tag(MusicProvider.netease)
                        Text("QQ音乐").tag(MusicProvider.qq)
                        Text("酷狗音乐").tag(MusicProvider.kugou)
                    }
                    TextField("歌单链接或 ID", text: $linkText)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("粘贴") {
                        #if os(iOS)
                        linkText = UIPasteboard.general.string ?? linkText
                        #endif
                    }
                }
                if let errorText {
                    Section {
                        Text(errorText).foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("导入外部歌单")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isImporting ? "导入中…" : "导入") {
                        Task { await runImport() }
                    }
                    .disabled(isImporting || linkText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private func runImport() async {
        guard let id = Self.parsePlaylistID(linkText) else {
            errorText = "没有识别到歌单 ID，请检查链接。"
            return
        }
        isImporting = true
        defer { isImporting = false }
        do {
            let result = try await NeteaseAPI.importExternalPlaylist(provider: provider, id: id)
            guard !result.tracks.isEmpty else {
                errorText = "这个歌单没有可导入的歌曲。"
                return
            }
            store.addImported(LocalPlaylist(name: result.name, coverURL: result.coverURL,
                                            tracks: result.tracks, sourceLabel: "导入歌单"))
            dismiss()
        } catch {
            errorText = "导入失败：\(error.localizedDescription)"
        }
    }

    static func parsePlaylistID(_ text: String) -> Int? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let value = Int(trimmed) { return value }
        for key in ["id=", "disstid=", "specialid=", "playlist/", "dissid="] {
            if let range = trimmed.range(of: key) {
                let digits = trimmed[range.upperBound...].prefix(while: \.isNumber)
                if let value = Int(digits) { return value }
            }
        }
        let digits = trimmed.filter(\.isNumber)
        return digits.count >= 5 ? Int(digits) : nil
    }
}

/// Presents the system document picker directly through UIKit. Embedding
/// it in a SwiftUI sheet left the sheet state presented after the picker
/// dismissed itself, so folder picks appeared to do nothing. Files are
/// copied into the app container by the picker (asCopy); folders are
/// opened in place under their security scope.
private final class LocalImportPickerPresenter: NSObject, UIDocumentPickerDelegate {
    static let shared = LocalImportPickerPresenter()
    private var onPick: (([URL]) -> Void)?

    func present(folderMode: Bool, onPick: @escaping ([URL]) -> Void) {
        self.onPick = onPick
        let types: [UTType] = folderMode ? [.folder] : Self.audioTypes
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: !folderMode)
        picker.delegate = self
        // Folder mode needs multiple selection too: with single selection
        // the picker's Open button never delivers a folder, while multiple
        // selection shows selection circles and a Done button that does.
        picker.allowsMultipleSelection = true
        picker.shouldShowFileExtensions = true
        guard let root = UIApplication.shared.connectedScenes
            .compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first?.rootViewController else { return }
        var top = root
        while let presented = top.presentedViewController { top = presented }
        top.present(picker, animated: true)
    }

    /// FLAC and friends do not always resolve to the system audio type, so
    /// name every importable extension explicitly or those files stay
    /// unselectable in the picker.
    private static var audioTypes: [UTType] {
        [.audio] + ["mp3", "m4a", "aac", "flac", "wav", "aiff", "aif", "ogg", "opus", "alac", "caf"]
            .compactMap { UTType(filenameExtension: $0) }
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        handlePick(urls, controller: controller)
    }

    /// Single-selection picks (folder mode) can arrive through the legacy
    /// one-document callback instead of the array one; without it the
    /// picker's Open button appears to do nothing.
    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentAt url: URL) {
        handlePick([url], controller: controller)
    }

    private func handlePick(_ urls: [URL], controller: UIDocumentPickerViewController) {
        let callback = onPick
        onPick = nil
        callback?(urls)
        controller.dismiss(animated: true)
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        onPick = nil
        controller.dismiss(animated: true)
    }
}
#endif
