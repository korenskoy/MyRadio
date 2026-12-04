import Foundation
import RadioBrowserKit

actor RadioBrowserAPI {
    private var client: RadioBrowser
    private let log: DebugLog
    private var clickTimestamps: [String: Date] = [:]
    private var voteTimestamps: [String: Date] = [:]

    private let clickCooldown: TimeInterval = 600   // 10 minutes
    private let voteCooldown: TimeInterval = 86400   // 24 hours
    private let maxGeoPages = 50
    private let maxCountryPages = 20

    init(log: DebugLog) {
        self.client = RadioBrowser()
        self.log = log

        #if DEBUG
        let logConfig = LogConfiguration(
            enabled: [.network, .mirrors, .decode, .api, .general],
            minLevel: .debug,
            redactPII: false,
            emitCURL: true
        )
        #else
        let logConfig = LogConfiguration(
            enabled: [.mirrors, .decode, .api, .general],
            minLevel: .info,
            redactPII: true,
            emitCURL: false
        )
        #endif

        RadioBrowserKit.configuration = RadioBrowserConfig(logging: logConfig)
        RadioBrowserKit.setLogger(RBKLogBridge(log))

        log.append(.info, "RadioBrowser client initialized", source: "rb.client")
    }

    // MARK: - Stations

    /// All fetch methods return `nil` on failure (transport/decoding/server)
    /// and a (possibly empty) array on success. This lets the cache layer tell a
    /// genuine empty result apart from an error and avoid caching failures.

    func topVoted(_ count: Int = 50) async -> [Station]? {
        await fetch("topVote(\(count))") { client in
            try await client.topVote(count)
        }
    }

    func topClicked(_ count: Int = 50) async -> [Station]? {
        await fetch("topClick(\(count))") { client in
            try await client.topClick(count)
        }
    }

    func search(name: String, limit: Int = 100) async -> [Station]? {
        var q = StationSearchQuery()
        q.name = name
        q.limit = limit
        q.order = .votes
        q.reverse = true
        q.hidebroken = true
        let query = q
        return await fetch("search(name: \(name))") { client in
            try await client.search(query)
        }
    }

    func stationsByTag(_ tag: String, limit: Int = 100) async -> [Station]? {
        await fetch("stationsByTag(\(tag))") { client in
            try await client.stationsByTag(tag, exact: true, order: .votes, reverse: true, limit: limit)
        }
    }

    func stationsByCountryCode(_ code: String, limit: Int = 100) async -> [Station]? {
        await fetch("stationsByCountryCode(\(code))") { client in
            try await client.stationsByCountryCode(code, order: .votes, reverse: true, limit: limit)
        }
    }

    func stationsByCountry(_ name: String, limit: Int = 100) async -> [Station]? {
        await fetch("stationsByCountry(\(name))") { client in
            try await client.stationsByCountry(name, exact: true, order: .votes, reverse: true, limit: limit)
        }
    }

    func stationsByURL(_ url: String) async -> [Station]? {
        await fetch("stationsByURL(\(url))") { client in
            try await client.stationsByURL(url)
        }
    }

    func stationsWithGeo() async -> [Station]? {
        let pageSize = 1_000
        var all: [Station] = []
        var offset = 0
        for _ in 0..<maxGeoPages {
            guard !Task.isCancelled else { return nil }
            var q = StationSearchQuery()
            q.hasGeoInfo = true
            q.hidebroken = true
            q.limit  = pageSize
            q.offset = offset
            let query = q
            // A failed page must NOT be treated as "end of data" — that would
            // cache a truncated list as if it were complete.
            let pageResult = await fetch("stationsWithGeo[\(offset)]") { client in
                try await client.search(query)
            }
            guard let page = pageResult else { return nil }
            all.append(contentsOf: page)
            log.append(.info, "stationsWithGeo: \(all.count) loaded", source: "rb.client")
            if page.count < pageSize { break }
            offset += pageSize
        }
        return all
    }

    // MARK: - Metadata

    func tags(limit: Int = 200) async -> [NamedCount]? {
        let result: [NamedCount]? = await fetch("tags") { client in
            try await client.tags(limit: limit)
        }
        return result?.sorted { $0.stationcount > $1.stationcount }
    }

    /// Real Radio Browser mirror servers (for the DevTools Servers tab).
    func servers() async -> [StreamingServerMirror]? {
        await fetch("servers") { client in
            try await client.servers()
        }
    }

    func countries() async -> [NamedCount]? {
        let pageSize = 100
        var all: [NamedCount] = []
        var offset = 0
        for _ in 0..<maxCountryPages {
            guard !Task.isCancelled else { return nil }
            let currentOffset = offset
            let pageResult: [NamedCount]? = await fetch("countries[\(currentOffset)]") { client in
                try await client.countries(offset: currentOffset, limit: pageSize)
            }
            guard let page = pageResult else { return nil }
            all.append(contentsOf: page)
            if page.count < pageSize { break }
            offset += pageSize
        }
        return all.sorted { $0.stationcount > $1.stationcount }
    }

    // MARK: - Interactions (throttled)

    func registerClick(stationUUID: String) async {
        let now = Date()
        if let last = clickTimestamps[stationUUID],
           now.timeIntervalSince(last) < clickCooldown {
            log.append(.debug, "Click throttled for \(stationUUID)", source: "rb.throttle")
            return
        }
        // Claim the cooldown slot before awaiting so concurrent calls don't double-send.
        let previous = clickTimestamps[stationUUID]
        clickTimestamps[stationUUID] = now
        do {
            let resp = try await client.click(stationUUID: stationUUID)
            let cutoff = Date().addingTimeInterval(-clickCooldown)
            clickTimestamps = clickTimestamps.filter { $0.value > cutoff }
            log.append(.info, "Click registered for \(stationUUID) → \(resp.url)", source: "rb.client")
        } catch {
            clickTimestamps[stationUUID] = previous
            handleError(error, context: "click(\(stationUUID))")
        }
    }

    func registerVote(stationUUID: String) async {
        let now = Date()
        if let last = voteTimestamps[stationUUID],
           now.timeIntervalSince(last) < voteCooldown {
            log.append(.debug, "Vote throttled for \(stationUUID)", source: "rb.throttle")
            return
        }
        let previous = voteTimestamps[stationUUID]
        voteTimestamps[stationUUID] = now
        do {
            let resp = try await client.vote(stationUUID: stationUUID)
            let cutoff = Date().addingTimeInterval(-voteCooldown)
            voteTimestamps = voteTimestamps.filter { $0.value > cutoff }
            log.append(.info, "Vote registered for \(stationUUID) → \(resp.votes) votes", source: "rb.client")
        } catch {
            voteTimestamps[stationUUID] = previous
            handleError(error, context: "vote(\(stationUUID))")
        }
    }

    // MARK: - Helpers

    private func fetch<T>(_ label: String, _ block: (RadioBrowser) async throws -> T) async -> T? {
        for attempt in 0..<2 {
            do {
                let result = try await block(client)
                if let arr = result as? [Any] {
                    log.append(.info, "\(label) → \(arr.count) results", source: "rb.client")
                }
                return result
            } catch is CancellationError {
                return nil
            } catch {
                let shouldRetryMirror: Bool
                if let rbError = error as? RadioBrowserError {
                    switch rbError {
                    case .serverUnavailable, .transport:
                        shouldRetryMirror = true
                    default:
                        shouldRetryMirror = false
                    }
                } else {
                    shouldRetryMirror = false
                }

                if attempt == 0 && shouldRetryMirror && !Task.isCancelled {
                    log.append(.warn, "\(label): mirror error, switching mirror and retrying", source: "rb.client")
                    client = RadioBrowser()
                    continue
                }
                handleError(error, context: label)
                return nil
            }
        }
        return nil
    }

    private func handleError(_ error: Error, context: String) {
        let level: LogEntry.Level
        let message: String

        if let rbError = error as? RadioBrowserError {
            switch rbError {
            case .rateLimited:
                level = .warn
                message = "\(context): rate limited"
            case .transport(let inner):
                level = .error
                message = "\(context): transport error — \(inner.localizedDescription)"
            case .serverUnavailable:
                level = .error
                message = "\(context): server unavailable"
            case .decoding(let inner):
                level = .warn
                message = "\(context): decoding error — \(inner.localizedDescription)"
            case .notFound:
                level = .warn
                message = "\(context): not found"
            case .apiResponse(let msg):
                level = .warn
                message = "\(context): API error — \(msg)"
            case .invalidRequest(let msg):
                level = .error
                message = "\(context): invalid request — \(msg)"
            }
        } else {
            level = .error
            message = "\(context): \(error.localizedDescription)"
        }

        log.append(level, message, source: "rb.client")
    }
}
