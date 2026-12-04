import SwiftUI
import RadioBrowserKit

struct PlayerPanel: View {
    @Environment(AppState.self) private var state
    @Environment(\.appColors) private var colors

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [colors.bgPanel, colors.bgPanel2],
                startPoint: .top,
                endPoint: .bottom
            )

            VStack(spacing: 0) {
                CoverArtView()
                StationMetaView()
                NowPlayingView()
                Spacer(minLength: 0)
                TransportView()
            }
            .padding(.horizontal, AppLayout.playerPaddingH)
            .padding(.top, AppLayout.playerPaddingT)
            .padding(.bottom, AppLayout.playerPaddingB)
        }
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(colors.border)
                .frame(width: 0.5)
        }
    }
}

// MARK: - Cover Art

private struct CoverArtView: View {
    @Environment(AppState.self) private var state
    @Environment(\.appColors) private var colors
    @State private var artworkImage: NSImage?

    var body: some View {
        let station = state.currentStation
        let (c1, c2) = station?.gradientColors ?? (Color.gray, Color.black)

        ZStack {
            RoundedRectangle(cornerRadius: AppLayout.rLg)
                .fill(
                    LinearGradient(
                        colors: [c1, c2],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )

            if let artworkImage {
                Image(nsImage: artworkImage)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
            } else if let station {
                Text(station.glyph)
                    .font(.system(size: 96, weight: .heavy, design: .default))
                    .foregroundStyle(.white.opacity(0.95))
                    .shadow(color: .black.opacity(0.3), radius: 10, x: 0, y: 4)
                    .tracking(-3)
            } else {
                Image("CoverDefault")
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
            }

            VStack {
                HStack {
                    LivePill()
                    Spacer()
                    QualityBadge()
                }
                .padding(14)
                Spacer()
                HStack {
                    Spacer()
                    FavoriteOverlay()
                }
                .padding(12)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: AppLayout.rLg))
        // Shadow must come after clipShape so it isn't clipped away.
        .shadow(color: .black.opacity(0.18), radius: 16, x: 0, y: 10)
        .shadow(color: .black.opacity(0.08), radius: 4, x: 0, y: 2)
        // Thin border keeps white-background artwork from blending into the panel.
        .overlay(
            RoundedRectangle(cornerRadius: AppLayout.rLg)
                .strokeBorder(.black.opacity(0.08), lineWidth: 0.5)
        )
        .task(id: station?.stationuuid) {
            artworkImage = nil
            guard let station else { return }
            let img = await ArtworkCache.shared.image(
                for: station.stationuuid,
                faviconURL: station.favicon
            )
            // Station may have changed while the favicon loaded.
            guard !Task.isCancelled else { return }
            artworkImage = img
        }
    }
}

private struct LivePill: View {
    @Environment(AppState.self) private var state

    var body: some View {
        if state.isPlaying {
            HStack(spacing: 6) {
                Circle()
                    .fill(Color(hex: 0xFF4040))
                    .frame(width: 6, height: 6)
                    .shadow(color: Color(hex: 0xFF4040), radius: 3)
                Text("LIVE")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white)
                    .tracking(0.6)
            }
            .padding(.vertical, 4)
            .padding(.leading, 8)
            .padding(.trailing, 9)
            .background(.black.opacity(0.4))
            .background(.ultraThinMaterial.opacity(0.3))
            .clipShape(Capsule())
        }
    }
}

private struct QualityBadge: View {
    @Environment(AppState.self) private var state

    var body: some View {
        if let station = state.currentStation {
            let codec = station.codecDisplay.flatMap { $0.isEmpty ? nil : $0 }
            let br = station.bitrateFormatted
            if codec != nil || br != nil {
                HStack(spacing: 0) {
                    if let codec {
                        Text(codec)
                    }
                    if let br {
                        if codec != nil { Text(verbatim: " · ") }
                        Text(br)
                    }
                }
                .font(.system(size: 10, weight: .regular, design: .monospaced))
                .foregroundStyle(.white.opacity(0.85))
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(.black.opacity(0.35))
                .background(.ultraThinMaterial.opacity(0.3))
                .clipShape(RoundedRectangle(cornerRadius: 5))
            }
        }
    }
}

private struct FavoriteOverlay: View {
    @Environment(AppState.self) private var state
    @Environment(\.appColors) private var colors

    var body: some View {
        if let station = state.currentStation {
            Button {
                state.toggleFavorite(station)
            } label: {
                Image(systemName: state.isFavorite(station) ? "star.fill" : "star")
                    .font(.system(size: 14))
                    .foregroundStyle(Color(hex: 0xDBC850))
                    .frame(width: 36, height: 36)
                    .background(.black.opacity(0.5))
                    .background(.ultraThinMaterial.opacity(0.3))
                    .clipShape(Circle())
                    .overlay(
                        Circle().strokeBorder(.white.opacity(0.18), lineWidth: 0.5)
                    )
            }
            .buttonStyle(.plain)
            .accessibilityLabel(state.isFavorite(station)
                                ? String(localized: "Remove from favorites")
                                : String(localized: "Add to favorites"))
        }
    }
}

// MARK: - Station Meta

private struct StationMetaView: View {
    @Environment(AppState.self) private var state
    @Environment(\.appColors) private var colors

    var body: some View {
        let station = state.currentStation
        let tags = station.map { Array($0.tagList.prefix(4)) } ?? []

        VStack(alignment: .leading, spacing: 0) {
            Text(station?.name ?? " ")
                .font(Typography.stationName)
                .foregroundStyle(colors.fg)
                .tracking(-0.5)
                .lineLimit(1)
                .padding(.bottom, 6)

            // Country · language · votes
            HStack(spacing: 8) {
                Text(station?.countryFlag ?? "  ")
                    .font(.system(size: 14))
                Text(station?.countryName ?? "—")
                    .font(.system(size: 12))
                    .foregroundStyle(colors.fg2)
                Text(verbatim: "·")
                    .foregroundStyle(colors.fg4)
                let langText = station?.language.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 } ?? "—"
                Text(langText)
                    .font(.system(size: 12))
                    .foregroundStyle(colors.fg2)
                    .lineLimit(1)
                Text(verbatim: "·")
                    .foregroundStyle(colors.fg4)
                HStack(spacing: 2) {
                    Text(station?.votesLocalized ?? "0")
                        .font(.system(size: 12))
                        .foregroundStyle(colors.fg2)
                    Text(verbatim: "★")
                        .font(.system(size: 11))
                        .foregroundStyle(colors.fg2)
                }
            }
            .padding(.top, 8)

            // Tags — invisible sentinel keeps row height when tags list is empty
            HStack(spacing: 6) {
                ForEach(tags, id: \.self) { tag in
                    Text(tag)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(colors.fg2)
                        .lineLimit(1)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3)
                        .background(colors.bgPill)
                        .clipShape(Capsule())
                }
                Text(verbatim: " ")
                    .font(.system(size: 11, weight: .medium))
                    .padding(.vertical, 3)
                    .opacity(0)
            }
            .padding(.top, 10)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 22)
        .opacity(station == nil ? 0 : 1)
        .animation(.easeInOut(duration: 0.15), value: station?.stationuuid)
    }
}

// MARK: - Now Playing

private struct NowPlayingView: View {
    @Environment(AppState.self) private var state
    @Environment(\.appColors) private var colors

    @State private var showSheet = false
    @State private var hovered = false

    private var parsed: (artist: String, title: String)? {
        guard let raw = state.nowPlayingTitle, !raw.isEmpty else { return nil }
        let parts = raw.components(separatedBy: " - ")
        guard parts.count >= 2 else { return nil }
        return (parts[0].trimmingCharacters(in: .whitespaces),
                parts.dropFirst().joined(separator: " - ").trimmingCharacters(in: .whitespaces))
    }

    private var isClickable: Bool { !state.currentTracks.isEmpty }

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 6)
                    .fill(LinearGradient(
                        colors: [Color(hex: 0xC45030), Color(hex: 0x6B1880)],
                        startPoint: .topLeading, endPoint: .bottomTrailing
                    ))
                if let img = state.currentTrackArtwork {
                    Image(nsImage: img)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .transition(.opacity.animation(.easeInOut(duration: 0.3)))
                }
            }
            .frame(width: 54, height: 54)
            .clipShape(RoundedRectangle(cornerRadius: 7))

            VStack(alignment: .leading, spacing: 2) {
                Text("NOW ON AIR")
                    .font(Typography.label)
                    .foregroundStyle(colors.accent.strong)
                    .tracking(0.8)
                Text(parsed?.title ?? state.nowPlayingTitle ?? "—")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(colors.fg)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text(parsed?.artist ?? "")
                    .font(Typography.meta)
                    .foregroundStyle(colors.fg3)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if isClickable {
                Image(systemName: "info.circle")
                    .font(.system(size: 13))
                    .foregroundStyle(colors.fg3)
                    .opacity(hovered ? 1 : 0)
            }
        }
        .padding(11)
        .background(colors.bgElevated)
        .overlay(
            RoundedRectangle(cornerRadius: AppLayout.rMd)
                .strokeBorder(colors.border, lineWidth: 0.5)
        )
        .clipShape(RoundedRectangle(cornerRadius: AppLayout.rMd))
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .pointingHandCursor(active: isClickable)
        .onTapGesture { if isClickable { showSheet = true } }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isClickable ? .isButton : [])
        .accessibilityAction { if isClickable { showSheet = true } }
        .padding(.top, 18)
        .sheet(isPresented: $showSheet) {
            TrackInfoSheet(
                stationName: state.currentStation?.name ?? "",
                tracks: state.currentTracks,
                onDismiss: { showSheet = false }
            )
            .environment(state)
            .environment(\.appColors, colors)
            .environment(\.layoutDirection, MyRadioApp.preferredLayoutDirection)
            .preferredColorScheme(state.theme.preferredColorScheme)
        }
    }
}

// MARK: - Transport (Play button + Volume + Utility bar)

private struct TransportView: View {
    @Environment(AppState.self) private var state
    @Environment(\.appColors) private var colors

    var body: some View {
        VStack(spacing: 14) {
            // Play button row
            PlayButton()

            // Volume row
            VolumeRow()

            // Utility bar
            UtilityBar()
        }
        .padding(.top, 16)
    }
}

private struct PlayButton: View {
    @Environment(AppState.self) private var state
    @Environment(\.appColors) private var colors

    var body: some View {
        Button {
            state.togglePlayPause()
        } label: {
            Image(systemName: state.isPlaying ? "stop.fill" : "play.fill")
                .font(.system(size: 22))
                .foregroundStyle(colors.bgWindow)
                .frame(width: AppLayout.playButtonSize, height: AppLayout.playButtonSize)
                .background(colors.fg)
                .clipShape(Circle())
                .shadow(color: .black.opacity(0.18), radius: 6, x: 0, y: 4)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(state.isPlaying ? String(localized: "Stop") : String(localized: "Play"))
    }
}

private struct VolumeRow: View {
    @Environment(AppState.self) private var state
    @Environment(\.appColors) private var colors

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "speaker.wave.2.fill")
                .font(.system(size: 12))
                .foregroundStyle(colors.fg3)
                .frame(width: 14)

            VolumeSlider()

            Text(verbatim: Int(state.volume * 100).formatted())
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(colors.fg3)
                .frame(minWidth: 24, alignment: .trailing)
        }
        .padding(.horizontal, 4)
    }
}

private struct VolumeSlider: View {
    @Environment(AppState.self) private var state
    @Environment(\.appColors) private var colors
    @Environment(\.layoutDirection) private var layoutDirection

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let knobSize: CGFloat = 12
            let travel = max(0, width - knobSize)
            let clampedVol = min(1, max(0, state.volume.isFinite ? state.volume : 0.65))
            let fillWidth = width * clampedVol
            // `.offset(x:)` ignores layoutDirection; mirror it manually in RTL
            // so the knob still tracks the visible fill edge inside [0, travel].
            let knobOffset = travel * clampedVol
            let knobX: CGFloat = layoutDirection == .rightToLeft ? -knobOffset : knobOffset

            ZStack(alignment: .leading) {
                // Track
                RoundedRectangle(cornerRadius: 2)
                    .fill(colors.bgPill)
                    .frame(height: 4)

                // Fill
                RoundedRectangle(cornerRadius: 2)
                    .fill(colors.fg2)
                    .frame(width: fillWidth, height: 4)

                // Knob
                Circle()
                    .fill(.white)
                    .frame(width: knobSize, height: knobSize)
                    .shadow(color: .black.opacity(0.2), radius: 1.5, x: 0, y: 1)
                    .shadow(color: .black.opacity(0.1), radius: 0, x: 0, y: 0)
                    .overlay(
                        Circle().strokeBorder(.black.opacity(0.1), lineWidth: 0.5)
                    )
                    .offset(x: knobX)
            }
            .frame(height: geo.size.height)
            .contentShape(Rectangle())
            .highPriorityGesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard width > 0 else { return }
                        let normalized = value.location.x / width
                        guard normalized.isFinite else { return }
                        state.volume = layoutDirection == .rightToLeft
                            ? max(0, min(1, 1 - normalized))
                            : max(0, min(1, normalized))
                    }
            )
        }
        .frame(height: 12)
        .accessibilityElement()
        .accessibilityLabel(String(localized: "Volume"))
        .accessibilityValue("\(Int((state.volume * 100).rounded()))%")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: state.volume = min(1, state.volume + 0.05)
            case .decrement: state.volume = max(0, state.volume - 0.05)
            @unknown default: break
            }
        }
    }
}

// MARK: - Utility bar

private struct UtilityBar: View {
    @Environment(AppState.self) private var state
    @Environment(\.appColors) private var colors

    var body: some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(colors.border)
                .frame(height: 0.5)
                .padding(.bottom, 12)

            HStack(spacing: 8) {
                UtilButton(
                    icon: "bed.double",
                    label: state.sleepTimer.isActive ? sleepCountdown : String(localized: "Sleep"),
                    isActive: state.sleepTimer.isActive,
                    action: { state.showSleepTimer = true }
                )
                UtilButton(icon: "arrow.down.right.and.arrow.up.left", label: String(localized: "Mini"), isActive: false, action: state.toggleMiniMode)

                let homepage: URL? = state.currentStation?.homepage.flatMap { raw in
                    guard !raw.isEmpty,
                          let url = URL(string: raw),
                          let scheme = url.scheme?.lowercased(),
                          scheme == "http" || scheme == "https",
                          !(url.host?.isEmpty ?? true) else { return nil }
                    return url
                }
                UtilButton(icon: "safari", label: nil, isActive: false,
                           dimmed: homepage == nil, title: String(localized: "Open station website")) {
                    if let url = homepage { NSWorkspace.shared.open(url) }
                }
            }
        }
        .padding(.top, 12)
    }

    private var sleepCountdown: String {
        DurationLabel.narrow(seconds: state.sleepTimer.remainingSeconds)
    }

}

private struct UtilButton: View {
    let icon: String
    let label: String?
    let isActive: Bool
    var dimmed: Bool = false
    var title: String? = nil
    var action: (() -> Void)?
    @Environment(\.appColors) private var colors

    var body: some View {
        Button {
            guard !dimmed else { return }
            action?()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 12))
                if let label {
                    Text(label)
                        .font(Typography.utility)
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .animation(.linear(duration: 0.25), value: label)
                }
            }
            .foregroundStyle(isActive ? colors.accent.strong : colors.fg2)
            .opacity(dimmed ? 0.35 : 1)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 7)
            .padding(.horizontal, 10)
            .background(
                RoundedRectangle(cornerRadius: AppLayout.rSm)
                    .fill(isActive ? colors.accent.soft : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: AppLayout.rSm)
                    .strokeBorder(isActive ? Color.clear : colors.border, lineWidth: 0.5)
            )
        }
        .buttonStyle(.plain)
        .disabled(dimmed)
        .help(title ?? "")
        .accessibilityLabel(label ?? title ?? icon)
    }
}
