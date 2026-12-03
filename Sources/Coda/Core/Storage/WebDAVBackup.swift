#if os(iOS)
import Foundation
import Security

/// Lightweight WebDAV backup: settings, local library, custom sources,
/// custom covers and the playback checkpoint. Downloaded/imported audio
/// files and platform login credentials are intentionally excluded.
@MainActor
final class WebDAVBackupService: ObservableObject {
    static let shared = WebDAVBackupService()

    struct BackupEntry: Identifiable, Equatable {
        let name: String
        let url: URL
        var id: String { url.absoluteString }
    }

    private struct Payload: Codable {
        var format = "yimimusic.webdav-backup"
        var version = 1
        var createdAt = Date()
        var stringPreferences: [String: String] = [:]
        var boolPreferences: [String: Bool] = [:]
        var doublePreferences: [String: Double] = [:]
        var intPreferences: [String: Int] = [:]
        var searchHistory: [String] = []
        var lyricsTrackSources: [String: String] = [:]
        var lyricsTiming: [String: Int] = [:]
        var favorites: [Track] = []
        var playlists: [LocalPlaylist] = []
        var customSources: [CustomSource] = []
        var playbackState: Data?
        var customCovers: [String: Data] = [:]
        var playerBackground: Data?
    }

    @Published private(set) var isBusy = false
    @Published private(set) var statusMessage: String?
    @Published private(set) var backups: [BackupEntry] = []
    @Published private(set) var lastBackupAt: Date?

    private let defaults = UserDefaults.standard
    private let folderName = "YimiMusicBackup"
    private enum Keys {
        static let serverURL = "webdavBackup.serverURL"
        static let username = "webdavBackup.username"
        static let lastBackupAt = "webdavBackup.lastBackupAt"
    }

    private init() {
        if let stamp = defaults.object(forKey: Keys.lastBackupAt) as? Double {
            lastBackupAt = Date(timeIntervalSince1970: stamp)
        }
    }

    var serverURL: String {
        get { defaults.string(forKey: Keys.serverURL) ?? "" }
        set { defaults.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Keys.serverURL) }
    }

    var username: String {
        get { defaults.string(forKey: Keys.username) ?? "" }
        set { defaults.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Keys.username) }
    }

    var password: String {
        get { Keychain.read() ?? "" }
        set { Keychain.write(newValue) }
    }

    var isConfigured: Bool { baseURL != nil && !username.isEmpty }

    var statusSummary: String {
        guard isConfigured else { return "未配置" }
        guard let lastBackupAt else { return "尚未备份" }
        let formatter = DateFormatter()
        formatter.dateFormat = "MM-dd HH:mm"
        return "上次备份 \(formatter.string(from: lastBackupAt))"
    }

    private var baseURL: URL? {
        let raw = serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: raw), ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return nil }
        return url
    }

    private var folderURL: URL? { baseURL?.appendingPathComponent(folderName, isDirectory: true) }

    // MARK: - Actions

    func testConnection() async {
        await run {
            try await ensureFolder()
            self.statusMessage = "连接成功"
        }
    }

    func backupNow() async {
        await run {
            try await ensureFolder()
            let payload = try makePayload()
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            let data = try encoder.encode(payload)
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyyMMdd-HHmmss"
            let name = "YimiMusic-backup-\(formatter.string(from: payload.createdAt)).json"
            guard let folder = folderURL else { throw BackupError.notConfigured }
            try await upload(data, to: folder.appendingPathComponent(name))
            try await upload(data, to: folder.appendingPathComponent("latest.json"))
            lastBackupAt = payload.createdAt
            defaults.set(payload.createdAt.timeIntervalSince1970, forKey: Keys.lastBackupAt)
            statusMessage = "备份完成"
            await refreshBackups()
        }
    }

    func refreshBackups() async {
        guard let folder = folderURL else { backups = []; return }
        do {
            let data = try await request(url: folder, method: "PROPFIND",
                                         body: Data("<?xml version=\"1.0\"?><propfind xmlns=\"DAV:\"><prop><displayname/></prop></propfind>".utf8),
                                         extraHeaders: ["Depth": "1", "Content-Type": "application/xml"])
            backups = Self.parseBackupEntries(from: data, folder: folder)
        } catch {
            backups = []
        }
    }

    func restore(_ entry: BackupEntry) async {
        await run {
            let data = try await request(url: entry.url, method: "GET")
            let payload = try JSONDecoder().decode(Payload.self, from: data)
            guard payload.format == "yimimusic.webdav-backup", payload.version == 1 else {
                throw BackupError.unsupportedBackup
            }
            try apply(payload)
            statusMessage = "恢复完成"
        }
    }

    private func run(_ operation: () async throws -> Void) async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        do { try await operation() }
        catch { statusMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription }
    }

    // MARK: - Payload

    private func makePayload() throws -> Payload {
        var payload = Payload()
        let stringKeys = ["music.provider", SettingsManager.Keys.quality, SettingsManager.Keys.annotation,
                          "playerStyle", "playerBackground", "player.repeat"]
        for key in stringKeys {
            if let value = defaults.string(forKey: key) { payload.stringPreferences[key] = value }
        }
        let boolKeys = [SettingsManager.Keys.highestQuality, SettingsManager.Keys.enableAudioCache,
                        SettingsManager.Keys.audioCacheAutomatic, SettingsManager.Keys.showTranslation,
                        SettingsManager.Keys.autoCheckUpdates, SettingsManager.Keys.autoPlayLastTrackOnLaunch,
                        "playerKeepScreenAwake", "player.singleColumnLyricsVisible"]
        for key in boolKeys {
            if let value = defaults.object(forKey: key) as? Bool { payload.boolPreferences[key] = value }
        }
        for key in ["player.volume", SettingsManager.Keys.mainWindowAmbientBackgroundIntensity] {
            if let value = defaults.object(forKey: key) as? Double { payload.doublePreferences[key] = value }
        }
        if let value = defaults.object(forKey: SettingsManager.Keys.audioCacheSizeMB) as? Int {
            payload.intPreferences[SettingsManager.Keys.audioCacheSizeMB] = value
        }
        payload.searchHistory = defaults.stringArray(forKey: "searchHistory.v1") ?? []
        payload.lyricsTrackSources = defaults.dictionary(forKey: "lyrics.trackSources") as? [String: String] ?? [:]
        for (key, value) in defaults.dictionaryRepresentation() where key.hasPrefix("lyrics.timing.") {
            if let steps = value as? Int { payload.lyricsTiming[key] = steps }
        }
        // Locally imported songs depend on media files, which the lightweight
        // backup excludes; drop them so a restore never creates dead tracks.
        payload.favorites = LocalFavoritesStore.shared.tracks.filter { $0.id >= 0 }
        payload.playlists = LocalPlaylistsStore.shared.playlists.compactMap { playlist in
            var copy = playlist
            copy.tracks = playlist.tracks.filter { $0.id >= 0 }
            if !playlist.tracks.isEmpty, copy.tracks.isEmpty { return nil }
            return copy
        }
        payload.customSources = CustomSourceStore.shared.sources
        payload.playbackState = Self.lightweightPlaybackState()
        payload.customCovers = Self.readCustomCovers()
        payload.playerBackground = try? Data(contentsOf: Self.playerBackgroundURL)
        return payload
    }

    private func apply(_ payload: Payload) throws {
        for (key, value) in payload.stringPreferences { defaults.set(value, forKey: key) }
        for (key, value) in payload.boolPreferences { defaults.set(value, forKey: key) }
        for (key, value) in payload.doublePreferences { defaults.set(value, forKey: key) }
        for (key, value) in payload.intPreferences { defaults.set(value, forKey: key) }
        defaults.set(payload.searchHistory, forKey: "searchHistory.v1")
        defaults.set(payload.lyricsTrackSources, forKey: "lyrics.trackSources")
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix("lyrics.timing.") {
            defaults.removeObject(forKey: key)
        }
        for (key, value) in payload.lyricsTiming { defaults.set(value, forKey: key) }
        applyLivePreferences(payload)

        LocalFavoritesStore.shared.replace(tracks: payload.favorites)
        LocalPlaylistsStore.shared.replace(playlists: payload.playlists)
        CustomSourceStore.shared.replaceSources(payload.customSources)
        try Self.writeCustomCovers(payload.customCovers)
        if let background = payload.playerBackground {
            try background.write(to: Self.playerBackgroundURL, options: .atomic)
        } else if FileManager.default.fileExists(atPath: Self.playerBackgroundURL.path) {
            try FileManager.default.removeItem(at: Self.playerBackgroundURL)
        }
        defaults.set(defaults.integer(forKey: "customCoverVersion") + 1, forKey: "customCoverVersion")
        defaults.set(defaults.integer(forKey: "playerBackgroundCustomVersion") + 1, forKey: "playerBackgroundCustomVersion")

        if let state = payload.playbackState {
            try state.write(to: Self.playbackStateURL, options: .atomic)
            PlayerService.shared.reloadPlaybackStateFromDisk()
        }
    }

    private func applyLivePreferences(_ payload: Payload) {
        if let raw = payload.stringPreferences["music.provider"], let provider = MusicProvider(rawValue: raw) {
            MusicProviderContext.shared.activate(provider)
        }
        let settings = SettingsManager.shared
        if let raw = payload.stringPreferences[SettingsManager.Keys.quality], let quality = AudioQuality.fromRawValue(raw) {
            settings.audioQuality = quality
        }
        if let raw = payload.stringPreferences[SettingsManager.Keys.annotation], let annotation = LyricsAnnotation(rawValue: raw) {
            settings.lyricsAnnotation = annotation
        }
        if let value = payload.boolPreferences[SettingsManager.Keys.highestQuality] { settings.alwaysHighestAudioQuality = value }
        if let value = payload.boolPreferences[SettingsManager.Keys.enableAudioCache] { settings.enableAudioCache = value }
        if let value = payload.boolPreferences[SettingsManager.Keys.audioCacheAutomatic] { settings.audioCacheAutomatic = value }
        if let value = payload.boolPreferences[SettingsManager.Keys.showTranslation] { settings.showLyricsTranslation = value }
        if let value = payload.boolPreferences[SettingsManager.Keys.autoCheckUpdates] { settings.autoCheckUpdates = value }
        if let value = payload.boolPreferences[SettingsManager.Keys.autoPlayLastTrackOnLaunch] { settings.autoPlayLastTrackOnLaunch = value }
        if let value = payload.intPreferences[SettingsManager.Keys.audioCacheSizeMB] { settings.audioCacheSizeMB = value }
        if let value = payload.doublePreferences["player.volume"] { PlayerService.shared.volume = Float(value) }
        if let raw = payload.stringPreferences["player.repeat"], let mode = RepeatMode(rawValue: raw) {
            PlayerService.shared.repeatMode = mode
        }
    }

    // MARK: - Files

    private static var documents: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    private static var customCoversDirectory: URL { documents.appendingPathComponent("custom-covers", isDirectory: true) }
    private static var playerBackgroundURL: URL { documents.appendingPathComponent("player-background.jpg") }

    private static var playbackStateURL: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(YimiIdentity.namespace, isDirectory: true)
        try? FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        return support.appendingPathComponent("player-state.json")
    }

    private static func lightweightPlaybackState() -> Data? {
        guard let data = try? Data(contentsOf: playbackStateURL),
              let state = try? JSONDecoder().decode(PlaybackState.self, from: data) else { return nil }
        guard let session = state.session else { return data }
        let tracks = session.queue + session.orderedQueue + session.playNext + [session.currentTrack]
        guard tracks.allSatisfy({ $0.id >= 0 }) else {
            let trimmed = PlaybackState(session: nil, recentContexts: state.recentContexts ?? [],
                                        audioQualityBadge: state.audioQualityBadge)
            return try? JSONEncoder().encode(trimmed)
        }
        return data
    }

    private static func readCustomCovers() -> [String: Data] {
        let files = (try? FileManager.default.contentsOfDirectory(at: customCoversDirectory,
                                                                  includingPropertiesForKeys: nil)) ?? []
        var covers: [String: Data] = [:]
        for file in files where file.pathExtension.lowercased() == "jpg" {
            if let data = try? Data(contentsOf: file) { covers[file.lastPathComponent] = data }
        }
        return covers
    }

    private static func writeCustomCovers(_ covers: [String: Data]) throws {
        try FileManager.default.createDirectory(at: customCoversDirectory, withIntermediateDirectories: true)
        let existing = (try? FileManager.default.contentsOfDirectory(at: customCoversDirectory,
                                                                     includingPropertiesForKeys: nil)) ?? []
        for file in existing { try? FileManager.default.removeItem(at: file) }
        for (name, data) in covers {
            try data.write(to: customCoversDirectory.appendingPathComponent(name), options: .atomic)
        }
    }

    // MARK: - WebDAV

    private enum BackupError: LocalizedError {
        case notConfigured, http(Int), unsupportedBackup
        var errorDescription: String? {
            switch self {
            case .notConfigured: return "请先填写 WebDAV 服务器地址和账号"
            case .http(let code): return "WebDAV 请求失败（HTTP \(code)）"
            case .unsupportedBackup: return "备份文件格式不受支持"
            }
        }
    }

    private func ensureFolder() async throws {
        guard let folder = folderURL else { throw BackupError.notConfigured }
        do { _ = try await request(url: folder, method: "MKCOL") }
        catch BackupError.http(405) { /* already exists */ }
    }

    private func upload(_ data: Data, to url: URL) async throws {
        _ = try await request(url: url, method: "PUT", body: data,
                              extraHeaders: ["Content-Type": "application/json"])
    }

    @discardableResult
    private func request(url: URL, method: String, body: Data? = nil,
                         extraHeaders: [String: String] = [:]) async throws -> Data {
        var request = URLRequest(url: url, timeoutInterval: 120)
        request.httpMethod = method
        request.httpBody = body
        let credentials = Data("\(username):\(password)".utf8).base64EncodedString()
        request.setValue("Basic \(credentials)", forHTTPHeaderField: "Authorization")
        for (field, value) in extraHeaders { request.setValue(value, forHTTPHeaderField: field) }
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw BackupError.http(-1) }
        guard (200..<300).contains(http.statusCode) || http.statusCode == 207 else {
            throw BackupError.http(http.statusCode)
        }
        return data
    }

    private static func parseBackupEntries(from data: Data, folder: URL) -> [BackupEntry] {
        guard let text = String(data: data, encoding: .utf8),
              let regex = try? NSRegularExpression(pattern: "<[^>]*href>([^<]+)</[^>]*href>", options: [.caseInsensitive]) else { return [] }
        var entries: [BackupEntry] = []
        for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let range = Range(match.range(at: 1), in: text) else { continue }
            let href = String(text[range]).removingPercentEncoding ?? String(text[range])
            let name = (href as NSString).lastPathComponent
            guard name.hasSuffix(".json") else { continue }
            entries.append(BackupEntry(name: name, url: folder.appendingPathComponent(name)))
        }
        return entries.sorted { $0.name > $1.name }
    }

    // MARK: - Keychain

    private enum Keychain {
        private static let service = "com.yimi.music.webdav-backup"
        private static let account = "password"

        static func read() -> String? {
            let query: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: account,
                kSecReturnData as String: true,
                kSecMatchLimit as String: kSecMatchLimitOne
            ]
            var result: CFTypeRef?
            guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
                  let data = result as? Data else { return nil }
            return String(data: data, encoding: .utf8)
        }

        static func write(_ value: String) {
            let base: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: account
            ]
            SecItemDelete(base as CFDictionary)
            guard !value.isEmpty else { return }
            var item = base
            item[kSecValueData as String] = Data(value.utf8)
            SecItemAdd(item as CFDictionary, nil)
        }
    }
}
#endif
