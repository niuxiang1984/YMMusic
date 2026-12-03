import AVFoundation
import Foundation

/// The user's imported custom sources, as one unblock source. Each enabled
/// script is tried in list order; within a script, the track's own platform
/// goes first (with its own song ID), then NetEase, QQ Music and KuGou, whose
/// song IDs Yimi Music can find by search.
struct CustomUnblockSource: UnblockSource {
    let id = AudioSourceID.custom

    /// Platforms Yimi Music can supply a song ID for, in fallback order.
    static let searchablePlatforms = ["wy", "tx", "kg", "kw", "mg"]
    /// LX quality tokens from lowest to highest. Some scripts declare
    /// hires/master above flac24bit; ranking them keeps "always highest"
    /// from stopping at flac when the script offers more.
    static let tokenOrder = ["128k", "192k", "320k", "flac", "flac24bit", "hires", "master"]
    /// Streams below this are previews or placeholders, not the track.
    static let minimumBitrate: Double = 96_000

    func isAvailable() async -> Bool {
        await CustomSourceStore.shared.hasEnabledSources
    }

    func isSignedIn() async -> Bool { false }

    func resolve(_ query: UnblockQuery, quality: AudioQuality) async throws -> UnblockStream? {
        let ids = await CustomSourceStore.shared.enabledSources.map(\.id)
        // A script may quietly serve a lower tier than asked (320k for a
        // flac24bit request). Scripts run in parallel (each owns its
        // runtime) and the first stream reaching the wanted tier wins;
        // otherwise the highest probed tier across scripts is kept.
        // Serial probing made first plays wait seconds per script.
        var best: UnblockStream?
        var lastError: Error?
        await withTaskGroup(of: (UnblockStream?, Error?).self) { group in
            for sourceID in ids {
                group.addTask {
                    do {
                        return (try await Self.resolveScript(sourceID, query: query, quality: quality), nil)
                    } catch {
                        return (nil, error)
                    }
                }
            }
            for await (stream, error) in group {
                if let stream {
                    if Self.isBetter(stream, than: best, wanted: quality) { best = stream }
                    if Self.reachesTarget(stream, wanted: quality) {
                        group.cancelAll()
                        return
                    }
                } else if let error {
                    lastError = error
                }
            }
        }
        try Task.checkCancellation()
        if let best { return best }
        // An error means "try again later"; only a clean miss is remembered.
        if let lastError { throw lastError }
        return nil
    }

    private static func resolveScript(_ sourceID: String, query: UnblockQuery,
                                      quality: AudioQuality) async throws -> UnblockStream? {
        let (runtime, capabilities) = try await CustomSourceStore.shared.runtime(for: sourceID)
        var best: UnblockStream?
        var lastError: Error?
        let platforms = Self.platforms(for: query.origin, declared: capabilities)
        for platform in platforms {
            try Task.checkCancellation()
            do {
                guard let info = try await Self.musicInfo(platform: platform, query: query,
                                                          declared: capabilities[platform] ?? []) else { continue }
                // A script may declare a tier it cannot actually serve
                // for this song; step down tier by tier instead of
                // treating the top-tier failure as a miss (which left
                // the official trial playing).
                let declared = capabilities[platform] ?? []
                let topToken = Self.token(for: quality, declared: declared)
                // Beans-style: one call at the wanted tier (scripts
                // downgrade internally); only a couple of step-downs
                // when the declared top tier cannot be served.
                let stepTokens = [topToken, "320k", "128k"].filter { declared.isEmpty || declared.contains($0) }
                var stream: UnblockStream?
                var topTierUnusable = false
                for token in stepTokens {
                    // A tier this script recently answered with an
                    // unusable stream is skipped for a while; the
                    // 128k floor is always allowed through.
                    if token != "128k",
                       await CustomTierMemory.shared.isMissed(sourceID: sourceID, platform: platform, token: token) {
                        continue
                    }
                    do {
                        let address = try await runtime.musicURL(platform: platform, quality: token, musicInfo: info)
                        stream = await Self.stream(address, durationMS: query.durationMS)
                        if stream == nil, token == topToken { topTierUnusable = true }
                    } catch is CancellationError {
                        throw CancellationError()
                    } catch {
                        lastError = error
                        stream = nil
                    }
                    if stream != nil {
                        if topTierUnusable {
                            await CustomTierMemory.shared.remember(sourceID: sourceID, platform: platform, token: topToken)
                        }
                        break
                    }
                }
                if let stream {
                    if Self.isBetter(stream, than: best, wanted: quality) { best = stream }
                    if Self.reachesTarget(stream, wanted: quality) { return stream }
                    // Beans-style: the song's own platform answers with
                    // its own ID directly; accept its stream at once
                    // (platform downgrade) instead of hunting other
                    // platforms by search for a possibly higher tier.
                    if platform == platforms.first {
                        return stream
                    }
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                lastError = error
            }
        }
        if let best { return best }
        if let lastError { throw lastError }
        return nil
    }

    /// Custom streams top out at the Hi-Res label, so that is the target
    /// when the wanted tier sits above it ("always highest" asks jymaster).
    private static func reachesTarget(_ stream: UnblockStream, wanted: AudioQuality) -> Bool {
        let ranks = AudioQuality.allCases
        guard let wantedRank = ranks.firstIndex(of: wanted),
              let hiresRank = ranks.firstIndex(of: .hires),
              let actual = stream.quality, let actualRank = ranks.firstIndex(of: actual) else { return false }
        return actualRank >= min(wantedRank, hiresRank) && actualRank <= wantedRank
    }

    private static func isBetter(_ stream: UnblockStream, than best: UnblockStream?, wanted: AudioQuality) -> Bool {
        guard let best else { return true }
        let ranks = AudioQuality.allCases
        let wantedRank = ranks.firstIndex(of: wanted) ?? 0
        func score(_ candidate: UnblockStream) -> (Int, Int, Int) {
            let actualRank = candidate.quality.flatMap { ranks.firstIndex(of: $0) } ?? -1
            return (actualRank <= wantedRank ? 1 : 0, min(actualRank, wantedRank), candidate.bitrate ?? 0)
        }
        return score(stream) > score(best)
    }

    func qualityOptions(_ query: UnblockQuery) async throws -> [AudioQualityOption] {
        var options: [AudioQualityOption] = []
        for tier: AudioQuality in [.standard, .exhigh, .lossless, .hires, .jymaster] {
            guard let stream = try? await resolve(query, quality: tier), let served = stream.quality,
                  !options.contains(where: { $0.quality == served }) else { continue }
            options.append(.init(quality: served, title: stream.title ?? AudioQualityOption.unifiedTitle(quality: served)))
        }
        return options
    }

    // MARK: - Platforms and tiers

    static func platforms(for origin: MusicProvider, declared: LXScriptRuntime.Capabilities) -> [String] {
        let own: String? = switch origin {
        case .netease: "wy"
        case .qq: "tx"
        case .kugou: "kg"
        case .kuwo: "kw"
        case .migu: "mg"
        case .qishui, .bodian: nil
        }
        let order = (own.map { [$0] } ?? []) + searchablePlatforms.filter { $0 != own }
        return order.filter { declared[$0] != nil }
    }

    /// The highest declared token not above the wanted tier; the lowest when
    /// all are above it; the wanted token when the script lists none.
    static func token(for quality: AudioQuality, declared: [String]) -> String {
        let wanted: String
        switch quality {
        case .standard: wanted = "128k"
        case .higher: wanted = "128k"
        case .exhigh: wanted = "320k"
        case .lossless: wanted = "flac"
        case .hires: wanted = "hires"
        case .jyeffect, .sky, .jymaster: wanted = "master"
        }
        let known = tokenOrder.filter(declared.contains)
        guard !known.isEmpty, let limit = tokenOrder.firstIndex(of: wanted) else { return wanted }
        return known.last { tokenOrder.firstIndex(of: $0)! <= limit } ?? known[0]
    }

    // MARK: - Song IDs

    /// The LX `musicInfo` for one platform, or nil when Yimi Music cannot find the song there.
    static func musicInfo(platform: String, query: UnblockQuery, declared: [String] = []) async throws -> [String: Any]? {
        var info: [String: Any] = [
            "name": query.title,
            "singer": query.artists.joined(separator: "、"),
            "albumName": query.album,
            "interval": interval(query.durationMS),
            "source": platform,
            "img": "",
            "albumId": "",
            "types": [] as [Any],
            "_types": [:] as [String: Any],
            "typeUrl": [:] as [String: Any],
        ]
        switch platform {
        case "wy":
            guard let id = try await NeteaseSongLookup.shared.songID(for: query) else { return nil }
            info["songmid"] = String(id)
        case "tx":
            var mid = query.origin == .qq ? query.qqMid : nil
            var mediaMid = query.origin == .qq ? query.qqMediaMid : nil
            var songID = query.origin == .qq ? query.platformSongID : nil
            if mid == nil {
                let api = await UnblockSessionPool.shared.qqAPI()
                let song = try await UnblockMatchCache.shared.song(.qq, query) {
                    try await api.searchSongs(keyword: query.keyword, limit: 10)
                }
                mid = song?.qqMid
                mediaMid = song?.qqMediaMid
                songID = song?.id
            }
            guard let mid else { return nil }
            info["songmid"] = mid
            info["strMediaMid"] = mediaMid ?? mid
            info["songId"] = songID ?? 0
        case "kg":
            var hash = query.origin == .kugou ? query.kugouHash : nil
            var albumAudioID = query.origin == .kugou ? query.kugouAlbumAudioID : nil
            if hash == nil {
                let api = await UnblockSessionPool.shared.kugouAPI()
                let song = try await UnblockMatchCache.shared.song(.kugou, query) {
                    try await api.searchSongs(keyword: query.keyword, limit: 10)
                }
                hash = song?.kugouHash
                albumAudioID = song?.kugouAlbumAudioId
            }
            guard let hash else { return nil }
            info["hash"] = hash.uppercased()
            info["songmid"] = albumAudioID ?? hash.uppercased()
            info["albumAudioId"] = albumAudioID ?? ""
        case "kw":
            var rid = query.origin == .kuwo ? query.platformSongID : nil
            if rid == nil {
                let songs = try await KuwoMusicAPI.searchSongs(keyword: query.keyword, limit: 10)
                rid = AudioSourceTrackMatcher.best(query, in: songs.map {
                    UnblockCandidate(title: $0.name, artist: $0.artists, album: $0.album,
                                     durationMS: Int($0.duration * 1000), payload: $0)
                })?.id
            }
            guard let rid else { return nil }
            info["songmid"] = String(rid)
        case "mg":
            var contentID = query.origin == .migu ? query.platformSongID : nil
            var copyrightID = query.origin == .migu ? query.miguCopyrightID : nil
            if contentID == nil {
                let songs = try await MiguMusicAPI.searchSongs(keyword: query.keyword, limit: 10)
                let matched = AudioSourceTrackMatcher.best(query, in: songs.map {
                    UnblockCandidate(title: $0.name, artist: $0.artists, album: $0.album,
                                     durationMS: Int($0.duration * 1000), payload: $0)
                })
                contentID = matched?.id
                copyrightID = matched?.miguCopyrightID
            }
            guard let contentID else { return nil }
            info["songmid"] = String(contentID)
            info["copyrightId"] = copyrightID ?? ""
        default:
            return nil
        }
        // LX scripts read the available tiers from types/_types and many
        // downgrade when they are empty, so declare every tier the script
        // itself offers, with per-tier hashes where the platform has them.
        let tokens = tokenOrder.filter(declared.contains)
        if !tokens.isEmpty {
            info["types"] = tokens.map { ["type": $0, "size": ""] as [String: Any] }
            var types: [String: Any] = [:]
            for token in tokens {
                var entry: [String: Any] = ["size": ""]
                if platform == "kg", let hash = kgHash(for: token, query: query, info: info) {
                    entry["hash"] = hash
                }
                types[token] = entry
            }
            info["_types"] = types
        }
        return info
    }

    private static func kgHash(for token: String, query: UnblockQuery, info: [String: Any]) -> String? {
        let hashes = query.kugouQualityHashes ?? [:]
        let hash: String? = switch token {
        case "128k": hashes["standard"] ?? query.kugouHash
        case "320k": hashes["exhigh"] ?? hashes["higher"]
        case "flac": hashes["lossless"]
        case "flac24bit", "hires", "master": hashes["hires"] ?? hashes["lossless"]
        default: nil
        }
        return (hash ?? (info["hash"] as? String))?.uppercased()
    }

    private static func interval(_ durationMS: Int) -> String {
        let seconds = max(0, durationMS / 1000)
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }

    // MARK: - Stream check

    private static let probeSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.timeoutIntervalForRequest = 6
        return URLSession(configuration: configuration)
    }()

    /// Reads the first bytes of the address to learn its format and size, and
    /// drops previews: a short file over a full-length track reads as a very
    /// low bitrate. Servers that refuse the probe still get to play.
    static func stream(_ address: String, durationMS: Int) async -> UnblockStream? {
        guard let url = URL(string: address) else { return nil }
        guard let probe = await probe(url) else { return UnblockStream(url: url, quality: nil) }
        let seconds = Double(durationMS) / 1000
        // A short high-bitrate preview (e.g. 30 s of FLAC) still reads as a
        // plausible bitrate over the full track length, so check the actual
        // duration too: from the FLAC header when present, else the asset.
        if seconds > 0 {
            if let flacSeconds = flacDurationSeconds(header: probe.header) {
                // The header already proves the real duration; loading the
                // asset again only delays the first sound.
                if flacSeconds < seconds * 0.9 { return nil }
            }
        }
        let bitrate = AudioQualityOption.estimatedBitrate(byteCount: probe.byteCount, durationSeconds: seconds)
        if let bitrate, bitrate < minimumBitrate { return nil }
        let served = AudioQualityCheck.flacTier(header: probe.header)
            ?? AudioQualityCheck.lossyTier(bitrate: bitrate.map { $0 * 0.95 })
        let title = served.map {
            AudioQualityOption.unifiedTitle(quality: $0, reportedBitrate: nil,
                                            byteCount: probe.byteCount, durationSeconds: seconds)
        }
        return UnblockStream(url: url, quality: served, bitrate: bitrate.map { Int($0) }, title: title)
    }

    /// Duration from a FLAC STREAMINFO block (total samples / sample rate).
    private static func flacDurationSeconds(header: Data) -> Double? {
        let bytes = Array(header.prefix(42))
        guard bytes.count == 42, bytes.prefix(4).elementsEqual("fLaC".utf8),
              bytes[4] & 0x7f == 0, bytes[5] == 0, bytes[6] == 0, bytes[7] == 34 else { return nil }
        let info = bytes[18..<26].reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
        let sampleRate = Double(info >> 44)
        let totalSamples = Double(info & 0xF_FFFF_FFFF)
        guard sampleRate > 0, totalSamples > 0 else { return nil }
        return totalSamples / sampleRate
    }

    /// The asset's own duration, when it can be read quickly.
    private static func assetDurationSeconds(_ url: URL) async -> Double? {
        let asset = AVURLAsset(url: url)
        let loaded = try? await withThrowingTaskGroup(of: CMTime.self) { group in
            group.addTask { try await asset.load(.duration) }
            group.addTask {
                try await Task.sleep(nanoseconds: 1_200_000_000)
                throw CancellationError()
            }
            guard let duration = try await group.next() else { throw CancellationError() }
            group.cancelAll()
            return duration
        }
        guard let loaded, loaded.isNumeric else { return nil }
        let seconds = CMTimeGetSeconds(loaded)
        return seconds.isFinite && seconds > 0 ? seconds : nil
    }

    private struct Probe {
        let header: Data
        let byteCount: Double?
    }

    private static func probe(_ url: URL) async -> Probe? {
        var request = URLRequest(url: url, timeoutInterval: 6)
        request.setValue("bytes=0-41", forHTTPHeaderField: "Range")
        request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        guard let (bytes, response) = try? await probeSession.bytes(for: request),
              let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else { return nil }
        var header = Data()
        do {
            for try await byte in bytes {
                header.append(byte)
                if header.count == 42 { break }
            }
        } catch { return nil }
        let total: Double?
        if http.statusCode == 206,
           let range = http.value(forHTTPHeaderField: "Content-Range"),
           let size = range.split(separator: "/").last.flatMap({ Double($0) }) {
            total = size
        } else if http.statusCode == 200, http.expectedContentLength > 0 {
            total = Double(http.expectedContentLength)
        } else {
            total = nil
        }
        return Probe(header: header, byteCount: total)
    }
}

/// Short-lived memory of tiers a script answered with an unusable
/// stream (a preview or placeholder) while a lower tier worked, so
/// later songs skip straight to a tier the script can serve.
/// Timeouts and script errors are never remembered here.
actor CustomTierMemory {
    static let shared = CustomTierMemory()
    private static let lifetime: TimeInterval = 10 * 60
    private var misses: [String: Date] = [:]

    private func key(_ sourceID: String, _ platform: String, _ token: String) -> String {
        "\(sourceID)|\(platform)|\(token)"
    }

    func isMissed(sourceID: String, platform: String, token: String) -> Bool {
        let key = key(sourceID, platform, token)
        guard let expiry = misses[key] else { return false }
        if expiry > Date() { return true }
        misses[key] = nil
        return false
    }

    func remember(sourceID: String, platform: String, token: String) {
        let now = Date()
        if misses.count > 300 { misses = misses.filter { $0.value > now } }
        misses[key(sourceID, platform, token)] = now.addingTimeInterval(Self.lifetime)
    }
}
