import Foundation
import MediaPlayer
import AppKit
import RadioBrowserKit

/// Keeps macOS Now Playing (Control Center, media keys, AirPods) in sync with the app state.
@MainActor
final class NowPlayingController {
    // Weak: AppState owns this controller, so a strong back-reference would be a
    // retain cycle (and would keep AppState alive forever).
    private weak var state: AppState?
    private nonisolated(unsafe) var commandTargets: [(MPRemoteCommand, Any)] = []
    private var artworkTask: Task<Void, Never>?

    init(state: AppState) {
        self.state = state
        setupRemoteCommands()
        observe()
    }

    deinit {
        for (command, token) in commandTargets {
            command.removeTarget(token)
        }
    }

    // MARK: - Remote commands (media keys, AirPods, etc.)

    private func setupRemoteCommands() {
        let rc = MPRemoteCommandCenter.shared()

        rc.playCommand.isEnabled = true
        rc.pauseCommand.isEnabled = true
        rc.togglePlayPauseCommand.isEnabled = true
        rc.stopCommand.isEnabled = true
        rc.nextTrackCommand.isEnabled = false
        rc.previousTrackCommand.isEnabled = false

        // MediaRemote may invoke target closures on a background XPC queue, so
        // hop to @MainActor before touching AppState / AVPlayer.
        commandTargets = [
            (rc.playCommand, rc.playCommand.addTarget { [weak self] _ in
                Task { @MainActor [weak self] in self?.state?.resumeIfStopped() }
                return .success
            }),
            (rc.pauseCommand, rc.pauseCommand.addTarget { [weak self] _ in
                Task { @MainActor [weak self] in self?.state?.pauseIfPlaying() }
                return .success
            }),
            (rc.togglePlayPauseCommand, rc.togglePlayPauseCommand.addTarget { [weak self] _ in
                Task { @MainActor [weak self] in self?.state?.togglePlayPause() }
                return .success
            }),
            (rc.stopCommand, rc.stopCommand.addTarget { [weak self] _ in
                Task { @MainActor [weak self] in self?.state?.stopPlayback() }
                return .success
            }),
        ]
    }

    // MARK: - Observation loop

    private func observe() {
        withObservationTracking { [weak self] in
            self?.update()
        } onChange: {
            // [weak self]: when the controller is gone, stop re-registering so the
            // observation loop doesn't keep self alive indefinitely.
            Task { @MainActor [weak self] in self?.observe() }
        }
    }

    // MARK: - Info update

    private func update() {
        artworkTask?.cancel()
        artworkTask = nil

        guard let state else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            MPNowPlayingInfoCenter.default().playbackState = .stopped
            return
        }
        guard let station = state.currentStation else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            MPNowPlayingInfoCenter.default().playbackState = .stopped
            return
        }

        var info: [String: Any] = [
            MPNowPlayingInfoPropertyIsLiveStream:          true,
            MPNowPlayingInfoPropertyElapsedPlaybackTime:   0,
            MPNowPlayingInfoPropertyPlaybackRate:          state.isPlaying ? 1.0 : 0.0,
            MPMediaItemPropertyAlbumTitle:                 station.name,
        ]

        // Parse "Artist - Track" from ICY StreamTitle
        if let raw = state.nowPlayingTitle, !raw.isEmpty {
            let parts = raw.components(separatedBy: " - ")
            if parts.count >= 2 {
                info[MPMediaItemPropertyArtist] = parts[0].trimmingCharacters(in: .whitespaces)
                info[MPMediaItemPropertyTitle]  = parts.dropFirst().joined(separator: " - ")
                    .trimmingCharacters(in: .whitespaces)
            } else {
                info[MPMediaItemPropertyTitle]  = raw
                info[MPMediaItemPropertyArtist] = station.name
            }
        } else {
            info[MPMediaItemPropertyTitle]  = station.name
            info[MPMediaItemPropertyArtist] = String(localized: "Live")
        }

        MPNowPlayingInfoCenter.default().playbackState = state.isPlaying ? .playing : .paused

        // Artwork: prefer iTunes track art (owned by AppState); fall back to station favicon.
        // Access currentTrackArtwork synchronously so withObservationTracking re-fires on changes.
        if let trackImg = state.currentTrackArtwork,
           trackImg.size.width > 0, trackImg.size.height > 0 {
            var patched = info
            patched[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: trackImg.size) { _ in trackImg }
            MPNowPlayingInfoCenter.default().nowPlayingInfo = patched
        } else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = info
            let uuid    = station.stationuuid
            let favicon = station.favicon
            artworkTask = Task { @MainActor [weak self] in
                guard let nsImage = await ArtworkCache.shared.image(for: uuid, faviconURL: favicon),
                      !Task.isCancelled,
                      nsImage.size.width > 0, nsImage.size.height > 0 else { return }
                // Don't overwrite a newer station or iTunes track artwork that
                // arrived while the favicon was still downloading.
                guard let state = self?.state,
                      state.currentStation?.stationuuid == uuid,
                      state.currentTrackArtwork == nil else { return }
                let artwork = MPMediaItemArtwork(boundsSize: nsImage.size) { _ in nsImage }
                var patched = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? info
                patched[MPMediaItemPropertyArtwork] = artwork
                MPNowPlayingInfoCenter.default().nowPlayingInfo = patched
            }
        }
    }
}
