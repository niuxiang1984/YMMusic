import Foundation
import os.log

/// Finds a full-length stream for a track its own platform will not play:
/// the user's imported sources first, then the other platforms
/// (signed-in ones first), with
/// Qishui last. Lookups run in parallel, but the earliest source in that
/// order that succeeds always wins, so the result does not depend on timing.
enum UnblockResolver {
    enum Purpose {
        case playback
        /// Prefetch skips Qishui, which downloads the whole file up front.
        case prefetch
    }

    struct Resolution {
        let source: ResolvedAudioSource?
        /// Sources that were tried and failed, plus the one returned.
        let attemptedSources: Set<AudioSourceID>
    }

    static let sourceTimeout: TimeInterval = 8
    /// Imported LX scripts get longer: a script call may take 15 s and
    /// tier step-down makes several calls; the shared 8 s cap cut
    /// custom resolves off before they could answer.
    static let customTimeout: TimeInterval = 25
    static let totalTimeout: TimeInterval = 30
    /// Qishui runs after the others and needs time to fetch and decrypt.
    static let qishuiTimeout: TimeInterval = 20

    private static let log = Logger(subsystem: "com.yimi.music", category: "audio-source")
    private static let parallelSources: [any UnblockSource] = [
        CustomUnblockSource(), NeteaseUnblockSource(), QQUnblockSource(), KugouUnblockSource(),
    ]
    private static let lastSource: any UnblockSource = QishuiUnblockSource()

    static func resolve(
        _ track: Track,
        quality: AudioQuality,
        fastFirst: Bool = false,
        excluding excluded: Set<AudioSourceID> = [],
        purpose: Purpose = .playback
    ) async -> Resolution {
        let query = UnblockQuery(track: track)
        let origin = AudioSourceID(platform: query.origin)
        // NetEase stays usable for its own tracks: its parse fallback
        // serves full streams where the official endpoint trials.
        let usable = parallelSources.filter { ($0.id != origin || $0.id == .netease) && !excluded.contains($0.id) }
        let ordered = await order(usable)

        var attempted = Set<AudioSourceID>()
        if !ordered.isEmpty {
            let (winner, failed) = await race(ordered, query: query, quality: quality, fastFirst: fastFirst)
            attempted.formUnion(failed)
            if let winner {
                attempted.insert(winner.id)
                return Resolution(source: winner, attemptedSources: attempted)
            }
        }

        guard purpose == .playback, lastSource.id != origin, !excluded.contains(lastSource.id),
              !Task.isCancelled, await lastSource.isAvailable()
        else { return Resolution(source: nil, attemptedSources: attempted) }
        attempted.insert(lastSource.id)
        let stream = await attempt(lastSource, query: query, quality: quality, timeout: qishuiTimeout)
        return Resolution(source: stream.map { ResolvedAudioSource(id: lastSource.id, url: $0.url, quality: $0.quality, bitrate: $0.bitrate, title: $0.title) },
                          attemptedSources: attempted)
    }

    /// The tiers the source serving a gray track offers, for the quality menu.
    static func qualityOptions(for track: Track, source id: AudioSourceID) async -> [AudioQualityOption] {
        guard let source = (parallelSources + [lastSource]).first(where: { $0.id == id }) else { return [] }
        let options = (try? await source.qualityOptions(UnblockQuery(track: track))) ?? []
        return AudioQualityOption.unified(options)
    }

    /// Imported sources first; then platforms with a saved account
    /// before anonymous ones.
    private static func order(_ sources: [any UnblockSource]) async -> [any UnblockSource] {
        var signedIn: [any UnblockSource] = []
        var anonymous: [any UnblockSource] = []
        for source in sources {
            if source.id.isImported { continue }
            if await source.isSignedIn() { signedIn.append(source) } else { anonymous.append(source) }
        }
        return sources.filter { $0.id.isImported } + signedIn + anonymous
    }

    private enum State { case pending, failed, found(UnblockStream) }
    private enum Event { case finished(Int, UnblockStream?), deadline }

    private static func race(
        _ sources: [any UnblockSource],
        query: UnblockQuery,
        quality: AudioQuality,
        fastFirst: Bool
    ) async -> (ResolvedAudioSource?, Set<AudioSourceID>) {
        // The pre-official custom attempt gets one script call's worth
        // of patience; the full budget stays for the fallback retry
        // after the official endpoint has had its chance.
        let importedTimeout = fastFirst ? 15 : customTimeout
        let deadline = fastFirst ? 16 : totalTimeout
        return await withTaskGroup(of: Event.self) { group in
            for (index, source) in sources.enumerated() {
                group.addTask {
                    .finished(index, await attempt(source, query: query, quality: quality, timeout: source.id.isImported ? importedTimeout : sourceTimeout))
                }
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: UInt64(deadline * 1_000_000_000))
                return .deadline
            }
            defer { group.cancelAll() }

            var states = Array(repeating: State.pending, count: sources.count)
            var failed = Set<AudioSourceID>()
            for await event in group {
                guard case .finished(let index, let stream) = event else { break }
                if let stream { states[index] = .found(stream) } else {
                    states[index] = .failed
                    failed.insert(sources[index].id)
                }
                // The first source in order decides once everything before it failed.
                for (position, state) in states.enumerated() {
                    if case .found(let stream) = state {
                        return (ResolvedAudioSource(id: sources[position].id, url: stream.url,
                                                    quality: stream.quality, bitrate: stream.bitrate,
                                                    title: stream.title), failed)
                    }
                    if case .pending = state { break }
                }
                if !states.contains(where: { if case .pending = $0 { return true }; return false }) { break }
            }
            return (nil, failed)
        }
    }

    /// One source's answer; failures are logged and read as "no stream".
    private static func attempt(
        _ source: any UnblockSource,
        query: UnblockQuery,
        quality: AudioQuality,
        timeout: TimeInterval
    ) async -> UnblockStream? {
        if await UnblockFailureMemory.shared.remembersMiss(source.id, query, quality: quality) { return nil }
        if await UnblockFailureMemory.shared.isCoolingDown(source.id) { return nil }
        do {
            let stream = try await withTimeout(timeout) { try await source.resolve(query, quality: quality) }
            if let stream {
                await UnblockFailureMemory.shared.noteSuccess(source.id)
                return stream
            }
            if !Task.isCancelled {
                await UnblockFailureMemory.shared.rememberMiss(source.id, query, quality: quality)
            }
            return nil
        } catch {
            if !Task.isCancelled {
                log.error("source=\(source.id.rawValue, privacy: .public) operation=resolve error=\(error.localizedDescription, privacy: .public)")
                if error is TimeoutError {
                    await UnblockFailureMemory.shared.noteTimeout(source.id)
                } else if isRateLimitError(error) {
                    await UnblockFailureMemory.shared.noteRateLimited(source.id)
                }
            }
            return nil
        }
    }

    private static func isRateLimitError(_ error: Error) -> Bool {
        if (error as NSError).code == 429 { return true }
        let text = error.localizedDescription.lowercased()
        return text.contains("429") || text.contains("rate limit")
            || text.contains("too many requests") || text.contains("风控")
            || text.contains("频繁")
    }

    private struct TimeoutError: LocalizedError {
        var errorDescription: String? { "Audio-source lookup timed out" }
    }

    private static func withTimeout<T>(
        _ seconds: TimeInterval,
        _ operation: @escaping @Sendable () async throws -> T?
    ) async throws -> T? {
        try await withThrowingTaskGroup(of: T?.self) { group in
            group.addTask { try await operation() }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                throw TimeoutError()
            }
            defer { group.cancelAll() }
            guard let result = try await group.next() else { return nil }
            return result
        }
    }
}

/// Remembers, for a while, that a source has no copy of a song at a
/// tier, so skipping back and forth does not search every platform
/// again; and cools a source down after rate limiting or repeated
/// timeouts so every song does not hit the same wall.
actor UnblockFailureMemory {
    static let shared = UnblockFailureMemory()
    static let lifetime: TimeInterval = 10 * 60

    private struct Key: Hashable {
        let source: AudioSourceID
        let query: UnblockQuery
        let quality: AudioQuality
    }

    private var misses: [Key: Date] = [:]
    private var cooldowns: [AudioSourceID: Date] = [:]
    private var consecutiveTimeouts: [AudioSourceID: Int] = [:]

    func remembersMiss(_ source: AudioSourceID, _ query: UnblockQuery, quality: AudioQuality) -> Bool {
        let key = Key(source: source, query: query, quality: quality)
        guard let expiry = misses[key] else { return false }
        if expiry > Date() { return true }
        misses[key] = nil
        return false
    }

    func rememberMiss(_ source: AudioSourceID, _ query: UnblockQuery, quality: AudioQuality) {
        let now = Date()
        if misses.count > 500 { misses = misses.filter { $0.value > now } }
        misses[Key(source: source, query: query, quality: quality)] = now.addingTimeInterval(Self.lifetime)
    }

    func isCoolingDown(_ source: AudioSourceID) -> Bool {
        guard let expiry = cooldowns[source] else { return false }
        if expiry > Date() { return true }
        cooldowns[source] = nil
        return false
    }

    func noteSuccess(_ source: AudioSourceID) {
        consecutiveTimeouts[source] = nil
        cooldowns[source] = nil
    }

    func noteTimeout(_ source: AudioSourceID) {
        let count = (consecutiveTimeouts[source] ?? 0) + 1
        if count >= 2 {
            consecutiveTimeouts[source] = nil
            cooldowns[source] = Date().addingTimeInterval(120)
        } else {
            consecutiveTimeouts[source] = count
        }
    }

    func noteRateLimited(_ source: AudioSourceID) {
        cooldowns[source] = Date().addingTimeInterval(300)
    }

    func removeAll() {
        misses.removeAll()
        cooldowns.removeAll()
        consecutiveTimeouts.removeAll()
    }

    /// Forget one song's misses so an explicit retry searches again
    /// instead of trusting a cold first attempt.
    func clear(query: UnblockQuery) {
        misses = misses.filter { $0.key.query != query }
    }
}
