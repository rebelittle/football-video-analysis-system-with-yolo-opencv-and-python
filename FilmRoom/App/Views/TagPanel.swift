import SwiftUI
import FilmRoomKit

/// Tag the current play: pick a stat, tap the defenders' numbers, Save.
/// A solo tackle is three taps. Two players on a sack = a half-sack each;
/// two or more on a tackle = an assisted tackle each (NCAA scoring, see
/// StatLedger).
struct TagPanel: View {
    @Environment(AppModel.self) private var model
    let gameID: UUID
    let team: Team
    let play: Play?
    let playNumber: Int?
    let playback: PlaybackController
    /// Shared with the video, so tapping a tracked player's box adds them.
    let draft: TagDraft
    /// Player tracking for this play, when it has been run.
    let tracking: PlayTracking?
    let isTracking: Bool
    let onTrack: () -> Void
    let onReviewTracks: () -> Void

    @State private var showAllPlayers = false

    private var kind: StatKind? { draft.kind }
    private var selected: [UUID] { draft.selected }

    var body: some View {
        if let play, let playNumber {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Play \(playNumber)").font(.title3.bold())
                    statPicker
                    trackedPlayers(play)
                    playerGrid
                    saveRow(play)
                    Divider()
                    tagList(play)
                    Divider()
                    PlayInfoEditor(gameID: gameID, play: play)
                }
                .padding()
            }
            .onChange(of: play.id) { _, _ in reset() }
        } else {
            ContentUnavailableView("No play here",
                                   systemImage: "scissors",
                                   description: Text("Scrub to the snap and tap New Play to split the film, then tag stats here."))
        }
    }

    // MARK: Pieces

    private var statPicker: some View {
        // Adaptive columns: 4 across in the 320 pt side panel, more in
        // portrait where the panel spans the full width.
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 64, maximum: 110), spacing: 8)], spacing: 8) {
            ForEach(StatKind.allCases, id: \.self) { k in
                Button {
                    draft.kind = k
                    if k.isSinglePlayerOnly, selected.count > 1 { draft.selected = Array(selected.prefix(1)) }
                } label: {
                    Text(k.title)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .tint(kind == k ? Color.accentColor : Color.gray)
                .font(.callout.bold())
            }
        }
    }

    private var playerGrid: some View {
        let players = showAllPlayers ? team.players.sorted { $0.number < $1.number } : team.defenders
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Players").font(.headline)
                Spacer()
                Toggle("All", isOn: $showAllPlayers).toggleStyle(.button).font(.caption)
            }
            if players.isEmpty {
                Text("Add players on the team's Roster tab.").font(.caption).foregroundStyle(.secondary)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 50, maximum: 76), spacing: 6)], spacing: 6) {
                ForEach(players) { p in
                    Button { toggle(p.id) } label: {
                        Text("\(p.number)")
                            .font(.headline.monospacedDigit())
                            .frame(maxWidth: .infinity, minHeight: 36)
                    }
                    .buttonStyle(.bordered)
                    .tint(selected.contains(p.id) ? Color.accentColor : Color.gray)
                    .accessibilityLabel(p.label)
                }
            }
        }
    }

    private func saveRow(_ play: Play) -> some View {
        // Validate without reading the playhead, so this panel doesn't
        // redraw every frame during playback.
        let problem = kind.flatMap { StatLedger.validate(StatTag(kind: $0, playerIDs: selected)) }
        return HStack {
            Text(hint).font(.caption).foregroundStyle(.secondary)
            Spacer()
            Button("Save tag") {
                guard let kind else { return }
                let tag = StatTag(kind: kind, playerIDs: selected, videoSeconds: playback.currentSeconds)
                model.updatePlay(gameID: gameID, playID: play.id, undoName: "Tag \(kind.title)") { $0.tags.append(tag) }
                reset()
            }
            .buttonStyle(.borderedProminent)
            .disabled(kind == nil || problem != nil)
        }
    }

    private var hint: String {
        guard let kind else { return "Pick a stat" }
        if selected.isEmpty { return "Tap jersey numbers" }
        switch (kind, selected.count) {
        case (.sack, 2): return "Half-sack each"
        case (.sack, 1): return "Solo sack (also a tackle + TFL)"
        case (.tackle, 1), (.tackleForLoss, 1): return "Solo"
        case (.tackle, _), (.tackleForLoss, _): return "Assisted each"
        case (.sack, _): return "Assisted sack each (½)"
        default: return ""
        }
    }

    private func tagList(_ play: Play) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Tags on this play").font(.headline)
            if play.tags.isEmpty {
                Text("None yet").font(.caption).foregroundStyle(.secondary)
            }
            ForEach(play.tags) { tag in
                HStack {
                    Text(tag.kind.title).bold()
                    Text(tag.playerIDs.compactMap { team.player($0)?.label }.joined(separator: ", "))
                    Spacer()
                    if let t = tag.videoSeconds {
                        Button("Go to tag", systemImage: "arrow.uturn.backward") { playback.seek(to: t) }
                            .labelStyle(.iconOnly)
                    }
                    Button("Delete tag", systemImage: "trash", role: .destructive) {
                        model.updatePlay(gameID: gameID, playID: play.id, undoName: "Delete Tag") { p in
                            p.tags.removeAll { $0.id == tag.id }
                        }
                    }
                    .labelStyle(.iconOnly)
                }
                .font(.callout)
            }
        }
    }

    private func toggle(_ id: UUID) { draft.toggle(id) }

    private func reset() { draft.reset() }

    /// Players the tracker found on this play, first in line for tagging.
    @ViewBuilder
    private func trackedPlayers(_ play: Play) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("On the field").font(.headline)
                Spacer()
                if isTracking {
                    ProgressView().controlSize(.small)
                } else if tracking == nil {
                    Button("Track players", systemImage: "person.crop.rectangle.stack", action: onTrack)
                        .font(.caption)
                } else {
                    Button("Fix numbers", systemImage: "pencil", action: onReviewTracks)
                        .font(.caption)
                }
            }
            if let tracking {
                let side = play.unit.flatMap(PlayerSide.init(unit:))
                let found = tracking.players(in: team, preferredSide: side)
                if found.isEmpty {
                    Text("No numbers read yet. Tap Fix numbers, or tap a box on the video.")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 50, maximum: 76), spacing: 6)], spacing: 6) {
                        ForEach(found) { p in
                            Button { toggle(p.id) } label: {
                                Text("\(p.number)")
                                    .font(.headline.monospacedDigit())
                                    .frame(maxWidth: .infinity, minHeight: 36)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(selected.contains(p.id) ? Color.accentColor : Color.secondary)
                            .accessibilityLabel(p.label)
                        }
                    }
                    Text("Pick a stat, then tap players here or their boxes on the video.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// Hudl-style play columns, useful for offense and defense review alike.
struct PlayInfoEditor: View {
    @Environment(AppModel.self) private var model
    let gameID: UUID
    let play: Play

    var body: some View {
        DisclosureGroup("Play info") {
            VStack(alignment: .leading, spacing: 10) {
                Picker("Unit", selection: bind(\.unit)) {
                    Text("–").tag(PlayUnit?.none)
                    ForEach(PlayUnit.allCases, id: \.self) { Text($0.rawValue).tag(PlayUnit?.some($0)) }
                }
                .pickerStyle(.segmented)
                HStack {
                    Picker("Down", selection: bind(\.down)) {
                        Text("–").tag(Int?.none)
                        ForEach(1...4, id: \.self) { Text("\($0)").tag(Int?.some($0)) }
                    }
                    TextField("Dist", value: bind(\.distance), format: IntegerFormatStyle<Int>()).frame(width: 60)
                    TextField("Yard ln", value: bind(\.yardLine), format: IntegerFormatStyle<Int>()).frame(width: 70)
                }
                TextField("Play type (Run, Pass, Blitz…)", text: bind(\.playType))
                TextField("Result (Complete, Sack, TD…)", text: bind(\.result))
                TextField("Gain/Loss", value: bind(\.gainLoss), format: IntegerFormatStyle<Int>())
                TextField("Notes", text: bind(\.notes), axis: .vertical)
            }
            .textFieldStyle(.roundedBorder)
            .padding(.top, 6)
        }
    }

    private func bind<T>(_ keyPath: WritableKeyPath<Play, T>) -> Binding<T> {
        Binding(get: { play[keyPath: keyPath] },
                set: { value in
                    model.updatePlay(gameID: gameID, playID: play.id, undoName: "Play Info") { $0[keyPath: keyPath] = value }
                })
    }
}
