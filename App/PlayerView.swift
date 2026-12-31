import AppKit
import SwiftUI

/// What Apple Music is playing, with shuffle, previous, play, next and search. Sits at the foot of the editor's sidebar.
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
    @State private var isSearching = false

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
        case .waiting, .stopped, .musicClosed:
            if player.isOpening {
                Text("Opening Music…").font(.callout).foregroundStyle(.secondary)
            } else {
                idle
            }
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
        case .noAccess:
            message("Curvebar needs permission to control Music") {
                Link("Open Settings", destination: URL(
                    string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!)
            }
        }
    }

    /// Nothing to show yet, but Play and Shuffle still work: they open Music first if they have to.
    @ViewBuilder private var idle: some View {
        switch state {
        case .waiting:
            Text("Connecting to Music…").font(.callout).foregroundStyle(.secondary)
        case .stopped:
            VStack(spacing: 6) {
                Text("Nothing playing").font(.callout).foregroundStyle(.secondary)
                transport(isPlaying: false)
            }
        case .musicClosed:
            VStack(spacing: 6) {
                HStack {
                    Text("Music isn’t open").font(.callout).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    Button("Open") { player.openMusic() }
                        .controlSize(.small)
                        .accessibilityLabel("Open Music")
                        .help("Open Music")
                }
                transport(isPlaying: false, isOpen: false)
            }
        case .track, .noAccess:
            EmptyView()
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

    private func transport(isPlaying: Bool, isOpen: Bool = true) -> some View {
        HStack(spacing: 5) {
            button(isOpen ? "Shuffle" : "Shuffle Library", "shuffle", .callout) {
                if isOpen { player.toggleShuffle() } else { player.openMusicAndPlay(shuffled: true) }
            }
                .foregroundStyle(isOpen && player.isShuffling ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                .accessibilityAddTraits(isOpen && player.isShuffling ? .isSelected : [])
            button("Previous", "backward.fill", .callout) { player.previous() }.disabled(!isOpen)
            button(isPlaying ? "Pause" : "Play", isPlaying ? "pause.fill" : "play.fill", .title3) {
                if isOpen { player.playPause() } else { player.openMusicAndPlay() }
            }
                .contentTransition(.symbolEffect(.replace))
            button("Next", "forward.fill", .callout) { player.next() }.disabled(!isOpen)
            button("Search", "magnifyingglass", .callout) { isSearching = true }
                .foregroundStyle(.secondary)
                .popover(isPresented: $isSearching, arrowEdge: .trailing) {
                    MusicSearch(player: player) { isSearching = false }
                }
                .disabled(!isOpen)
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

/// Finds a song in the user's library and plays it, or hands the search over to Music.
struct MusicSearch: View {
    let player: MusicPlayer
    let close: () -> Void
    @State private var text = ""
    @State private var songs: [FoundSong] = []
    /// The term `songs` belongs to.
    @State private var searched = ""
    @FocusState private var isFocused: Bool

    private var term: String { text.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Search your library", text: $text)
                .textFieldStyle(.roundedBorder)
                .focused($isFocused)
                .onSubmit { if searched == term, let first = songs.first { play(first) } }
            if term.count > 1 {
                if searched != term {
                    Text("Searching…").foregroundStyle(.secondary)
                } else if songs.isEmpty {
                    Text("No songs found in your library").foregroundStyle(.secondary)
                }
                ForEach(songs) { song in
                    Button { play(song) } label: {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(song.title)
                            Text(song.artist).font(.caption).foregroundStyle(.secondary)
                        }
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                Divider()
                Button("Search All of Apple Music…") {
                    player.searchInMusic(term)
                    close()
                }
                .controlSize(.small)
                .help("Opens the search in Music")
            }
        }
        .font(.callout)
        .padding(12)
        .frame(width: 260)
        .onAppear { isFocused = true }
        .task(id: term) {
            // One letter matches most of a library.
            guard term.count > 1 else {
                songs = []
                searched = ""
                return
            }
            // Waits for a pause in the typing.
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            let found = await player.search(term)
            guard !Task.isCancelled else { return }
            songs = found
            searched = term
        }
    }

    private func play(_ song: FoundSong) {
        player.play(song)
        close()
    }
}
