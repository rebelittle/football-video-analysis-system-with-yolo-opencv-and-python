import SwiftUI
import FilmRoomKit

/// The film room: play list | video + transport | tagging panel.
/// Laid out for an iPad in landscape (and a Mac window).
struct GameFilmView: View {
    @Environment(AppModel.self) private var model
    let gameID: UUID

    @State private var playback = PlaybackController()
    @State private var loopCurrentPlay = true
    @State private var jogStart: Int?

    private var game: Game? { model.game(gameID) }

    var body: some View {
        if let game, let team = model.team(game.teamID) {
            let currentIndex = PlaySplitter.index(of: playback.currentSeconds, in: game.plays)
            HStack(spacing: 0) {
                PlayListView(game: game, currentIndex: currentIndex, onSelect: { jump(to: $0, in: game, autoplay: true) })
                    .frame(width: 230)
                Divider()
                VStack(spacing: 0) {
                    PlayerSurface(player: playback.player)
                        .gesture(jogGesture)
                        .overlay(alignment: .topLeading) { overlayLabel(game: game, index: currentIndex) }
                    TransportBar(playback: playback, game: game, currentIndex: currentIndex,
                                 loopCurrentPlay: $loopCurrentPlay,
                                 onNewPlay: { markSnap(game) },
                                 onJumpPlay: { jump(to: $0, in: game, autoplay: false) })
                }
                Divider()
                TagPanel(gameID: game.id, team: team,
                         play: currentIndex.map { game.plays[$0] },
                         playNumber: currentIndex.map { $0 + 1 },
                         playback: playback)
                    .frame(width: 330)
            }
            .navigationTitle(game.title)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .task(id: gameID) {
                if let url = model.videoURL(for: game) {
                    playback.load(url: url, frameRate: game.frameRate, duration: game.durationSeconds)
                }
            }
            .onDisappear { playback.unload() }
            .onChange(of: currentIndex) { _, _ in updateLoop(game) }
            .onChange(of: loopCurrentPlay) { _, _ in updateLoop(game) }
        } else {
            ContentUnavailableView("Film not found", systemImage: "film")
        }
    }

    /// Drag sideways on the video to jog frame by frame (about 6 points per frame).
    private var jogGesture: some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { value in
                if jogStart == nil { playback.pause(); jogStart = playback.currentFrame }
                let target = (jogStart ?? 0) + Int(value.translation.width / 6)
                if target != playback.currentFrame { playback.step(target - playback.currentFrame) }
            }
            .onEnded { _ in jogStart = nil }
    }

    private func overlayLabel(game: Game, index: Int?) -> some View {
        Text(index.map { "Play \($0 + 1)" } ?? "No play")
            .font(.caption.bold())
            .padding(6)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 6))
            .padding(8)
    }

    private func jump(to index: Int, in game: Game, autoplay: Bool) {
        guard game.plays.indices.contains(index) else { return }
        let play = game.plays[index]
        playback.loopRange = loopCurrentPlay ? play.start..<play.end : nil
        playback.seek(to: play.start)
        if autoplay { playback.play() }
    }

    private func updateLoop(_ game: Game) {
        guard loopCurrentPlay, let i = PlaySplitter.index(of: playback.currentSeconds, in: game.plays) else {
            playback.loopRange = nil
            return
        }
        // Loop wrap-around happens inside one tick (seek back before the UI
        // sees the next play), so this only fires when the user moved to
        // another play by scrubbing, jogging or the list.
        let play = game.plays[i]
        playback.loopRange = play.start..<play.end
    }

    private func markSnap(_ game: Game) {
        let t = playback.currentSeconds
        model.updateGame(game.id) { g in
            PlaySplitter.markSnap(&g.plays, at: t, duration: g.durationSeconds, frameRate: g.frameRate)
        }
    }
}

struct PlayListView: View {
    @Environment(AppModel.self) private var model
    let game: Game
    let currentIndex: Int?
    let onSelect: (Int) -> Void

    var body: some View {
        List {
            if game.plays.isEmpty {
                Text("Scrub to a snap and tap New Play (N) to start splitting.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            ForEach(Array(game.plays.enumerated()), id: \.element.id) { index, play in
                Button { onSelect(index) } label: {
                    HStack {
                        Text("\(index + 1)").font(.headline.monospacedDigit()).frame(width: 32, alignment: .leading)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(summary(play)).font(.subheadline)
                            Text("\(String(format: "%.1f", play.duration))s · \(play.tags.count) tags")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .listRowBackground(index == currentIndex ? Color.accentColor.opacity(0.2) : nil)
                .contextMenu {
                    Button("Merge with next") {
                        model.updateGame(game.id) { PlaySplitter.mergeWithNext(&$0.plays, index: index) }
                    }
                    Button("Delete play", role: .destructive) {
                        model.updateGame(game.id) { g in
                            // Deleting gives the time back to the previous play.
                            if index > 0 { g.plays[index - 1].end = g.plays[index].end }
                            g.plays.remove(at: index)
                        }
                    }
                }
            }
        }
        .listStyle(.plain)
    }

    private func summary(_ play: Play) -> String {
        var parts: [String] = []
        if let unit = play.unit { parts.append(unit.rawValue) }
        if let down = play.down { parts.append(play.distance.map { "\(down)&\($0)" } ?? "\(down)") }
        if !play.playType.isEmpty { parts.append(play.playType) }
        return parts.isEmpty ? "Play" : parts.joined(separator: " · ")
    }
}

struct TransportBar: View {
    let playback: PlaybackController
    let game: Game
    let currentIndex: Int?
    @Binding var loopCurrentPlay: Bool
    let onNewPlay: () -> Void
    let onJumpPlay: (Int) -> Void

    var body: some View {
        VStack(spacing: 8) {
            // Scrub within the current play when there is one, which gives
            // fine control on a long practice file; else the whole video.
            let range = scrubRange
            HStack {
                Text(game.frameRate.timecode(playback.currentSeconds))
                    .font(.caption.monospacedDigit())
                    .frame(width: 80, alignment: .leading)
                Slider(value: Binding(get: { min(max(playback.currentSeconds, range.lowerBound), range.upperBound) },
                                      set: { playback.seek(to: $0) }),
                       in: range)
                Text("f \(playback.currentFrame)")
                    .font(.caption.monospacedDigit())
                    .frame(width: 70, alignment: .trailing)
            }

            HStack(spacing: 18) {
                Button("Previous play", systemImage: "backward.end.fill") { onJumpPlay((currentIndex ?? 1) - 1) }
                    .keyboardShortcut(.upArrow, modifiers: [])
                Button("Back 10 frames", systemImage: "gobackward") { playback.step(-10) }
                    .keyboardShortcut(.leftArrow, modifiers: .shift)
                Button("Back 1 frame", systemImage: "chevron.left") { playback.step(-1) }
                    .keyboardShortcut(.leftArrow, modifiers: [])
                Button(playback.isPlaying ? "Pause" : "Play",
                       systemImage: playback.isPlaying ? "pause.fill" : "play.fill") { playback.togglePlay() }
                    .keyboardShortcut(.space, modifiers: [])
                    .font(.title2)
                Button("Forward 1 frame", systemImage: "chevron.right") { playback.step(1) }
                    .keyboardShortcut(.rightArrow, modifiers: [])
                Button("Forward 10 frames", systemImage: "goforward") { playback.step(10) }
                    .keyboardShortcut(.rightArrow, modifiers: .shift)
                Button("Next play", systemImage: "forward.end.fill") { onJumpPlay((currentIndex ?? -1) + 1) }
                    .keyboardShortcut(.downArrow, modifiers: [])
            }
            .labelStyle(.iconOnly)

            HStack {
                Picker("Speed", selection: Binding(get: { playback.playbackRate }, set: { playback.playbackRate = $0 })) {
                    Text("¼x").tag(Float(0.25))
                    Text("½x").tag(Float(0.5))
                    Text("1x").tag(Float(1))
                    Text("2x").tag(Float(2))
                }
                .pickerStyle(.segmented)
                .frame(width: 200)
                Toggle("Loop play", isOn: $loopCurrentPlay)
                    .toggleStyle(.button)
                Spacer()
                Button("New play here", systemImage: "scissors", action: onNewPlay)
                    .keyboardShortcut("n", modifiers: [])
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(12)
    }

    private var scrubRange: ClosedRange<Double> {
        let end = max(game.durationSeconds, 0.01)
        guard let i = currentIndex, game.plays.indices.contains(i) else { return 0...end }
        let play = game.plays[i]
        return play.end > play.start ? play.start...play.end : 0...end
    }
}
