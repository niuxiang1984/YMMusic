import SwiftUI

struct DailyRecommendEntry: Codable, Identifiable {
    var track: Track
    var reason: String
    var id: Int { track.id }
}

/// Sollin-style daily picks, generated on-device: seed artists come from
/// favorites and local playlists, candidates are pulled across platforms,
/// scored 熟悉度×0.45 + 匹配度×0.55, deduped, capped per artist, top 30.
@MainActor
final class DailyRecommendStore: ObservableObject {
    static let shared = DailyRecommendStore()

    @Published private(set) var entries: [DailyRecommendEntry] = []
    @Published private(set) var seedArtists: [String] = []
    @Published private(set) var isGenerating = false

    private struct Cache: Codable {
        var day: String
        var entries: [DailyRecommendEntry]
        var seeds: [String]
    }

    private let defaultsKey = "dailyRecommend.v1"

    private init() {
        if let data = UserDefaults.standard.data(forKey: defaultsKey),
           let cache = try? JSONDecoder().decode(Cache.self, from: data),
           cache.day == Self.dayString() {
            entries = cache.entries
            seedArtists = cache.seeds
        }
    }

    static func dayString() -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: Date())
    }

    func loadIfNeeded() async {
        if entries.isEmpty { await generate() }
    }

    func generate() async {
        guard !isGenerating else { return }
        isGenerating = true
        defer { isGenerating = false }

        let previousIDs = Set(entries.map(\.track.id))
        var counts: [String: Int] = [:]
        let seedTracks = LocalFavoritesStore.shared.tracks
            + LocalPlaylistsStore.shared.playlists.flatMap(\.tracks)
        for track in seedTracks {
            for artist in track.artists where !artist.name.isEmpty {
                counts[artist.name, default: 0] += 1
            }
        }
        let seeds = counts.sorted { $0.value > $1.value }.prefix(11).map(\.key)
        seedArtists = seeds
        let maxCount = Double(counts.values.max() ?? 1)

        struct Candidate { var track: Track; var reason: String; var score: Double }
        var candidates: [Candidate] = []

        for seed in seeds {
            guard let result = try? await NeteaseAPI.searchAllProviders(seed, type: .songs, limit: 20) else { continue }
            let familiarity = Double(counts[seed] ?? 1) / maxCount
            for track in result.songs ?? [] where track.artistNames.contains(seed) {
                candidates.append(Candidate(track: track, reason: "你常听 \(seed)",
                                            score: familiarity * 0.45 + 0.55))
            }
        }

        if let charts = try? await NeteaseAPI.toplists() {
            for chart in charts.prefix(3) {
                guard let preview = try? await NeteaseAPI.toplistPreviewTracks(id: chart.id) else { continue }
                for track in preview.tracks {
                    candidates.append(Candidate(track: track,
                                                reason: "来自 \(platformName(track)) · \(chart.name)",
                                                score: 0.3 * 0.45 + 0.5 * 0.55))
                }
            }
        }

        var seen = Set<String>()
        var perArtist: [String: Int] = [:]
        var picked: [DailyRecommendEntry] = []
        let ranked = candidates.sorted {
            let a = $0.score - (previousIDs.contains($0.track.id) ? 0.2 : 0)
            let b = $1.score - (previousIDs.contains($1.track.id) ? 0.2 : 0)
            return a > b
        }
        for candidate in ranked {
            let key = "\(candidate.track.name.lowercased())|\(candidate.track.artists.first?.name ?? "")"
            guard seen.insert(key).inserted else { continue }
            let artist = candidate.track.artists.first?.name ?? ""
            let count = perArtist[artist, default: 0]
            if count >= 3, ranked.count > 30 { continue }
            perArtist[artist] = count + 1
            picked.append(DailyRecommendEntry(track: candidate.track, reason: candidate.reason))
            if picked.count == 30 { break }
        }

        entries = picked
        let cache = Cache(day: Self.dayString(), entries: picked, seeds: seeds)
        if let data = try? JSONEncoder().encode(cache) {
            UserDefaults.standard.set(data, forKey: defaultsKey)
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

#if os(iOS)
struct DailyRecommendView: View {
    @ObservedObject private var store = DailyRecommendStore.shared
    @State private var showBasis = false
    private let player = PlayerService.shared

    var body: some View {
        ScenePreservingScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.component) {
                Text("为你挑选").font(.title.weight(.bold))
                Text("\(store.entries.count) 首 · \(Date().formatted(.dateTime.month().day()))")
                    .font(Theme.Typography.caption)
                    .foregroundStyle(.secondary)
                if store.isGenerating {
                    ProgressView().padding(.vertical, 24)
                } else if store.entries.isEmpty {
                    Text("收藏几首歌后，这里会按你的口味生成每日推荐。")
                        .font(Theme.Typography.body)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 12)
                }
                ForEach(Array(store.entries.enumerated()), id: \.element.id) { index, entry in
                    Button {
                        player.play(tracks: store.entries.map(\.track), source: .daily, startAt: entry.track)
                    } label: {
                        HStack(spacing: Theme.Spacing.component) {
                            Text("\(index + 1)")
                                .font(Theme.Typography.body)
                                .foregroundStyle(.secondary)
                                .frame(width: 24)
                            CachedAsyncImage(url: entry.track.album.picUrl?.resizedImageURL(256))
                                .frame(width: 52, height: 52)
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            VStack(alignment: .leading, spacing: 3) {
                                Text(entry.track.name)
                                    .font(Theme.Typography.body.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Text("\(entry.track.artistNames) · \(entry.reason)")
                                    .font(Theme.Typography.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            Text(durationText(entry.track.duration))
                                .font(Theme.Typography.caption)
                                .foregroundStyle(.secondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                PlayerClearanceSpacer()
            }
            .padding(.horizontal, Theme.Spacing.phonePage)
            .pageHeaderTopPadding(8)
        }
        .background { HomeBackground(colorScheme: .light) }
        .appRootNavigationTitle(String(localized: "每日推荐"))
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { player.play(tracks: store.entries.map(\.track), source: .daily) } label: {
                    Image(systemName: "play.fill")
                }
                .disabled(store.entries.isEmpty)
            }
            ToolbarItem(placement: .primaryAction) {
                Button { showBasis = true } label: { Image(systemName: "questionmark.circle") }
            }
            ToolbarItem(placement: .primaryAction) {
                Button { Task { await store.generate() } } label: { Image(systemName: "arrow.clockwise") }
            }
        }
        .sheet(isPresented: $showBasis) { basisSheet }
        .task { await store.loadIfNeeded() }
    }

    private var basisSheet: some View {
        NavigationStack {
            List {
                Section("这份清单是怎么来的") {
                    LabeledContent("① 读口味画像", value: "\(store.seedArtists.count) 位种子")
                    Text("来自你的收藏与本地歌单").font(Theme.Typography.caption).foregroundStyle(.secondary)
                    LabeledContent("② 拉候选池", value: "跨平台搜索")
                    Text("向各平台搜索种子歌手，并取热门榜单").font(Theme.Typography.caption).foregroundStyle(.secondary)
                    LabeledContent("③ 打分排序", value: "保留 30 首")
                    Text("熟悉度 × 0.45 + 匹配度 × 0.55").font(Theme.Typography.caption).foregroundStyle(.secondary)
                    LabeledContent("④ 挑选 30 首", value: "\(store.entries.count) 首")
                    Text("去掉跨平台重复；每位歌手优先不超过 3 首；最近推荐过的歌会降权").font(Theme.Typography.caption).foregroundStyle(.secondary)
                }
                Section("种子艺人") {
                    Text(store.seedArtists.isEmpty ? "暂无，先收藏几首歌" : store.seedArtists.joined(separator: "、"))
                }
                Section {
                    Text("画像保存在本机。每天生成一份，当天内可以手动换一批。")
                        .font(Theme.Typography.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("推荐依据")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { showBasis = false }
                }
            }
        }
    }

    private func durationText(_ seconds: TimeInterval) -> String {
        let total = Int(seconds)
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
#endif
