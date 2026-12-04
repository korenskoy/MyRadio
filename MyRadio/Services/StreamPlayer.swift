import AVFoundation
import SwiftUI

@Observable
final class StreamPlayer: NSObject {
    private(set) var isPlaying = false
    private(set) var isReconnecting = false
    private(set) var lastError: String?
    private(set) var nowPlayingTitle: String? {
        didSet {
            if nowPlayingTitle != oldValue {
                onNowPlayingTitleChange?(nowPlayingTitle)
            }
        }
    }
    private(set) var icyMetadata: [String: String] = [:]
    private(set) var bufferHealth: TimeInterval = 0
    private(set) var currentBitrate: Double = 0
    private(set) var dataReceived: Int64 = 0
    private(set) var reconnectCount: Int = 0
    private(set) var latency: TimeInterval = 0

    var onNowPlayingTitleChange: ((String?) -> Void)?

    var volume: Float = 0.65 {
        didSet {
            let clamped = min(1, max(0, volume.isFinite ? volume : 0.65))
            if clamped != volume {
                volume = clamped
                return
            }
            player?.volume = clamped
        }
    }

    private var player: AVPlayer?
    private var playerItem: AVPlayerItem?
    private var timeObserver: Any?
    private var statusObservation: NSKeyValueObservation?
    private var timeControlObservation: NSKeyValueObservation?
    private var notificationObservers: [NSObjectProtocol] = []
    private var metadataOutput: AVPlayerItemMetadataOutput?
    private var log: DebugLog?

    private var currentURL: URL?
    private var streamGeneration = 0
    private var resolveTask: Task<Void, Never>?
    private var reconnectTask: Task<Void, Never>?
    private var stallWatchdog: Task<Void, Never>?
    private let maxReconnectAttempts = 5
    private let reconnectBaseDelay: TimeInterval = 2
    /// How long playback may sit in `.waitingToPlayAtSpecifiedRate` before we
    /// treat it as a dead stream and force a reconnect.
    private let stallTimeout: TimeInterval = 12

    func configure(log: DebugLog) {
        self.log = log
    }

    func play(url: URL) {
        stop()
        currentURL = url
        lastError = nil
        reconnectCount = 0
        dataReceived = 0

        let ext = url.pathExtension.lowercased()
        if ext == "pls" || ext == "m3u" || ext == "m3u8" {
            let gen = streamGeneration
            resolveTask = Task { @MainActor [weak self] in
                guard let self else { return }
                let resolved = await Self.resolvePlaylistURLIfNeeded(url) ?? url
                guard !Task.isCancelled, self.streamGeneration == gen else { return }
                self.currentURL = resolved
                self.startStream(url: resolved)
            }
        } else {
            startStream(url: url)
        }
    }

    func stop() {
        streamGeneration += 1
        resolveTask?.cancel()
        resolveTask = nil
        reconnectTask?.cancel()
        reconnectTask = nil
        isReconnecting = false
        teardownPlayer()
        currentURL = nil
        lastError = nil
        reconnectCount = 0
        dataReceived = 0
        latency = 0
    }

    /// True once a stream has been loaded (or is resolving/reconnecting).
    /// Lets callers tell "stopped" apart from "active", so Play starts a fresh
    /// stream instead of no-op'ing.
    var isLoaded: Bool { player != nil || resolveTask != nil || isReconnecting }

    // MARK: - Playlist resolution

    private static func resolvePlaylistURLIfNeeded(_ url: URL) async -> URL? {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            return nil
        }
        var request = URLRequest(url: url, timeoutInterval: 8)
        request.setValue("text/plain, audio/x-scpls, audio/x-mpegurl", forHTTPHeaderField: "Accept")
        guard let (data, response) = try? await NetworkActivityLog.shared.tracked(request, session: .shared),
              let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              data.count <= 256 * 1024,
              let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            return nil
        }
        // HLS playlists (#EXT-X-*) should be passed straight to AVPlayer.
        if text.contains("#EXT-X-") { return url }
        if let first = M3UParser.parse(text).first,
           let parsedURL = URL(string: first.url),
           let s = parsedURL.scheme?.lowercased(), s == "http" || s == "https" {
            return parsedURL
        }
        return nil
    }

    // MARK: - Stream lifecycle

    private func startStream(url: URL) {
        streamGeneration += 1
        let gen = streamGeneration
        log?.append(.info, "Loading stream: \(url.absoluteString)", source: "audio.player")

        let asset = AVURLAsset(url: url)
        playerItem = AVPlayerItem(asset: asset)

        let output = AVPlayerItemMetadataOutput(identifiers: nil)
        output.setDelegate(self, queue: .main)
        playerItem?.add(output)
        metadataOutput = output

        let p = AVPlayer(playerItem: playerItem)
        p.volume = volume
        player = p

        observePlayerItem(generation: gen)
        observePlayer(generation: gen)

        p.play()
        isPlaying = true
        log?.append(.info, "Stream connected", source: "audio.player")
    }

    private func teardownPlayer() {
        // Cancel observations before touching the player — avoids callbacks on dead objects.
        statusObservation?.invalidate()
        timeControlObservation?.invalidate()
        statusObservation = nil
        timeControlObservation = nil
        for observer in notificationObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        notificationObservers.removeAll()
        cancelStallWatchdog()

        if let obs = timeObserver { player?.removeTimeObserver(obs) }
        timeObserver = nil

        // Detach metadata delegate so it can't fire after teardown.
        metadataOutput?.setDelegate(nil, queue: nil)
        if let output = metadataOutput, let item = playerItem { item.remove(output) }
        metadataOutput = nil

        // Explicit replaceCurrentItem before nil — lets AVFoundation close
        // internal NW connections cleanly instead of leaving them dangling.
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        player = nil
        playerItem = nil

        isPlaying = false
        nowPlayingTitle = nil
        icyMetadata = [:]
        bufferHealth = 0
        currentBitrate = 0
        latency = 0
    }

    // MARK: - Reconnect

    private func handleStreamFailure(reason: String? = nil) {
        guard !isReconnecting, let url = currentURL else { return }
        isReconnecting = true
        isPlaying = false
        if let reason { lastError = reason }

        reconnectTask = Task { @MainActor [weak self] in
            guard let self else { return }

            for attempt in 1...self.maxReconnectAttempts {
                guard !Task.isCancelled else { return }

                let delay = self.reconnectBaseDelay * pow(1.5, Double(attempt - 1))
                self.log?.append(.warn, "Reconnecting in \(String(format: "%.1f", delay))s (attempt \(attempt)/\(self.maxReconnectAttempts))", source: "audio.player")

                try? await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled else { return }

                self.teardownPlayer()
                self.reconnectCount += 1
                self.startStream(url: url)

                // Poll up to 8s so slow streams aren't killed prematurely while
                // immediate `.failed` items advance to the next attempt right away.
                for _ in 0..<16 {
                    try? await Task.sleep(for: .milliseconds(500))
                    guard !Task.isCancelled else { return }
                    if self.player?.timeControlStatus == .playing {
                        self.log?.append(.info, "Reconnected successfully after \(attempt) attempt(s)", source: "audio.player")
                        self.lastError = nil
                        self.isReconnecting = false
                        return
                    }
                    if self.playerItem?.status == .failed {
                        break
                    }
                }
            }

            self.log?.append(.error, "Failed to reconnect after \(self.maxReconnectAttempts) attempts", source: "audio.player")
            self.teardownPlayer()
            self.lastError = reason ?? "Failed to reconnect"
            self.isReconnecting = false
        }
    }

    // MARK: - Observation

    private func observePlayerItem(generation: Int) {
        guard let item = playerItem else { return }

        // KVO callbacks arrive on an arbitrary AVFoundation queue; capture the
        // primitives and hop to the main actor before touching observable state.
        statusObservation = item.observe(\.status) { [weak self] item, _ in
            let status = item.status
            let error = item.error as NSError?
            Task { @MainActor [weak self] in
                guard let self, self.streamGeneration == generation else { return }
                self.handleStatusChange(status, error: error)
            }
        }

        let nc = NotificationCenter.default
        notificationObservers.append(
            nc.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, self.streamGeneration == generation else { return }
                    self.log?.append(.warn, "Live stream ended unexpectedly (EOF) — reconnecting", source: "audio.player")
                    self.handleStreamFailure(reason: "Stream ended unexpectedly")
                }
            }
        )
        notificationObservers.append(
            nc.addObserver(forName: .AVPlayerItemFailedToPlayToEndTime, object: item, queue: .main) { [weak self] note in
                let desc = (note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? NSError)?.localizedDescription
                Task { @MainActor [weak self] in
                    guard let self, self.streamGeneration == generation else { return }
                    self.log?.append(.warn, "Stream failed to play to end: \(desc ?? "unknown")", source: "audio.player")
                    self.handleStreamFailure(reason: desc)
                }
            }
        )
        notificationObservers.append(
            nc.addObserver(forName: .AVPlayerItemPlaybackStalled, object: item, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, self.streamGeneration == generation else { return }
                    self.log?.append(.debug, "Playback stalled — arming watchdog", source: "audio.player")
                    self.startStallWatchdog()
                }
            }
        )
    }

    @MainActor
    private func handleStatusChange(_ status: AVPlayerItem.Status, error: NSError?) {
        switch status {
        case .failed:
            // `.failed` is terminal for an AVPlayerItem — it never recovers on
            // its own, so always rebuild the item. (The transient-error class is
            // only used to pick the log level here.)
            let desc = error?.localizedDescription ?? "unknown"
            if error.map({ isMpegTransientError($0) }) ?? false {
                log?.append(.warn, "Stream failed (transient-class error) — reconnecting: \(desc)", source: "audio.player")
            } else {
                log?.append(.error, "Stream failed: \(desc)", source: "audio.player")
            }
            handleStreamFailure(reason: desc)
        case .readyToPlay:
            log?.append(.debug, "Stream ready to play", source: "audio.player")
            updateAccessLog()
        default:
            break
        }
    }

    private func observePlayer(generation: Int) {
        guard let player else { return }

        timeControlObservation = player.observe(\.timeControlStatus) { [weak self] player, _ in
            let status = player.timeControlStatus
            Task { @MainActor [weak self] in
                guard let self, self.streamGeneration == generation else { return }
                self.handleTimeControlStatus(status)
            }
        }

        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 2, preferredTimescale: 1),
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.streamGeneration == generation else { return }
                self.updateBufferHealth()
                self.updateAccessLog()
            }
        }
    }

    @MainActor
    private func handleTimeControlStatus(_ status: AVPlayer.TimeControlStatus) {
        switch status {
        case .playing:
            isPlaying = true
            lastError = nil
            cancelStallWatchdog()
        case .waitingToPlayAtSpecifiedRate:
            // Buffering or stalled: we're still "trying", but arm a watchdog so a
            // stream that never delivers audio gets reconnected instead of
            // hanging silently with isPlaying == true.
            isPlaying = true
            startStallWatchdog()
        case .paused:
            isPlaying = false
            cancelStallWatchdog()
        @unknown default:
            break
        }
    }

    private func startStallWatchdog() {
        guard !isReconnecting else { return }
        stallWatchdog?.cancel()
        let gen = streamGeneration
        stallWatchdog = Task { @MainActor [weak self] in
            guard let self else { return }
            try? await Task.sleep(for: .seconds(self.stallTimeout))
            guard !Task.isCancelled, self.streamGeneration == gen else { return }
            if self.player?.timeControlStatus != .playing, !self.isReconnecting {
                self.log?.append(.warn, "Playback stalled for \(Int(self.stallTimeout))s — forcing reconnect", source: "audio.player")
                self.handleStreamFailure(reason: "Playback stalled")
            }
        }
    }

    private func cancelStallWatchdog() {
        stallWatchdog?.cancel()
        stallWatchdog = nil
    }

    // MARK: - Stream diagnostics

    private func updateBufferHealth() {
        guard let item = playerItem else { return }
        let ranges = item.loadedTimeRanges
        guard let range = ranges.first?.timeRangeValue else { return }
        let currentTime = item.currentTime()
        let bufferedEnd = CMTimeAdd(range.start, range.duration)
        guard bufferedEnd.isNumeric, currentTime.isNumeric else { return }
        let delta = CMTimeGetSeconds(bufferedEnd) - CMTimeGetSeconds(currentTime)
        if delta.isFinite {
            bufferHealth = max(0, delta)
        }
    }

    private func updateAccessLog() {
        guard let accessLog = playerItem?.accessLog(),
              let event = accessLog.events.last else { return }
        if event.observedBitrate > 0 {
            currentBitrate = event.observedBitrate / 1000
        }
        let totalBytes = accessLog.events.reduce(Int64(0)) { sum, e in
            e.numberOfBytesTransferred > 0 ? sum + e.numberOfBytesTransferred : sum
        }
        if totalBytes > 0 {
            dataReceived = totalBytes
        }
        if event.startupTime > 0 {
            latency = event.startupTime
        }
    }
}

// MARK: - AVPlayerItemMetadataOutputPushDelegate

extension StreamPlayer: AVPlayerItemMetadataOutputPushDelegate {
    func metadataOutput(
        _ output: AVPlayerItemMetadataOutput,
        didOutputTimedMetadataGroups groups: [AVTimedMetadataGroup],
        from track: AVPlayerItemTrack?
    ) {
        guard output === metadataOutput else { return }
        for group in groups {
            for item in group.items {
                guard let key = item.commonKey?.rawValue
                        ?? item.key as? String
                        ?? item.identifier?.rawValue,
                      let rawValue = item.value as? String
                else { continue }

                let value = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
                if value.isEmpty {
                    icyMetadata.removeValue(forKey: key)
                } else {
                    icyMetadata[key] = value
                }

                if key == "title" || key.lowercased().contains("streamtitle") {
                    nowPlayingTitle = value.isEmpty ? nil : value
                    if !value.isEmpty {
                        log?.append(.info, "ICY StreamTitle: \(value)", source: "icy.client")
                    }
                }
            }
        }
    }
}

// Known transient-class CoreMedia codes (ICY pump resets, HTTP range hiccups,
// timebase resets). Logged as warnings instead of errors; AVPlayerItem.failed
// itself is still terminal so we always reconnect.
private func isMpegTransientError(_ error: NSError) -> Bool {
    guard error.domain == "CoreMediaErrorDomain" else { return false }
    let transient: Set<Int> = [-12640, -12860, -12783, -12539, -12540, -12753, -15514]
    return transient.contains(error.code)
}
