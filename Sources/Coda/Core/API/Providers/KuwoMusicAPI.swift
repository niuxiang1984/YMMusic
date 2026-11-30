import Foundation

/// Kuwo Music public endpoints: search, charts and playback through the
/// long-standing community parse service. Guests only; no account support.
enum KuwoMusicAPI {
    static let boards: [(id: Int, name: String)] = [
        (16, "热歌榜"), (17, "新歌榜"), (93, "飙升榜"),
    ]

    private static func request(_ url: URL) async throws -> [String: Any] {
        var request = URLRequest(url: url)
        request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15", forHTTPHeaderField: "User-Agent")
        request.setValue("https://www.kuwo.cn/", forHTTPHeaderField: "Referer")
        let (data, _) = try await URLSession.shared.data(for: request)
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw MusicProviderError.unsupported
        }
        return object
    }

    private static func song(from item: [String: Any]) -> ProviderSong? {
        let ridText = (item["MUSICRID"] as? String) ?? (item["id"] as? String) ?? ""
        let rid = Int(ridText.replacingOccurrences(of: "MUSIC_", with: "")) ?? (item["id"] as? Int) ?? 0
        guard rid > 0 else { return nil }
        let name = (item["SONGNAME"] as? String) ?? (item["name"] as? String) ?? ""
        guard !name.isEmpty else { return nil }
        let artist = (item["ARTIST"] as? String) ?? (item["artist"] as? String) ?? ""
        let album = (item["ALBUM"] as? String) ?? (item["album"] as? String) ?? ""
        let duration = Double((item["DURATION"] as? String) ?? "") ?? (item["duration"] as? Double) ?? 0
        let pic = (item["pic"] as? String) ?? (item["web_albumpic_short"] as? String) ?? ""
        let cover = pic.hasPrefix("http") ? URL(string: pic) : nil
        return ProviderSong(id: rid, name: name, artists: artist, album: album,
                            coverURL: cover, duration: duration, source: .kuwo)
    }

    static func searchSongs(keyword: String, limit: Int = 30) async throws -> [ProviderSong] {
        var components = URLComponents(string: "https://search.kuwo.cn/r.s")!
        components.queryItems = [
            .init(name: "all", value: keyword), .init(name: "ft", value: "music"),
            .init(name: "itemset", value: "web_2013"), .init(name: "client", value: "kt"),
            .init(name: "pn", value: "0"), .init(name: "rn", value: String(limit)),
            .init(name: "rformat", value: "json"), .init(name: "encoding", value: "utf8"),
        ]
        let data = try await request(components.url!)
        let items = (data["abslist"] as? [[String: Any]]) ?? (data["data"] as? [[String: Any]]) ?? []
        return items.compactMap(song(from:))
    }

    static func chartSongs(boardID: Int, limit: Int = 100) async throws -> [ProviderSong] {
        var components = URLComponents(string: "https://kbangserver.kuwo.cn/ksong.s")!
        components.queryItems = [
            .init(name: "from", value: "pc"), .init(name: "fmt", value: "json"),
            .init(name: "type", value: "bang"), .init(name: "data", value: "content"),
            .init(name: "id", value: String(boardID)), .init(name: "pn", value: "0"),
            .init(name: "rn", value: String(limit)),
        ]
        let data = try await request(components.url!)
        let items = (data["musiclist"] as? [[String: Any]]) ?? []
        return items.compactMap(song(from:))
    }

    static func chartCover(boardID: Int) async -> URL? {
        var components = URLComponents(string: "https://kbangserver.kuwo.cn/ksong.s")!
        components.queryItems = [
            .init(name: "from", value: "pc"), .init(name: "fmt", value: "json"),
            .init(name: "type", value: "bang"), .init(name: "data", value: "content"),
            .init(name: "id", value: String(boardID)), .init(name: "pn", value: "0"),
            .init(name: "rn", value: "1"),
        ]
        guard let data = try? await request(components.url!),
              let pic = data["pic"] as? String, pic.hasPrefix("http") else { return nil }
        return URL(string: pic)
    }

    /// The community parse endpoint redirects to the audio file.
    static func playbackURL(rid: Int) -> String {
        "https://musicapi.haitangw.net/music/kw.php?type=mp3&id=\(rid)&level=exhigh"
    }

    static func lyric(rid: Int) async throws -> String {
        var components = URLComponents(string: "https://m.kuwo.cn/newh5/singles/songinfoandlrc")!
        components.queryItems = [.init(name: "musicId", value: String(rid))]
        let data = try await request(components.url!)
        let lines = ((data["data"] as? [String: Any])?["lrclist"] as? [[String: Any]]) ?? []
        return lines.compactMap { item -> String? in
            guard let time = Double((item["time"] as? String) ?? ""),
                  let text = item["lineLyric"] as? String else { return nil }
            let minutes = Int(time) / 60, seconds = time - Double(minutes * 60)
            return String(format: "[%02d:%05.2f]%@", minutes, seconds, text)
        }.joined(separator: "\n")
    }
}
