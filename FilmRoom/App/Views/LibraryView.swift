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
                                Text("\(game.plays.count) plays · \(String(format: "%.2f", game.frameRate.framesPerSecond)) fps · \(game.date.formatted(date: .abbreviated, time: .omitted))")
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

/// Pick a team, name the film, then choose Photos (where DJI Fly saves
/// downloads) or Files (SD card reader, USB drive, AirDrop, other teams' film).
struct ImportFilmSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var teamID: UUID?
    @State private var title = ""
    @State private var opponent = ""
    @State private var photoItem: PhotosPickerItem?
    @State private var showFiles = false
    @State private var isImporting = false
    @State private var errorText: String?

    var body: some View {
        NavigationStack {
            Form {
                Picker("Team", selection: $teamID) {
                    ForEach(model.library.teams) { Text($0.name).tag(Optional($0.id)) }
                }
                TextField("Title (e.g. Tue practice, team period)", text: $title)
                TextField("Opponent (optional)", text: $opponent)

                Section {
                    PhotosPicker(selection: $photoItem, matching: .videos) {
                        Label("From Photos", systemImage: "photo.on.rectangle")
                    }
                    Button("From Files", systemImage: "folder") { showFiles = true }
                } footer: {
                    Text("The video is copied into the app, so long practice files can take a minute.")
                }
                .disabled(teamID == nil || isImporting)

                if isImporting { ProgressView("Importing…") }
                if let errorText { Text(errorText).foregroundStyle(.red) }
            }
            .navigationTitle("Import film")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .onAppear { teamID = teamID ?? model.library.teams.first?.id }
            .onChange(of: photoItem) { _, item in
                guard let item else { return }
                Task {
                    await runImport {
                        guard let movie = try await item.loadTransferable(type: PickedMovie.self) else {
                            throw CocoaError(.fileReadUnknown)
                        }
                        return (movie.url, true)
                    }
                }
            }
            .fileImporter(isPresented: $showFiles, allowedContentTypes: [.movie]) { result in
                Task {
                    await runImport {
                        let url = try result.get()
                        // Files outside our sandbox need scoped access while copying.
                        guard url.startAccessingSecurityScopedResource() else { return (url, false) }
                        // Copy to temp while access is open, then move into the library.
                        defer { url.stopAccessingSecurityScopedResource() }
                        let temp = FileManager.default.temporaryDirectory
                            .appendingPathComponent(UUID().uuidString).appendingPathExtension(url.pathExtension)
                        try FileManager.default.copyItem(at: url, to: temp)
                        return (temp, true)
                    }
                }
            }
        }
    }

    private func runImport(_ source: () async throws -> (URL, Bool)) async {
        guard let teamID else { return }
        isImporting = true
        errorText = nil
        defer { isImporting = false }
        do {
            let (url, move) = try await source()
            try await model.importFilm(from: url, move: move, teamID: teamID, title: title, opponent: opponent)
            dismiss()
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
