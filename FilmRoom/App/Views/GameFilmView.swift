import PhotosUI
import SwiftUI
import UniformTypeIdentifiers
import FilmRoomKit

/// The film room: play list | video + transport | tagging panel.
/// Laid out for an iPad Air in landscape (and a Mac window). Both side
/// panels can be hidden, and full screen hides everything but the video
/// and transport.
struct GameFilmView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    let gameID: UUID

    @State private var playback = PlaybackController()
    @State private var jogStart: Int?
    @State private var showPlayList = true
    @State private var showTagPanel = true
    @State private var fullScreen = false
    /// Portrait iPad (about 820 pt wide) or a narrow Mac window: the tag
    /// panel goes under the video and the play list opens as a sheet.
    @State private var isCompact = false
    @State private var showPlayListSheet = false
    @AppStorage("loopCurrentPlay") private var loopCurrentPlay = true
    @AppStorage("autoplayOnSelect") private var autoplayOnSelect = true
    @AppStorage("onePlayPerClip") private var onePlayPerClip = true

    // Adding clips between reps.
    @State private var newClipItems: [PhotosPickerItem] = []
    @State private var showClipFiles = false
    @State private var isAddingClips = false
    /// After clips are added, play the first new one once the video reloads.
    @State private var pendingJumpToPlay: Int?
    /// Clip chosen from the "…" menu for deletion (the one at the playhead),
    /// so a clip with no plays left can still be removed.
    @State private var pendingClipDelete: UUID?

    // Player tracking.
    @State private var draft = TagDraft()
    @AppStorage("showTrackBoxes") private var showTrackBoxes = true
    @AppStorage("trackNewClips") private var trackNewClips = false
    @State private var review: TrackReview?

    private struct TrackReview: Identifiable {
        var playID: UUID
        var playNumber: Int
        var focusTrackID: Int?
        var id: UUID { playID }
    }

    private var game: Game? { model.game(gameID) }

    var body: some View {
        if let game, let team = model.team(game.teamID) {
            let currentIndex = playback.currentPlayIndex.flatMap { game.plays.indices.contains($0) ? $0 : nil }
            GeometryReader { geo in
                let compact = geo.size.width < 1000
                Group {
                    if compact {
                        VStack(spacing: 0) {
                            // Priority: the video keeps its full 16:9 height and
                            // the tag panel (which scrolls) takes what is left.
                            videoColumn(game: game, team: team, currentIndex: currentIndex)
                                .layoutPriority(1)
                            if showTagPanel && !fullScreen {
                                Divider()
                                tagPanel(game: game, team: team, currentIndex: currentIndex)
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                            } else {
                                Spacer(minLength: 0)
                            }
                        }
                    } else {
                        HStack(spacing: 0) {
                            if showPlayList && !fullScreen {
                                PlayListView(game: game, team: team, currentIndex: currentIndex,
                                             onSelect: { select($0, in: game) })
                                    .frame(width: 230)
                                Divider()
                            }
                            VStack(spacing: 0) {
                                videoColumn(game: game, team: team, currentIndex: currentIndex)
                                Spacer(minLength: 0)
                            }
                            .frame(maxWidth: .infinity)
                            if showTagPanel && !fullScreen {
                                Divider()
                                tagPanel(game: game, team: team, currentIndex: currentIndex)
                                    .frame(width: 320)
                            }
                        }
                    }
                }
                .onChange(of: compact, initial: true) { _, value in isCompact = value }
            }
            .sheet(isPresented: $showPlayListSheet) {
                NavigationStack {
                    PlayListView(game: game, team: team, currentIndex: currentIndex,
                                 onSelect: { index in
                                     showPlayListSheet = false
                                     select(index, in: game)
                                 })
                        .navigationTitle("Plays")
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Done") { showPlayListSheet = false }
                            }
                        }
                }
            }
            .navigationTitle(game.title)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(fullScreen ? .hidden : .visible, for: .navigationBar)
            .statusBarHidden(fullScreen)
            #endif
            .toolbar { toolbarButtons }
            // Reload whenever the clip list changes (first open, clips
            // added or deleted), keeping the playhead where it was.
            .task(id: game.clips.map(\.id)) { await reloadVideo() }
            .onChange(of: newClipItems) { _, items in
                guard !items.isEmpty else { return }
                Task {
                    await addClips { try await IncomingVideoLoader.fromPhotos(items) }
                    newClipItems = []
                }
            }
            .fileImporter(isPresented: $showClipFiles, allowedContentTypes: [.movie],
                          allowsMultipleSelection: true) { result in
                Task { await addClips { try IncomingVideoLoader.fromFiles(try result.get()) } }
            }
            .confirmationDialog("Delete the clip at the playhead?",
                                isPresented: Binding(get: { pendingClipDelete != nil },
                                                     set: { if !$0 { pendingClipDelete = nil } }),
                                titleVisibility: .visible) {
                Button("Delete clip and its plays", role: .destructive) {
                    if let id = pendingClipDelete { model.removeClip(id, from: game.id) }
                    pendingClipDelete = nil
                }
            } message: {
                Text("Frees space on this iPad. Any plays and tags from this clip are removed too, and this can't be undone.")
            }
            .sheet(item: $review) { r in
                TrackReviewSheet(gameID: game.id, playID: r.playID, playNumber: r.playNumber,
                                 focusTrackID: r.focusTrackID,
                                 onJump: { t in
                                     playback.pause()
                                     playback.seek(to: t)
                                 })
            }
            .task(id: game.plays.map(\.id)) { model.tracking.load(playIDs: game.plays.map(\.id)) }
            .overlay {
                if isAddingClips {
                    ProgressView("Adding clips…")
                        .padding()
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                }
            }
            .onDisappear { playback.unload() }
            .onChange(of: game.plays.map { $0.start..<$0.end }) { _, ranges in
                playback.playRanges = ranges
                updateLoop(game)
            }
            .onChange(of: currentIndex) { _, _ in
                updateLoop(game)
                draft.reset()
            }
            .onChange(of: loopCurrentPlay) { _, _ in updateLoop(game) }
        } else {
            ContentUnavailableView("Film not found", systemImage: "film")
        }
    }

    // MARK: Pieces

    private func videoColumn(game: Game, team: Team, currentIndex: Int?) -> some View {
        VStack(spacing: 0) {
            video(game: game, team: team, index: currentIndex)
            TransportBar(playback: playback, game: game, currentIndex: currentIndex,
                         loopCurrentPlay: $loopCurrentPlay,
                         autoplayOnSelect: $autoplayOnSelect,
                         onNewPlay: { markSnap(game) },
                         onEndPlay: { endPlay(game) },
                         onJumpPlay: { jump(to: $0, in: game, autoplay: false) })
        }
    }

    private func tagPanel(game: Game, team: Team, currentIndex: Int?) -> some View {
        let play = currentIndex.map { game.plays[$0] }
        return TagPanel(gameID: game.id, team: team,
                        play: play,
                        playNumber: currentIndex.map { $0 + 1 },
                        playback: playback,
                        draft: draft,
                        tracking: play.flatMap { model.tracking.results[$0.id] },
                        isTracking: play.map { model.tracking.isQueued($0.id) } ?? false,
                        onTrack: { if let play { model.trackPlay(play, in: game) } },
                        onReviewTracks: {
                            if let play, let i = currentIndex { review = TrackReview(playID: play.id, playNumber: i + 1) }
                        })
    }

    private func video(game: Game, team: Team, index: Int?) -> some View {
        let play = index.map { game.plays[$0] }
        return PlayerSurface(player: playback.player)
            // All-22 film is 16:9; fill the column's width instead of
            // letterboxing inside a square box.
            .aspectRatio(16.0 / 9.0, contentMode: .fit)
            .frame(maxWidth: .infinity)
            // ignoresSafeAreaEdges: [] keeps the black from bleeding up
            // under the navigation bar and hiding the title.
            .background(Color.black, ignoresSafeAreaEdges: [])
            // Before the jog gesture, so a tap picks a player and a
            // sideways drag still jogs.
            .overlay {
                if showTrackBoxes, let play, let tracking = model.tracking.results[play.id] {
                    TrackOverlay(tracking: tracking, game: game, team: team,
                                 preferredSide: play.unit.flatMap(PlayerSide.init(unit:)),
                                 playback: playback, highlighted: Set(draft.selected),
                                 onTapTrack: { id in tapTrack(id, play: play, tracking: tracking, team: team, index: index) })
                }
            }
            .overlay(alignment: .bottomLeading) {
                if let play, let p = model.tracking.progress[play.id] {
                    ProgressView(value: p) { Text("Tracking players").font(.caption2.bold()) }
                        .frame(width: 140)
                        .padding(6)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 6))
                        .padding(8)
                }
            }
            .gesture(jogGesture)
            .overlay(alignment: .topLeading) {
                Text(index.map { "Play \($0 + 1)" } ?? "Between plays")
                    .font(.caption.bold())
                    .padding(6)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 6))
                    .padding(8)
            }
            .overlay(alignment: .topTrailing) {
                Button(fullScreen ? "Exit full screen" : "Full screen",
                       systemImage: fullScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right") {
                    withAnimation { fullScreen.toggle() }
                }
                .labelStyle(.iconOnly)
                .padding(8)
                .background(.ultraThinMaterial, in: Circle())
                .padding(8)
                .keyboardShortcut("f", modifiers: [])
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

    @ToolbarContentBuilder
    private var toolbarButtons: some ToolbarContent {
        // The between-reps button: pick the clip DJI Fly just saved and it
        // becomes the next play and starts playing.
        ToolbarItem(placement: .primaryAction) {
            PhotosPicker(selection: $newClipItems, maxSelectionCount: nil,
                         selectionBehavior: .ordered, matching: .videos) {
                Label("Add clips", systemImage: "plus.rectangle.on.rectangle")
            }
            .disabled(isAddingClips)
        }
        ToolbarItem(placement: .primaryAction) {
            Menu("More", systemImage: "ellipsis.circle") {
                Button("Add clips from Files", systemImage: "folder") { showClipFiles = true }
                Toggle("Each new clip is one play", isOn: $onePlayPerClip)
                Divider()
                Button("Track players in this play", systemImage: "person.crop.rectangle.stack") {
                    if let game, let i = playback.currentPlayIndex, game.plays.indices.contains(i) {
                        model.trackPlay(game.plays[i], in: game)
                    }
                }
                Button("Track every untracked play", systemImage: "rectangle.stack.badge.person.crop") {
                    if let game {
                        for play in game.plays where model.tracking.results[play.id] == nil {
                            model.trackPlay(play, in: game)
                        }
                    }
                }
                Toggle("Track new clips automatically", isOn: $trackNewClips)
                Toggle("Show player boxes", isOn: $showTrackBoxes)
                Divider()
                Button("Delete clip at playhead", systemImage: "film.stack", role: .destructive) {
                    if let game, let i = game.clipIndex(at: playback.currentSeconds) {
                        pendingClipDelete = game.clips[i].id
                    }
                }
            }
        }
        ToolbarItemGroup(placement: .primaryAction) {
            Button("Undo", systemImage: "arrow.uturn.backward") { undoManager?.undo() }
            Button("Redo", systemImage: "arrow.uturn.forward") { undoManager?.redo() }
            Button(showPlayList && !isCompact ? "Hide plays" : "Show plays", systemImage: "sidebar.left") {
                if isCompact {
                    showPlayListSheet = true
                } else {
                    withAnimation { showPlayList.toggle() }
                }
            }
            Button(showTagPanel ? "Hide tagging" : "Show tagging", systemImage: "sidebar.right") {
                withAnimation { showTagPanel.toggle() }
            }
        }
    }

    // MARK: Actions

    private func reloadVideo() async {
        model.undoManager = undoManager
        guard let game = model.game(gameID) else { return }
        let entries = game.clips.compactMap { clip in model.videoURL(for: clip).map { (url: $0, clip: clip) } }
        if entries.isEmpty {
            playback.unload()
        } else {
            do {
                try await playback.load(clips: entries, frameRate: game.frameRate,
                                        duration: game.durationSeconds, resumeAt: playback.currentSeconds)
            } catch {
                model.lastError = "Couldn't open the video: \(error.localizedDescription)"
            }
        }
        playback.playRanges = game.plays.map { $0.start..<$0.end }
        if let index = pendingJumpToPlay {
            pendingJumpToPlay = nil
            jump(to: index, in: game, autoplay: true)
        }
    }

    private func addClips(_ load: () async throws -> [IncomingVideo]) async {
        isAddingClips = true
        defer { isAddingClips = false }
        do {
            let videos = try await load()
            guard !videos.isEmpty else { return }
            let playsBefore = model.game(gameID)?.plays.count ?? 0
            let failed = try await model.importClips(videos, into: gameID, onePlayPerClip: onePlayPerClip)
            if failed > 0 { model.lastError = "\(failed) clip(s) couldn't be imported." }
            if let game = model.game(gameID), game.plays.count > playsBefore {
                pendingJumpToPlay = playsBefore
                if trackNewClips {
                    for play in game.plays[playsBefore...] { model.trackPlay(play, in: game) }
                }
            }
        } catch {
            model.lastError = "Adding clips failed: \(error.localizedDescription)"
        }
    }

    /// Tapping a play in the list. Autoplay and loop are toggles in the
    /// transport bar and are remembered between launches.
    private func select(_ index: Int, in game: Game) {
        jump(to: index, in: game, autoplay: autoplayOnSelect)
    }

    private func jump(to index: Int, in game: Game, autoplay: Bool) {
        guard game.plays.indices.contains(index) else { return }
        let play = game.plays[index]
        playback.loopRange = loopCurrentPlay ? play.start..<play.end : nil
        playback.seek(to: play.start)
        if autoplay { playback.play() } else { playback.pause() }
    }

    private func updateLoop(_ game: Game) {
        guard loopCurrentPlay, let i = playback.currentPlayIndex, game.plays.indices.contains(i) else {
            playback.loopRange = nil
            return
        }
        // Loop wrap-around happens inside one tick (seek back before the UI
        // sees the next play), so this only fires when the user moved to
        // another play by scrubbing, jogging or the list.
        let play = game.plays[i]
        playback.loopRange = play.start..<play.end
    }

    /// A tap on a player's box: with a stat picked, add that player to the
    /// tag; otherwise open "who is this?" to fix the number.
    private func tapTrack(_ id: Int, play: Play, tracking: PlayTracking, team: Team, index: Int?) {
        guard let track = tracking.track(id) else { return }
        let side = play.unit.flatMap(PlayerSide.init(unit:))
        if draft.kind != nil, let player = tracking.player(for: track, in: team, preferredSide: side) {
            draft.toggle(player.id)
        } else if let index {
            playback.pause()
            review = TrackReview(playID: play.id, playNumber: index + 1, focusTrackID: id)
        }
    }

    private func markSnap(_ game: Game) {
        let t = playback.currentSeconds
        model.updateGame(game.id, undoName: "New Play") { g in
            PlaySplitter.markSnap(&g.plays, at: t, duration: g.durationSeconds, frameRate: g.frameRate,
                                  clipBoundaries: g.clipBoundaries)
        }
    }

    private func endPlay(_ game: Game) {
        let t = playback.currentSeconds
        model.updateGame(game.id, undoName: "End Play") { g in
            PlaySplitter.endPlay(&g.plays, at: t, frameRate: g.frameRate)
        }
    }
}

struct PlayListView: View {
    @Environment(AppModel.self) private var model
    let game: Game
    let team: Team
    let currentIndex: Int?
    let onSelect: (Int) -> Void
    @State private var pendingDelete: Int?
    @State private var pendingClipDelete: UUID?

    var body: some View {
        List {
            if game.plays.isEmpty {
                Text(game.clips.isEmpty
                     ? "Tap Add clips to bring in drone clips. Each clip becomes a play."
                     : "Scrub to a snap and tap New Play (N) to start splitting. Tap End Play (E) after the whistle to cut out the huddle.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            ForEach(Array(game.plays.enumerated()), id: \.element.id) { index, play in
                Button { onSelect(index) } label: {
                    HStack(alignment: .top) {
                        Text("\(index + 1)").font(.headline.monospacedDigit()).frame(width: 32, alignment: .leading)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(summary(play)).font(.subheadline).lineLimit(2)
                            Text("\(String(format: "%.1f", play.duration))s · \(tagCount(play))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .listRowBackground(index == currentIndex ? Color.accentColor.opacity(0.2) : nil)
                .contextMenu {
                    // Only within one clip: a play never spans two clips.
                    if index + 1 < game.plays.count,
                       game.clipIndex(at: play.start) == game.clipIndex(at: game.plays[index + 1].start) {
                        Button("Merge with next", systemImage: "arrow.down.to.line") {
                            model.updateGame(game.id, undoName: "Merge Plays") { PlaySplitter.mergeWithNext(&$0.plays, index: index) }
                        }
                    }
                    Button("Delete play", systemImage: "trash", role: .destructive) { pendingDelete = index }
                    if let c = game.clipIndex(at: play.start) {
                        Button("Delete clip video", systemImage: "film.stack", role: .destructive) {
                            pendingClipDelete = game.clips[c].id
                        }
                    }
                }
            }
        }
        .listStyle(.plain)
        .confirmationDialog("Delete this play?",
                            isPresented: Binding(get: { pendingDelete != nil },
                                                 set: { if !$0 { pendingDelete = nil } }),
                            titleVisibility: .visible) {
            Button("Delete play and its tags", role: .destructive) {
                if let i = pendingDelete {
                    model.updateGame(game.id, undoName: "Delete Play") { g in
                        PlaySplitter.delete(&g.plays, index: i, clipBoundaries: g.clipBoundaries)
                    }
                }
                pendingDelete = nil
            }
        } message: {
            Text("You can undo this.")
        }
        .confirmationDialog("Delete this clip's video?",
                            isPresented: Binding(get: { pendingClipDelete != nil },
                                                 set: { if !$0 { pendingClipDelete = nil } }),
                            titleVisibility: .visible) {
            Button("Delete clip and its plays", role: .destructive) {
                if let id = pendingClipDelete { model.removeClip(id, from: game.id) }
                pendingClipDelete = nil
            }
        } message: {
            Text("Frees space on this iPad. The plays and tags from this clip are removed too, and this can't be undone.")
        }
    }

    private func tagCount(_ play: Play) -> String {
        play.tags.count == 1 ? "1 tag" : "\(play.tags.count) tags"
    }

    /// Play info if entered (O/D/K, down & distance, play type), otherwise
    /// what was tagged ("Sack #55 #90"), otherwise "Untagged".
    private func summary(_ play: Play) -> String {
        var parts: [String] = []
        if let unit = play.unit { parts.append(unit.rawValue) }
        if let down = play.down { parts.append(play.distance.map { "\(down)&\($0)" } ?? "\(down) down") }
        if !play.playType.isEmpty { parts.append(play.playType) }
        if !parts.isEmpty { return parts.joined(separator: " · ") }
        let tagged: [String] = play.tags.map { tag in
            let numbers = tag.playerIDs.compactMap { id in team.player(id).map { "#\($0.number)" } }
            return ([tag.kind.title] + numbers).joined(separator: " ")
        }
        return tagged.isEmpty ? "Untagged" : tagged.joined(separator: " · ")
    }
}

struct TransportBar: View {
    let playback: PlaybackController
    let game: Game
    let currentIndex: Int?
    @Binding var loopCurrentPlay: Bool
    @Binding var autoplayOnSelect: Bool
    let onNewPlay: () -> Void
    let onEndPlay: () -> Void
    let onJumpPlay: (Int) -> Void

    var body: some View {
        VStack(spacing: 8) {
            FilmTimeline(playback: playback, plays: game.plays, duration: game.durationSeconds)

            // Fine scrub within the current play (or the whole film when the
            // playhead is between plays). Tap jumps straight there.
            HStack {
                Text(game.frameRate.timecode(playback.currentSeconds))
                    .font(.caption.monospacedDigit())
                    .frame(width: 70, alignment: .leading)
                ScrubBar(playback: playback, range: scrubRange)
                Text("f \(playback.currentFrame)")
                    .font(.caption.monospacedDigit())
                    .frame(width: 64, alignment: .trailing)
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

            // Two short rows instead of one long one, so nothing wraps in
            // the ~630 pt center column (landscape) or in portrait.
            HStack(spacing: 10) {
                Picker("Speed", selection: Binding(get: { playback.playbackRate }, set: { playback.playbackRate = $0 })) {
                    Text("¼x").tag(Float(0.25))
                    Text("½x").tag(Float(0.5))
                    Text("1x").tag(Float(1))
                    Text("2x").tag(Float(2))
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 200)
                Toggle("Loop", isOn: $loopCurrentPlay)
                    .toggleStyle(.button)
                    .fixedSize()
                Toggle("Autoplay", isOn: $autoplayOnSelect)
                    .toggleStyle(.button)
                    .fixedSize()
                Spacer(minLength: 0)
            }
            HStack(spacing: 10) {
                Spacer(minLength: 0)
                Button("End play", systemImage: "stop.circle", action: onEndPlay)
                    .keyboardShortcut("e", modifiers: [])
                    .buttonStyle(.bordered)
                    .fixedSize()
                    .disabled(currentIndex == nil)
                Button("New play", systemImage: "scissors", action: onNewPlay)
                    .keyboardShortcut("n", modifiers: [])
                    .buttonStyle(.borderedProminent)
                    .fixedSize()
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
