import Foundation

/// Migu Music public endpoints: search and charts. The official trial
/// endpoint often returns no address, so playback falls back to the
/// cross-source path when it does. Guests only; no account support.
enum MiguMusicAPI {
    static let boards: [(id: Int, name: String)] = [
        (27186466, "热歌榜"), (27553319, "新歌榜"), (27553408, "原创榜"),
    ]

    private static func request(_ url: URL) async throws -> [String: Any] {
        var request = URLRequest(url: url)
        request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15", forHTTPHeaderField: "User-Agent")
        request.setValue("https://music.migu.cn/", forHTTPHeaderField: "Referer")
        let (data, _) = try await URLSession.shared.data(for: request)
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw MusicProviderError.unsupported
        }
        return object
    }

    private static func duration(_ value: Any?) -> TimeInterval {
        guard let text = value as? String else { return (value as? Double) ?? 0 }
        let parts = text.split(separator: ":")
        if parts.count == 2, let minutes = Double(parts[0]), let seconds = Double(parts[1]) {
            return minutes * 60 + seconds
        }
        return Double(text) ?? 0
    }

    private static func song(from item: [String: Any]) -> ProviderSong? {
        let contentID = (item["contentId"] as? String) ?? (item["id"] as? String) ?? (item["songId"] as? String) ?? ""
        guard let id = Int(contentID), id > 0 else { return nil }
        let name = (item["name"] as? String) ?? (item["songName"] as? String) ?? ""
        guard !name.isEmpty else { return nil }
        var artist = item["singer"] as? String ?? ""
        if let singers = item["singers"] as? [[String: Any]], !singers.isEmpty {
            artist = singers.compactMap { $0["name"] as? String }.joined(separator: ",")
        }
        var album = item["album"] as? String ?? ""
        if let albums = item["albums"] as? [[String: Any]], let first = albums.first {
            album = first["name"] as? String ?? album
        }
        var cover: URL?
        if let imgs = (item["albumImgs"] as? [[String: Any]]) ?? (item["imgItems"] as? [[String: Any]]) {
            for img in imgs {
                if let value = img["img"] as? String, value.hasPrefix("http") { cover = URL(string: value) }
            }
        }
        return ProviderSong(id: id, name: name, artists: artist, album: album,
                            coverURL: cover, duration: duration(item["length"] ?? item["duration"]),
                            source: .migu, miguCopyrightID: item["copyrightId"] as? String)
    }

    static func searchSongs(keyword: String, limit: Int = 30) async throws -> [ProviderSong] {
        var components = URLComponents(string: "https://app.c.nf.migu.cn/MIGUM2.0/v1.0/content/search_all.do")!
        components.queryItems = [
            .init(name: "text", value: keyword), .init(name: "pageNo", value: "1"),
            .init(name: "pageSize", value: String(limit)),
            .init(name: "searchSwitch", value: "{\"song\":1,\"album\":0,\"singer\":0,\"tag\":0,\"mv\":0,\"playlist\":0}"),
        ]
        let data = try await request(components.url!)
        let items = ((data["songResultData"] as? [String: Any])?["result"] as? [[String: Any]])
            ?? ((data["data"] as? [String: Any])?["result"] as? [[String: Any]]) ?? []
        return Array(items.compactMap(song(from:)).prefix(limit))
    }

    private static func column(_ boardID: Int) async throws -> [String: Any] {
        var components = URLComponents(string: "https://app.c.nf.migu.cn/MIGUM2.0/v1.0/content/querycontentbyId.do")!
        components.queryItems = [.init(name: "columnId", value: String(boardID)), .init(name: "needAll", value: "0")]
        return try await request(components.url!)
    }

    static func chartSongs(boardID: Int) async throws -> [ProviderSong] {
        let data = try await column(boardID)
        let contents = ((data["columnInfo"] as? [String: Any])?["contents"] as? [[String: Any]]) ?? []
        return contents.compactMap { ($0["objectInfo"] as? [String: Any]).flatMap(song(from:)) }
    }

    static func chartCover(boardID: Int) async -> URL? {
        guard let data = try? await column(boardID),
              let pic = (data["columnInfo"] as? [String: Any])?["columnPicUrl"] as? String,
              pic.hasPrefix("http") else { return nil }
        return URL(string: pic)
    }

    static func recommendedPlaylists(limit: Int = 30) async throws -> [ProviderPlaylist] {
        var components = URLComponents(string: "https://app.c.nf.migu.cn/MIGUM2.0/v1.0/content/querycontentbyId.do")!
        components.queryItems = [
            .init(name: "columnId", value: "15127315"), .init(name: "pageNo", value: "1"),
            .init(name: "pageSize", value: String(limit)),
        ]
        let data = try await request(components.url!)
        let contents = ((data["columnInfo"] as? [String: Any])?["contents"] as? [[String: Any]]) ?? []
        return contents.compactMap { entry in
            guard let info = entry["objectInfo"] as? [String: Any],
                  let id = Int((info["musicListId"] as? String) ?? ""), id > 0,
                  let name = info["title"] as? String, !name.isEmpty else { return nil }
            let img = ((info["imgItem"] as? [String: Any])?["img"] as? String) ?? ""
            return ProviderPlaylist(id: id, name: name,
                                    coverURL: img.hasPrefix("http") ? URL(string: img) : nil,
                                    source: .migu)
        }
    }

    static func playlistSongs(playlistID: Int) async throws -> [ProviderSong] {
        var components = URLComponents(string: "https://app.c.nf.migu.cn/MIGUM3.0/resource/playlist/song/v2.0")!
        components.queryItems = [
            .init(name: "playlistId", value: String(playlistID)),
            .init(name: "pageNo", value: "1"), .init(name: "pageSize", value: "200"),
        ]
        let data = try await request(components.url!)
        let items = ((data["data"] as? [String: Any])?["songList"] as? [[String: Any]]) ?? []
        return items.compactMap(song(from:))
    }

    private static func firstURL(_ value: Any) -> String? {
        if let text = value as? String, text.hasPrefix("http"),
           ["mp3", "flac", "m4a"].contains(where: { text.lowercased().contains(".\($0)") }) {
            return text
        }
        if let dict = value as? [String: Any] {
            for child in dict.values { if let found = firstURL(child) { return found } }
        }
        if let array = value as? [Any] {
            for child in array { if let found = firstURL(child) { return found } }
        }
        return nil
    }

    static func playbackURL(song: ProviderSong) async throws -> String? {
        for tone in ["SQ", "HQ", "PQ"] {
            var components = URLComponents(string: "https://app.c.nf.migu.cn/MIGUM2.0/v1.0/content/sub/listenSong.do")!
            components.queryItems = [
                .init(name: "toneFlag", value: tone), .init(name: "netType", value: "00"),
                .init(name: "userId", value: "1554861458870011"), .init(name: "ua", value: "Android_migu"),
                .init(name: "version", value: "5.0.1"), .init(name: "copyrightId", value: song.miguCopyrightID ?? ""),
                .init(name: "contentId", value: String(song.id)), .init(name: "resourceType", value: "2"),
                .init(name: "channel", value: "0146921"),
            ]
            if let data = try? await request(components.url!), let url = firstURL(data) { return url }
        }
        return nil
    }
}
