import Foundation

/// On-device favorites that work without an account. Tracks are stored as
/// full snapshots so they stay playable across platform switches.
@MainActor
final class LocalFavoritesStore: ObservableObject {
    static let shared = LocalFavoritesStore()

    @Published private(set) var tracks: [Track] = []

    private let defaultsKey = "localFavorites.v1"

    private init() {
        if let data = UserDefaults.standard.data(forKey: defaultsKey),
           let decoded = try? JSONDecoder().decode([Track].self, from: data) {
            tracks = decoded
        }
    }

    func contains(_ trackID: Int) -> Bool {
        tracks.contains { $0.id == trackID }
    }

    func toggle(_ track: Track) {
        if contains(track.id) {
            tracks.removeAll { $0.id == track.id }
        } else {
            tracks.insert(track, at: 0)
        }
        save()
    }

    /// Replaces every favorite at once (backup restore).
    func replace(tracks newTracks: [Track]) {
        tracks = newTracks
        save()
    }

    func remove(_ trackID: Int) {
        tracks.removeAll { $0.id == trackID }
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(tracks) {
            UserDefaults.standard.set(data, forKey: defaultsKey)
        }
    }
}
