import AppKit
import SwiftUI

/// What Apple Music is playing, with previous, play and next. Sits at the foot of the editor's sidebar.
struct PlayerView: View {
    /// Whether the editor shows the player. Off until asked for, because showing it asks for access to Music.
    static let isShownKey = "showsNowPlaying"

    @State private var player = MusicPlayer()

    var body: some View {
        PlayerCard(player: player, state: player.state, artwork: player.artwork)
            .task { await player.watch() }
    }
}

struct PlayerCard: View {
    let player: MusicPlayer
    let state: MusicPlayer.State
    let artwork: NSImage?

    var body: some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .overlay(alignment: .bottom) { progress }
            .background { backdrop }
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Now Playing")
    }

    @ViewBuilder private var content: some View {
        switch state {
        case .track(let now):
            VStack(spacing: 6) {
                HStack(spacing: 10) {
                    cover
                    VStack(alignment: .leading, spacing: 1) {
                        Text(now.title).font(.callout.weight(.semibold)).help(now.title)
                        Text(now.artist.isEmpty ? now.album : now.artist).font(.caption).foregroundStyle(.secondary)
                    }
                    .lineLimit(1)
                    Spacer(minLength: 0)
                }
                transport(isPlaying: now.isPlaying)
            }
        case .waiting:
            Text("Connecting to Music…").font(.callout).foregroundStyle(.secondary)
        case .stopped:
            VStack(spacing: 6) {
                Text("Nothing playing").font(.callout).foregroundStyle(.secondary)
                transport(isPlaying: false)
            }
        case .musicClosed:
            message("Music isn’t open") { Button("Open Music") { player.openMusic() } }
        case .noAccess:
            message("Curvebar needs permission to control Music") {
                Link("Open Settings", destination: URL(
                    string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!)
            }
        }
    }

    private var cover: some View {
        RoundedRectangle(cornerRadius: 7, style: .continuous)
            .fill(.primary.opacity(0.08))
            .overlay {
                if let artwork {
                    Image(nsImage: artwork).resizable().scaledToFill()
                } else {
                    Image(systemName: "music.note").foregroundStyle(.tertiary)
                }
            }
            .frame(width: 44, height: 44)
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            .accessibilityHidden(true)
    }

    /// The artwork's colors, softened.
    private var backdrop: some View {
        Color.primary.opacity(0.05)
            .overlay {
                if let artwork {
                    Image(nsImage: artwork).resizable().scaledToFill().blur(radius: 30, opaque: true).opacity(0.25)
                }
            }
            .clipped()
            .accessibilityHidden(true)
    }

    private func message(_ text: String, @ViewBuilder action: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            action().controlSize(.small)
        }
        .font(.callout)
    }

    private func transport(isPlaying: Bool) -> some View {
        HStack(spacing: 14) {
            button("Previous", "backward.fill", .callout) { player.previous() }
            button(isPlaying ? "Pause" : "Play", isPlaying ? "pause.fill" : "play.fill", .title3) { player.playPause() }
                .contentTransition(.symbolEffect(.replace))
            button("Next", "forward.fill", .callout) { player.next() }
        }
        .frame(maxWidth: .infinity)
    }

    private func button(_ title: String, _ symbol: String, _ font: Font, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(font).frame(width: 28, height: 24).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .help(title)
    }

    @ViewBuilder private var progress: some View {
        if case .track(let now) = state, now.duration > 0 {
            TimelineView(.animation(minimumInterval: 1, paused: !now.isPlaying)) { timeline in
                Rectangle()
                    .fill(.tint)
                    .scaleEffect(x: now.position(at: timeline.date) / now.duration, anchor: .leading)
                    .background(.primary.opacity(0.08))
            }
            .frame(height: 2)
            .accessibilityHidden(true)
        }
    }
}
