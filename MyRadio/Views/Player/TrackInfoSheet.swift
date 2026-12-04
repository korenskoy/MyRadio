import SwiftUI
import AVFoundation

struct TrackInfoSheet: View {
    let stationName: String
    let tracks: [iTunesTrack]
    let onDismiss: () -> Void

    @State private var selectedIndex = 0
    @State private var artworks: [Int: NSImage] = [:]
    @State private var previewPlayer: AVPlayer?
    @State private var isPreviewPlaying = false
    @State private var previewTimerTask: Task<Void, Never>?
    @State private var wasLivePlayingBeforePreview = false
    @Environment(AppState.self) private var state
    @Environment(\.appColors) private var colors

    private var track: iTunesTrack? {
        guard !tracks.isEmpty, selectedIndex < tracks.count else { return nil }
        return tracks[selectedIndex]
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 16)
                .fill(colors.bgWindow)

            VStack(spacing: 0) {
                header
                    .padding(.horizontal, 24)
                    .padding(.top, 20)
                    .padding(.bottom, 16)

                Divider()
                    .overlay(colors.border)

                if let t = track {
                    HStack(alignment: .top, spacing: 24) {
                        // Leading column: fixed artwork
                        artwork(for: t)
                            .padding(.leading, 24)
                            .padding(.vertical, 24)

                        // Trailing column: scrollable info
                        ScrollView {
                            info(for: t)
                                .padding(.horizontal, 24)
                                .padding(.vertical, 24)
                        }
                    }
                } else {
                    ContentUnavailableView("No track details available", systemImage: "music.note")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .frame(width: 890, height: 540)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .task(id: tracks.map(\.id)) {
            selectedIndex = 0
            artworks = [:]
            stopPreview(resumeLive: false)
            await loadArtworks()
        }
        .onDisappear { stopPreview(resumeLive: true) }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 12) {
            // NOW ON AIR pill
            HStack(spacing: 6) {
                Circle()
                    .fill(Color(hex: 0xFF4040))
                    .frame(width: 7, height: 7)
                Text("NOW ON AIR · \(stationName.uppercased())")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(colors.fg)
                    .lineLimit(1)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(colors.bgPill)
            .clipShape(Capsule())

            Spacer()

            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(colors.fg3)
                    .frame(width: 28, height: 28)
                    .background(colors.bgPill)
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
            .accessibilityLabel(String(localized: "Close"))
        }
    }

    // MARK: - Artwork

    private func artwork(for t: iTunesTrack) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12)
                .fill(Color.gray.opacity(0.15))
            if let img = artworks[t.id] {
                Image(nsImage: img)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .transition(.opacity.animation(.easeInOut(duration: 0.25)))
            }
        }
        .frame(width: 260, height: 260)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .shadow(color: .black.opacity(0.2), radius: 12, y: 6)
    }

    // MARK: - Info

    private func info(for t: iTunesTrack) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("MATCHED ON ITUNES")
                .font(.system(size: 10.5, weight: .bold))
                .foregroundStyle(colors.accent.strong)
                .tracking(0.6)
                .padding(.bottom, 8)

            Text(t.title)
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(colors.fg)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 4)

            Text(t.artist)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(colors.fg)
                .padding(.bottom, 3)

            HStack(spacing: 4) {
                Text("from").foregroundStyle(colors.fg3)
                Text(t.album).foregroundStyle(colors.fg2)
                if let y = t.year {
                    Text(verbatim: "· \(y.formatted(.number.grouping(.never)))").foregroundStyle(colors.fg3)
                }
            }
            .font(.system(size: 13))
            .padding(.bottom, 16)

            HStack(spacing: 20) {
                metaCell(label: "GENRE",   value: t.genre ?? "—")
                if let dur = t.duration { metaCell(label: "LENGTH", value: dur) }
                metaCell(label: "COUNTRY", value: t.country ?? "—")
                if let p = t.price, let c = t.currency, p > 0 {
                    metaCell(label: "ITUNES", value: p.formatted(.currency(code: c)))
                }
            }
            .padding(.bottom, 16)

            Divider().padding(.bottom, 16)

            HStack(spacing: 10) {
                previewButton(for: t)
                linkButton(label: "Apple Music",   icon: "apple.logo", url: t.trackViewURL)
                linkButton(label: "Spotify",       icon: "music.note", url: spotifyURL(for: t))
                linkButton(label: "YouTube Music", icon: "play.fill",  url: ytMusicURL(for: t))
            }
            .padding(.bottom, 16)

            if tracks.count > 1 { matchesList }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Meta cell

    private func metaCell(label: LocalizedStringKey, value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(colors.fg3)
                .tracking(0.5)
            Text(value)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(colors.fg)
        }
    }

    // MARK: - Preview button

    private func previewButton(for t: iTunesTrack) -> some View {
        let hasPreview = t.previewURL != nil
        return Button {
            togglePreview(for: t)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: isPreviewPlaying ? "stop.fill" : "play.fill")
                    .font(.system(size: 11))
                Text(isPreviewPlaying
                     ? String(localized: "Stop")
                     : String(localized: "Preview 30s"))
                    .font(.system(size: 13, weight: .semibold))
            }
            .foregroundStyle(hasPreview ? colors.accent.fg : colors.fg3)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(hasPreview ? colors.accent.accent : colors.bgPill)
            .clipShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!hasPreview)
        // Only respond when OUR preview item reaches its end, never the radio stream.
        .onReceive(NotificationCenter.default.publisher(for: AVPlayerItem.didPlayToEndTimeNotification)) { note in
            guard isPreviewPlaying,
                  let ended = note.object as? AVPlayerItem,
                  ended === previewPlayer?.currentItem else { return }
            stopPreview(resumeLive: true)
        }
    }

    private func linkButton(label: String, icon: String, url: String?) -> some View {
        Button {
            guard let s = url,
                  let u = URL(string: s),
                  let scheme = u.scheme?.lowercased(),
                  scheme == "http" || scheme == "https" else { return }
            NSWorkspace.shared.open(u)
        } label: {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 10))
                Text(label)
                    .font(.system(size: 12, weight: .medium))
            }
            .foregroundStyle(url != nil ? colors.fg : colors.fg3)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(colors.bgElevated)
            .overlay(
                Capsule().strokeBorder(colors.border, lineWidth: 0.5)
            )
            .clipShape(Capsule())
        }
        .buttonStyle(.plain)
        .opacity(url != nil ? 1 : 0.4)
        .disabled(url == nil)
    }

    // MARK: - Matches list

    private var matchesList: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("\(tracks.count) MATCHES · PICK THE RIGHT ONE")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(colors.accent.strong)
                .tracking(0.5)
                .padding(.bottom, 4)

            VStack(spacing: 4) {
                ForEach(Array(tracks.enumerated()), id: \.element.id) { idx, t in
                    matchRow(t, index: idx)
                }
            }
        }
    }

    private func matchRow(_ t: iTunesTrack, index: Int) -> some View {
        let selected = index == selectedIndex
        return Button {
            if selectedIndex != index {
                stopPreview(resumeLive: false)
                withAnimation(.easeInOut(duration: 0.15)) { selectedIndex = index }
            }
        } label: {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 4)
                        .fill(Color.gray.opacity(0.15))
                    if let img = artworks[t.id] {
                        Image(nsImage: img)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                    }
                }
                .frame(width: 32, height: 32)
                .clipShape(RoundedRectangle(cornerRadius: 4))

                VStack(alignment: .leading, spacing: 2) {
                    Text(t.title)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(colors.fg)
                        .lineLimit(1)
                    HStack(spacing: 4) {
                        Text(t.album).lineLimit(1)
                        if let year = t.year {
                            Text(verbatim: "·")
                            Text(verbatim: year.formatted(.number.grouping(.never)))
                        }
                    }
                    .font(.system(size: 11))
                    .foregroundStyle(colors.fg3)
                }

                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(selected ? colors.accent.soft : Color.clear)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Links

    private func spotifyURL(for t: iTunesTrack) -> String? {
        let query = "\(t.artist) \(t.title)"
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/?&+#%")
        return query.addingPercentEncoding(withAllowedCharacters: allowed)
            .map { "https://open.spotify.com/search/\($0)" }
    }

    private func ytMusicURL(for t: iTunesTrack) -> String? {
        var comps = URLComponents(string: "https://music.youtube.com/search")
        comps?.queryItems = [URLQueryItem(name: "q", value: "\(t.artist) \(t.title)")]
        return comps?.url?.absoluteString
    }

    // MARK: - Artwork loading

    private func loadArtworks() async {
        await withTaskGroup(of: (Int, NSImage?).self) { group in
            for t in tracks {
                guard let urlStr = t.artworkURL, let url = URL(string: urlStr) else { continue }
                let id = t.id
                group.addTask {
                    let img = await iTunesArtworkService.shared.image(from: url)
                    return (id, img)
                }
            }
            for await (id, img) in group {
                guard !Task.isCancelled else { return }
                if let img { artworks[id] = img }
            }
        }
    }

    // MARK: - Preview playback

    private func togglePreview(for t: iTunesTrack) {
        if isPreviewPlaying {
            stopPreview(resumeLive: true)
        } else {
            guard let urlStr = t.previewURL,
                  let url = URL(string: urlStr),
                  let scheme = url.scheme?.lowercased(),
                  scheme == "http" || scheme == "https" else { return }
            if state.isPlaying {
                wasLivePlayingBeforePreview = true
                state.pauseIfPlaying()
            }
            previewPlayer = AVPlayer(url: url)
            previewPlayer?.play()
            isPreviewPlaying = true
            previewTimerTask?.cancel()
            previewTimerTask = Task {
                try? await Task.sleep(nanoseconds: 31_000_000_000)
                guard !Task.isCancelled else { return }
                stopPreview(resumeLive: true)
            }
        }
    }

    private func stopPreview(resumeLive: Bool) {
        previewTimerTask?.cancel()
        previewTimerTask = nil
        previewPlayer?.pause()
        previewPlayer?.replaceCurrentItem(with: nil)
        previewPlayer = nil
        isPreviewPlaying = false
        if resumeLive && wasLivePlayingBeforePreview {
            wasLivePlayingBeforePreview = false
            state.resumeIfStopped()
        }
    }
}
