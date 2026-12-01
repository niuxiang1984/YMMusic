import AVFoundation
import Foundation

/// Songs imported from local files and folders. Files are copied into
/// Documents/ImportedMusic; cover, artist, album and lyrics come from the
/// file's embedded metadata (or a same-name .lrc next to it).
@MainActor
final class LocalImportedMusicStore: ObservableObject {
    static let shared = LocalImportedMusicStore()

    private struct Record: Codable {
        var trackID: Int
        var fileName: String
        var lyric: String?
    }

    @Published private(set) var isImporting = false
    private var records: [Int: Record] = [:]
    private let defaultsKey = "localImportedMusic.v1"
    private static let audioExtensions: Set<String> = ["mp3", "m4a", "aac", "flac", "wav", "aiff", "aif", "ogg", "opus", "alac", "caf"]

    private init() {
        if let data = UserDefaults.standard.data(forKey: defaultsKey),
           let decoded = try? JSONDecoder().decode([Record].self, from: data) {
            records = Dictionary(uniqueKeysWithValues: decoded.map { ($0.trackID, $0) })
        }
    }

    private var directory: URL {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = documents.appendingPathComponent("ImportedMusic", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func fileURL(forTrackID id: Int) -> URL? {
        guard let record = records[id] else { return nil }
        let url = directory.appendingPathComponent(record.fileName)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func lyric(forTrackID id: Int) -> String? {
        records[id]?.lyric
    }

    /// Imports picked audio files; returns the created tracks.
    func importFiles(_ urls: [URL]) async -> [Track] {
        isImporting = true
        defer { isImporting = false }
        var tracks: [Track] = []
        for url in urls {
            if let track = await importFile(url) { tracks.append(track) }
        }
        save()
        return tracks
    }

    /// Imports every audio file inside a picked folder (recursive).
    func importFolder(_ folder: URL) async -> [Track] {
        isImporting = true
        defer { isImporting = false }
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        var files: [URL] = []
        // Coordinated reading is required for folders from file providers
        // such as iCloud Drive; a plain enumerator can come back empty.
        var coordinationError: NSError?
        NSFileCoordinator().coordinate(readingItemAt: folder, options: .withoutChanges, error: &coordinationError) { coordinatedURL in
            if let enumerator = FileManager.default.enumerator(
                at: coordinatedURL,
                includingPropertiesForKeys: [.isRegularFileKey],
                options: [.skipsHiddenFiles]
            ) {
                for case let file as URL in enumerator
                where Self.audioExtensions.contains(file.pathExtension.lowercased()) {
                    if (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
                        files.append(file)
                    }
                }
            }
        }
        var tracks: [Track] = []
        for file in files.sorted(by: { $0.path < $1.path }) {
            if let track = await importFile(file, alreadyScoped: true) { tracks.append(track) }
        }
        save()
        return tracks
    }

    private func importFile(_ source: URL, alreadyScoped: Bool = false) async -> Track? {
        let scoped = alreadyScoped ? false : source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        let ext = source.pathExtension.lowercased()
        guard Self.audioExtensions.contains(ext) else { return nil }
        let id = Self.stableID(for: source.lastPathComponent + "|" + String((try? source.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0))
        let fileName = "\(abs(id)).\(ext)"
        let destination = directory.appendingPathComponent(fileName)
        if !FileManager.default.fileExists(atPath: destination.path) {
            do { try FileManager.default.copyItem(at: source, to: destination) } catch { return nil }
        }
        let asset = AVURLAsset(url: destination)
        let metadata = (try? await asset.load(.commonMetadata)) ?? []
        func text(_ key: AVMetadataKey) -> String? {
            metadata.first { $0.commonKey == key }?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let fallbackName = source.deletingPathExtension().lastPathComponent
        let name = text(.commonKeyTitle).flatMap { $0.isEmpty ? nil : $0 } ?? fallbackName
        let artist = text(.commonKeyArtist) ?? text(.commonKeyCreator) ?? ""
        let albumName = text(.commonKeyAlbumName) ?? ""
        let duration = (try? await asset.load(.duration)).map { CMTimeGetSeconds($0) } ?? 0
        var coverPath: String?
        if let artwork = metadata.first(where: { $0.commonKey == .commonKeyArtwork })?.dataValue {
            let coverURL = directory.appendingPathComponent("\(abs(id)).jpg")
            if (try? artwork.write(to: coverURL)) != nil { coverPath = coverURL.absoluteString }
        }
        var lyric = metadata.first { ($0.identifier?.rawValue.lowercased().contains("lyric") ?? false) || ($0.key as? String)?.lowercased().contains("lyr") == true }?.stringValue
        if lyric == nil {
            let sidecar = source.deletingPathExtension().appendingPathExtension("lrc")
            lyric = try? String(contentsOf: sidecar, encoding: .utf8)
        }
        records[id] = Record(trackID: id, fileName: fileName, lyric: lyric)
        return Track(localID: id, name: name, artist: artist, albumName: albumName,
                     coverURL: coverPath, durationMS: Int(duration * 1000))
    }

    private func save() {
        if let data = try? JSONEncoder().encode(Array(records.values)) {
            UserDefaults.standard.set(data, forKey: defaultsKey)
        }
    }

    private static func stableID(for text: String) -> Int {
        var hash: UInt64 = 1469598103934665603
        for byte in text.utf8 { hash = (hash ^ UInt64(byte)) &* 1099511628211 }
        return -Int(hash % 2_000_000_000) - 1
    }
}
