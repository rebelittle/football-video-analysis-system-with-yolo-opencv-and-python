import AVFoundation
import SwiftUI
import FilmRoomKit

/// Check and fix what tracking found on one play: teach the app which
/// jersey color is which unit, and set numbers it couldn't read (from
/// above, many numbers can't be read; one tap here fixes the whole play).
struct TrackReviewSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let gameID: UUID
    let playID: UUID
    let playNumber: Int
    let focusTrackID: Int?
    /// Jump the film to a timeline time (sheet closes).
    let onJump: (Double) -> Void

    @State private var path: [Int] = []
    @State private var groupChoices: [KitChoice] = [.defense, .offense]

    var body: some View {
        NavigationStack(path: $path) {
            content
                .navigationTitle("Players in play \(playNumber)")
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                }
                .navigationDestination(for: Int.self) { id in
                    TrackEditor(gameID: gameID, playID: playID, trackID: id, onJump: { t in
                        dismiss()
                        onJump(t)
                    })
                }
        }
        .onAppear { if let focusTrackID { path = [focusTrackID] } }
    }

    @ViewBuilder
    private var content: some View {
        if let game = model.game(gameID), let team = model.team(game.teamID),
           let play = game.plays.first(where: { $0.id == playID }) {
            if let tracking = model.tracking.results[playID] {
                List {
                    summary(tracking, game: game, team: team, play: play)
                    colors(tracking, game: game, team: team)
                    tracks(tracking, team: team, play: play)
                }
            } else if let p = model.tracking.progress[playID] {
                ProgressView("Tracking players…", value: p)
                    .padding()
            } else {
                ContentUnavailableView {
                    Label("Not tracked yet", systemImage: "person.crop.rectangle.stack")
                } actions: {
                    Button("Track players") { model.trackPlay(play, in: game) }
                        .buttonStyle(.borderedProminent)
                }
            }
        } else {
            ContentUnavailableView("Play not found", systemImage: "film")
        }
    }

    private func summary(_ tracking: PlayTracking, game: Game, team: Team, play: Play) -> some View {
        let active = tracking.tracks.filter { !$0.isIgnored && $0.samples.count >= 4 }
        let numbered = active.filter { $0.number != nil }.count
        return Section {
            LabeledContent("Tracked", value: "\(active.count)")
            LabeledContent("Numbered", value: "\(numbered)")
            LabeledContent("Model", value: tracking.detector)
            LabeledContent("Tracked as", value: (tracking.cameraView ?? .allTwentyTwo).title)
            Picker("Camera view", selection: Binding(
                get: { game.cameraView },
                set: { view in model.updateGame(game.id, undoName: "Camera View") { $0.cameraView = view } })) {
                ForEach(CameraView.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            if let p = model.tracking.progress[playID] {
                ProgressView("Re-running…", value: p)
            } else {
                Button("Track this play again", systemImage: "arrow.clockwise") { model.trackPlay(play, in: game) }
            }
        } footer: {
            Text("Camera view sets how tracking is tuned for this whole practice or game. After changing it, track the play again. Tracking a play again starts it fresh, including numbers you set, so fix numbers after the last run.")
        }
    }

    @ViewBuilder
    private func colors(_ tracking: PlayTracking, game: Game, team: Team) -> some View {
        Section {
            if team.kits.isEmpty {
                if tracking.groupColors.count == 2 {
                    ForEach(0..<2, id: \.self) { g in
                        HStack {
                            Swatch(color: tracking.groupColors[g].swiftUIColor)
                            Picker("Jersey \(g + 1)", selection: $groupChoices[g]) {
                                ForEach(KitChoice.allCases) { Text($0.title).tag($0) }
                            }
                        }
                    }
                    Button("Save jersey colors") {
                        let kits = (0..<2).map { g in
                            JerseyKit(name: groupChoices[g].title, color: tracking.groupColors[g], side: groupChoices[g].side)
                        }
                        model.updateTeam(team.id, undoName: "Jersey Colors") { $0.kits = kits }
                        model.relabelTrackedPlays(teamID: team.id)
                    }
                } else {
                    Text("Not enough players were tracked to tell the jerseys apart.").foregroundStyle(.secondary)
                }
            } else {
                ForEach(team.kits) { kit in
                    HStack {
                        Swatch(color: kit.color.swiftUIColor)
                        Picker(kit.name, selection: Binding(
                            get: { KitChoice(side: kit.side) },
                            set: { choice in
                                model.updateTeam(team.id, undoName: "Jersey Colors") { t in
                                    if let i = t.kits.firstIndex(where: { $0.id == kit.id }) {
                                        t.kits[i].side = choice.side
                                        t.kits[i].name = choice.title
                                    }
                                }
                                model.relabelTrackedPlays(teamID: team.id)
                            })) {
                            ForEach(KitChoice.allCases) { Text($0.title).tag($0) }
                        }
                    }
                }
                Button("Forget jersey colors", role: .destructive) {
                    model.updateTeam(team.id, undoName: "Jersey Colors") { $0.kits = [] }
                    model.relabelTrackedPlays(teamID: team.id)
                }
            }
        } header: {
            Text("Jersey colors")
        } footer: {
            Text("Saved for the team, so every play is split the same way. Change them if practice jerseys change.")
        }
    }

    private func tracks(_ tracking: PlayTracking, team: Team, play: Play) -> some View {
        let side = play.unit.flatMap(PlayerSide.init(unit:))
        let shown = tracking.tracks
            .filter { $0.samples.count >= 4 || $0.manualNumber != nil }
            .sorted { a, b in
                // Unnumbered first: those need the coach.
                if (a.number == nil) != (b.number == nil) { return a.number == nil }
                return (a.number ?? 0, a.id) < (b.number ?? 0, b.id)
            }
        return Section("Players (tap to fix)") {
            ForEach(shown) { track in
                NavigationLink(value: track.id) {
                    HStack(spacing: 12) {
                        TrackThumbnail(gameID: gameID, tracking: tracking, track: track)
                            .frame(width: 44, height: 56)
                        Swatch(color: track.displayColor(team: team, tracking: tracking))
                        VStack(alignment: .leading) {
                            if track.isIgnored {
                                Text("Not a player").foregroundStyle(.secondary)
                            } else if let n = track.number {
                                Text(tracking.player(for: track, in: team, preferredSide: side)?.label ?? "#\(n)").bold()
                            } else {
                                Text("No number").foregroundStyle(.orange)
                            }
                            Text(detail(track)).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }

    private func detail(_ track: PlayerTrack) -> String {
        if track.manualNumber != nil { return "Set by you" }
        if track.autoNumber != nil { return "Read \(Int(track.autoConfidence * 100))% sure from \(track.readings.count) reads" }
        return track.readings.isEmpty ? "Number never visible" : "\(track.readings.count) unclear reads"
    }
}

/// Fix one track: pick the number from the roster, or mark it as not a
/// player (an official or a coach).
struct TrackEditor: View {
    @Environment(AppModel.self) private var model
    let gameID: UUID
    let playID: UUID
    let trackID: Int
    let onJump: (Double) -> Void

    var body: some View {
        if let game = model.game(gameID), let team = model.team(game.teamID),
           let tracking = model.tracking.results[playID], let track = tracking.track(trackID) {
            let kit = track.kitID.flatMap { id in team.kits.first { $0.id == id } }
            let players = team.players
                .filter { p in kit.map { $0.side == nil || $0.allows(p) } ?? true }
                .sorted { $0.number < $1.number }
            let numbers = Array(Set(players.map(\.number))).sorted()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(alignment: .top, spacing: 16) {
                        TrackThumbnail(gameID: gameID, tracking: tracking, track: track)
                            .frame(width: 120, height: 150)
                        VStack(alignment: .leading, spacing: 8) {
                            Text(track.number.map { "#\($0)" } ?? "No number").font(.largeTitle.bold())
                            if let best = track.bestSample,
                               let t = tracking.timelineSeconds(atFrame: best.frame, in: game) {
                                Button("Show on video", systemImage: "play.rectangle") { onJump(t) }
                            }
                            Toggle("Not a player", isOn: Binding(
                                get: { track.isIgnored },
                                set: { value in edit(team) { $0.isIgnored = value } }))
                            if track.manualNumber != nil {
                                Button("Use the number read from video") { edit(team) { $0.manualNumber = nil } }
                            }
                        }
                    }
                    Text(kit?.side == nil && kit != nil ? "Opponent: pick any number" : "Roster numbers")
                        .font(.headline)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 52, maximum: 76), spacing: 6)], spacing: 6) {
                        ForEach(kit?.side == nil && kit != nil ? Array(0...99) : numbers, id: \.self) { n in
                            Button { edit(team) { $0.manualNumber = n; $0.isIgnored = false } } label: {
                                Text("\(n)").font(.headline.monospacedDigit()).frame(maxWidth: .infinity, minHeight: 36)
                            }
                            .buttonStyle(.bordered)
                            .tint(track.number == n ? Color.accentColor : Color.gray)
                        }
                    }
                    if numbers.isEmpty && kit?.side != nil {
                        Text("Add players on the team's Roster tab.").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .padding()
            }
            .navigationTitle("Track \(track.id)")
        } else {
            ContentUnavailableView("Track not found", systemImage: "questionmark")
        }
    }

    private func edit(_ team: Team, _ change: @escaping (inout PlayerTrack) -> Void) {
        model.tracking.update(playID, team: team) { t in
            if let i = t.tracks.firstIndex(where: { $0.id == trackID }) { change(&t.tracks[i]) }
        }
    }
}

/// The video frame where the player looked biggest, cropped to them.
struct TrackThumbnail: View {
    @Environment(AppModel.self) private var model
    let gameID: UUID
    let tracking: PlayTracking
    let track: PlayerTrack
    @State private var image: CGImage?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6).fill(.quaternary)
            if let image {
                Image(decorative: image, scale: 1).resizable().scaledToFit()
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .task(id: track.id) { image = await load() }
    }

    private func load() async -> CGImage? {
        guard let game = model.game(gameID), let clip = game.clips.first(where: { $0.id == tracking.clipID }),
              let url = model.videoURL(for: clip), let sample = track.bestSample else { return nil }
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let time = CMTime(seconds: tracking.clipSeconds(atFrame: sample.frame), preferredTimescale: 600)
        guard let frame = try? await generator.image(at: time).image else { return nil }
        let w = Double(frame.width), h = Double(frame.height), b = sample.box
        // A little room around the player.
        let pad = 0.3
        let rect = CGRect(x: (b.x - b.width * pad) * w, y: (b.y - b.height * pad) * h,
                          width: b.width * (1 + 2 * pad) * w, height: b.height * (1 + 2 * pad) * h)
            .intersection(CGRect(x: 0, y: 0, width: w, height: h))
        return frame.cropping(to: rect.integral)
    }
}

struct Swatch: View {
    let color: Color
    var body: some View {
        Circle().fill(color).overlay(Circle().stroke(.secondary, lineWidth: 0.5)).frame(width: 18, height: 18)
    }
}

/// What a jersey color means for the roster.
enum KitChoice: String, CaseIterable, Identifiable, Hashable {
    case defense, offense, specialTeams, opponent
    var id: String { rawValue }
    var title: String {
        switch self {
        case .defense: "Defense"
        case .offense: "Offense"
        case .specialTeams: "Special teams"
        case .opponent: "Opponent"
        }
    }
    var side: PlayerSide? {
        switch self {
        case .defense: .defense
        case .offense: .offense
        case .specialTeams: .specialTeams
        case .opponent: nil
        }
    }
    init(side: PlayerSide?) {
        switch side {
        case .defense?: self = .defense
        case .offense?: self = .offense
        case .specialTeams?: self = .specialTeams
        case .both?: self = .defense
        case nil: self = .opponent
        }
    }
}

extension PlayerSide {
    /// The Hudl O/D/K column of a play, as a roster side.
    init?(unit: PlayUnit) {
        switch unit {
        case .offense: self = .offense
        case .defense: self = .defense
        case .kicking: self = .specialTeams
        }
    }
}
