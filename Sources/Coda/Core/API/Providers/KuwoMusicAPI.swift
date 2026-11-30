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
        if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            return object
        }
        // Kuwo's search endpoint answers with single-quoted JSON-like text.
        guard let text = String(data: data, encoding: .utf8),
              let object = LooseJSON.parse(text) as? [String: Any] else {
            throw MusicProviderError.unsupported
        }
        return object
    }

    private static func clean(_ value: String) -> String {
        value.replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&amp;", with: "&")
            .trimmingCharacters(in: .whitespaces)
    }

    private static func song(from item: [String: Any]) -> ProviderSong? {
        let ridText = (item["MUSICRID"] as? String) ?? (item["id"] as? String) ?? ""
        let rid = Int(ridText.replacingOccurrences(of: "MUSIC_", with: "")) ?? (item["id"] as? Int) ?? 0
        guard rid > 0 else { return nil }
        let name = clean((item["SONGNAME"] as? String) ?? (item["name"] as? String) ?? "")
        guard !name.isEmpty else { return nil }
        let artist = clean((item["ARTIST"] as? String) ?? (item["artist"] as? String) ?? "")
        let album = clean((item["ALBUM"] as? String) ?? (item["album"] as? String) ?? "")
        let duration = Double((item["DURATION"] as? String) ?? "") ?? (item["duration"] as? Double) ?? 0
        let pic = (item["pic"] as? String) ?? (item["albumpic"] as? String) ?? (item["web_albumpic_short"] as? String) ?? ""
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
    static func recommendedPlaylists(limit: Int = 30) async throws -> [ProviderPlaylist] {
        var components = URLComponents(string: "https://wapi.kuwo.cn/api/pc/classify/playlist/getRcmPlayList")!
        components.queryItems = [
            .init(name: "loginUid", value: "0"), .init(name: "loginSid", value: "0"),
            .init(name: "appUid", value: "76039576"), .init(name: "pn", value: "1"),
            .init(name: "rn", value: String(limit)), .init(name: "order", value: "hot"),
        ]
        let data = try await request(components.url!)
        let items = ((data["data"] as? [String: Any])?["data"] as? [[String: Any]]) ?? []
        return items.compactMap { item in
            guard let id = Int((item["id"] as? String) ?? ""), id > 0,
                  let name = item["name"] as? String, !name.isEmpty else { return nil }
            let img = item["img"] as? String ?? ""
            return ProviderPlaylist(id: id, name: clean(name),
                                    coverURL: img.hasPrefix("http") ? URL(string: img) : nil,
                                    source: .kuwo)
        }
    }

    static func playlistSongs(pid: Int) async throws -> [ProviderSong] {
        var components = URLComponents(string: "https://nplserver.kuwo.cn/pl.svc")!
        components.queryItems = [
            .init(name: "op", value: "getlistinfo"), .init(name: "pid", value: String(pid)),
            .init(name: "pn", value: "0"), .init(name: "rn", value: "200"),
            .init(name: "encode", value: "utf8"), .init(name: "keyset", value: "pl2012"),
            .init(name: "identity", value: "kuwo"), .init(name: "newver", value: "1"),
        ]
        let data = try await request(components.url!)
        let items = (data["musiclist"] as? [[String: Any]]) ?? []
        return items.compactMap(song(from:))
    }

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


/// Minimal parser for Kuwo's single-quoted JSON-like responses.
private enum LooseJSON {
    static func parse(_ text: String) -> Any? {
        var parser = Parser(chars: Array(text))
        return parser.value()
    }

    private struct Parser {
        let chars: [Character]
        var index = 0

        mutating func value() -> Any? {
            skipWhitespace()
            guard index < chars.count else { return nil }
            switch chars[index] {
            case "{": return object()
            case "[": return array()
            case "'", "\"": return string()
            default: return literal()
            }
        }

        mutating func object() -> [String: Any] {
            var result: [String: Any] = [:]
            index += 1
            while index < chars.count {
                skipWhitespace()
                if chars[index] == "}" { index += 1; break }
                guard let key = string() else { break }
                skipWhitespace()
                if index < chars.count, chars[index] == ":" { index += 1 }
                result[key] = value() ?? ""
                skipWhitespace()
                if index < chars.count, chars[index] == "," { index += 1 }
            }
            return result
        }

        mutating func array() -> [Any] {
            var result: [Any] = []
            index += 1
            while index < chars.count {
                skipWhitespace()
                if chars[index] == "]" { index += 1; break }
                if let item = value() { result.append(item) }
                skipWhitespace()
                if index < chars.count, chars[index] == "," { index += 1 }
            }
            return result
        }

        mutating func string() -> String? {
            skipWhitespace()
            guard index < chars.count, chars[index] == "'" || chars[index] == "\"" else { return nil }
            let quote = chars[index]
            index += 1
            var result = ""
            while index < chars.count {
                let char = chars[index]
                index += 1
                if char == "\\", index < chars.count {
                    result.append(chars[index]); index += 1
                } else if char == quote {
                    return result
                } else {
                    result.append(char)
                }
            }
            return result
        }

        mutating func literal() -> Any? {
            var text = ""
            while index < chars.count, !",}] \n\t\r".contains(chars[index]) {
                text.append(chars[index]); index += 1
            }
            if let number = Double(text) { return number }
            return text.isEmpty ? nil : text
        }

        mutating func skipWhitespace() {
            while index < chars.count, chars[index].isWhitespace { index += 1 }
        }
    }
}
