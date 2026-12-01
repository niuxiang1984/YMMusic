import Foundation

struct LocalPlaylist: Codable, Identifiable, Hashable {
    let id: UUID
    var name: String
    var coverURL: String?
    var tracks: [Track]
    var sourceLabel: String

    init(name: String, coverURL: String? = nil, tracks: [Track] = [], sourceLabel: String = "自建歌单") {
        id = UUID()
        self.name = name
        self.coverURL = coverURL
        self.tracks = tracks
        self.sourceLabel = sourceLabel
    }
}

/// Playlists kept on-device: user-created lists and imported external ones.
@MainActor
final class LocalPlaylistsStore: ObservableObject {
    static let shared = LocalPlaylistsStore()

    @Published private(set) var playlists: [LocalPlaylist] = []

    private let defaultsKey = "localPlaylists.v1"

    private init() {
        if let data = UserDefaults.standard.data(forKey: defaultsKey),
           let decoded = try? JSONDecoder().decode([LocalPlaylist].self, from: data) {
            playlists = decoded
        }
    }

    func create(name: String) {
        playlists.insert(LocalPlaylist(name: name), at: 0)
        save()
    }

    func addImported(_ playlist: LocalPlaylist) {
        playlists.insert(playlist, at: 0)
        save()
    }

    func addTrack(_ track: Track, to playlistID: UUID) {
        guard let index = playlists.firstIndex(where: { $0.id == playlistID }) else { return }
        if !playlists[index].tracks.contains(where: { $0.id == track.id }) {
            playlists[index].tracks.append(track)
            if playlists[index].coverURL == nil {
                playlists[index].coverURL = track.album.picUrl
            }
            save()
        }
    }

    func removeTrack(_ trackID: Int, from playlistID: UUID) {
        guard let index = playlists.firstIndex(where: { $0.id == playlistID }) else { return }
        playlists[index].tracks.removeAll { $0.id == trackID }
        save()
    }

    /// Replaces every playlist at once (backup restore).
    func replace(playlists newPlaylists: [LocalPlaylist]) {
        playlists = newPlaylists
        save()
    }

    func rename(_ playlistID: UUID, name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let index = playlists.firstIndex(where: { $0.id == playlistID }) else { return }
        playlists[index].name = trimmed
        save()
    }

    func remove(_ playlistID: UUID) {
        playlists.removeAll { $0.id == playlistID }
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(playlists) {
            UserDefaults.standard.set(data, forKey: defaultsKey)
        }
    }
}
