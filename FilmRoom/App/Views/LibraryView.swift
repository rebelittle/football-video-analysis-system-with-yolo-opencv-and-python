import PhotosUI
import SwiftUI
import UniformTypeIdentifiers
import FilmRoomKit

/// Home screen: teams (roster + stats) and film.
struct LibraryView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    @State private var showNewTeam = false
    @State private var pendingDelete: PendingDelete?

    /// Deleting a team or film also deletes video files, so it can't be
    /// undone; ask first.
    private enum PendingDelete: Identifiable {
        case team(UUID), game(UUID)
        var id: UUID { switch self { case .team(let id), .game(let id): id } }
    }
    @State private var newTeamName = ""
    @State private var showImport = false

    var body: some View {
        NavigationStack {
            List {
                Section("Teams") {
                    ForEach(model.library.teams) { team in
                        NavigationLink {
                            TeamView(teamID: team.id)
                        } label: {
                            LabeledContent(team.name, value: "\(team.players.count) players")
                        }
                    }
                    .onDelete { offsets in
                        if let i = offsets.first { pendingDelete = .team(model.library.teams[i].id) }
                    }
                    Button("New team", systemImage: "plus") { showNewTeam = true }
                }

                Section("Film") {
                    if model.library.games.isEmpty {
                        Text("Import drone or game film to start breaking it down.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(model.library.games) { game in
                        NavigationLink {
                            GameFilmView(gameID: game.id)
                        } label: {
                            VStack(alignment: .leading) {
                                Text(game.title).font(.headline)
                                Text("\(game.plays.count == 1 ? "1 play" : "\(game.plays.count) plays") · \(game.clips.count == 1 ? "1 clip" : "\(game.clips.count) clips") · \(String(format: "%.2f", game.frameRate.framesPerSecond)) fps · \(game.date.formatted(date: .abbreviated, time: .omitted))")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .onDelete { offsets in
                        if let i = offsets.first { pendingDelete = .game(model.library.games[i].id) }
                    }
                }
            }
            .navigationTitle("Film Room")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("Import film", systemImage: "square.and.arrow.down") { showImport = true }
                        .disabled(model.library.teams.isEmpty)
                }
            }
            .alert("New team", isPresented: $showNewTeam) {
                TextField("Team name", text: $newTeamName)
                Button("Create") {
                    let name = newTeamName.trimmingCharacters(in: .whitespaces)
                    if !name.isEmpty { model.addTeam(named: name) }
                    newTeamName = ""
                }
                Button("Cancel", role: .cancel) { newTeamName = "" }
            }
            .sheet(isPresented: $showImport) { ImportFilmSheet() }
            .onAppear { model.undoManager = undoManager }
            .confirmationDialog(deleteTitle,
                                isPresented: Binding(get: { pendingDelete != nil },
                                                     set: { if !$0 { pendingDelete = nil } }),
                                titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    switch pendingDelete {
                    case .team(let id): model.deleteTeam(id)
                    case .game(let id): model.deleteGame(id)
                    case nil: break
                    }
                    pendingDelete = nil
                }
            } message: {
                Text("This also deletes the video from this iPad and can't be undone.")
            }
            .alert("Problem", isPresented: Binding(get: { model.lastError != nil },
                                                   set: { if !$0 { model.lastError = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(model.lastError ?? "")
            }
        }
    }
}

extension LibraryView {
    private var deleteTitle: String {
        switch pendingDelete {
        case .team(let id): "Delete \(model.team(id)?.name ?? "team") and all its film?"
        case .game(let id): "Delete \(model.game(id)?.title ?? "this film")?"
        case nil: ""
        }
    }
}

/// New practice or game: pick a team, name it, then choose clips from
/// Photos (where DJI Fly saves downloads) or Files (SD card reader, USB
/// drive, AirDrop, film from another team). Many clips can be picked at once.
struct ImportFilmSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var teamID: UUID?
    @State private var title = ""
    @State private var opponent = ""
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var showFiles = false
    @State private var isImporting = false
    @State private var errorText: String?
    @AppStorage("onePlayPerClip") private var onePlayPerClip = true
    @AppStorage("lastCameraView") private var cameraView: CameraView = .allTwentyTwo

    var body: some View {
        NavigationStack {
            Form {
                Picker("Team", selection: $teamID) {
                    ForEach(model.library.teams) { Text($0.name).tag(Optional($0.id)) }
                }
                TextField("Title (e.g. Tue practice, team period)", text: $title)
                TextField("Opponent (optional)", text: $opponent)

                Section {
                    Picker("Camera view", selection: $cameraView) {
                        ForEach(CameraView.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                } footer: {
                    Text(cameraView.summary + " Player tracking is tuned for it; you can change it later from a play's tracking sheet.")
                }

                Section {
                    Toggle("Each clip is one play", isOn: $onePlayPerClip)
                } footer: {
                    Text("On when the drone is started and stopped for every rep. Turn off for one long recording or game film, then split plays by hand.")
                }

                Section {
                    PhotosPicker(selection: $photoItems, maxSelectionCount: nil,
                                 selectionBehavior: .ordered, matching: .videos) {
                        Label("Choose clips from Photos", systemImage: "photo.on.rectangle")
                    }
                    Button("Choose clips from Files", systemImage: "folder") { showFiles = true }
                } footer: {
                    Text("Clips are copied into the app and put in recording order when the files carry a date.")
                }
                .disabled(teamID == nil || isImporting)

                if isImporting { ProgressView("Importing…") }
                if let errorText { Text(errorText).foregroundStyle(.red) }
            }
            .navigationTitle("New practice or game")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .onAppear { teamID = teamID ?? model.library.teams.first?.id }
            .onChange(of: photoItems) { _, items in
                guard !items.isEmpty else { return }
                Task {
                    await runImport { try await IncomingVideoLoader.fromPhotos(items) }
                    photoItems = []
                }
            }
            .fileImporter(isPresented: $showFiles, allowedContentTypes: [.movie],
                          allowsMultipleSelection: true) { result in
                Task { await runImport { try IncomingVideoLoader.fromFiles(try result.get()) } }
            }
        }
    }

    private func runImport(_ load: () async throws -> [IncomingVideo]) async {
        guard let teamID else { return }
        isImporting = true
        errorText = nil
        defer { isImporting = false }
        do {
            let videos = try await load()
            guard !videos.isEmpty else { return }
            let gameID = model.createGame(teamID: teamID, title: title, opponent: opponent, cameraView: cameraView)
            do {
                let failed = try await model.importClips(videos, into: gameID, onePlayPerClip: onePlayPerClip)
                if failed > 0 { model.lastError = "\(failed) clip(s) couldn't be imported." }
                dismiss()
            } catch {
                // Don't leave an empty practice behind.
                if model.game(gameID)?.clips.isEmpty ?? false { model.deleteGame(gameID) }
                throw error
            }
        } catch {
            errorText = "Import failed: \(error.localizedDescription)"
        }
    }
}

/// Roster and stats for one team.
struct TeamView: View {
    @Environment(AppModel.self) private var model
    let teamID: UUID
    @State private var tab = 0

    var body: some View {
        VStack {
            Picker("", selection: $tab) {
                Text("Roster").tag(0)
                Text("Defensive stats").tag(1)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            if tab == 0 { RosterView(teamID: teamID) } else { StatsView(teamID: teamID) }
        }
        .navigationTitle(model.team(teamID)?.name ?? "Team")
    }
}
