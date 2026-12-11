import Foundation
import Observation
import FilmRoomKit

/// App-wide state: the local library plus save-on-change.
///
/// LATER (team logins): this is the seam where a signed-in team account and a
/// sync backend plug in. Everything above it only talks to AppModel, so the
/// views do not change when storage moves from local JSON to a server.
@MainActor
@Observable
final class AppModel {
    private(set) var library = Library()
    var lastError: String?
    @ObservationIgnored private(set) var store: LibraryStore?
    /// The window's undo manager, handed over by the views. Cmd-Z on a
    /// keyboard, three-finger swipe, and the Undo buttons all go through it.
    @ObservationIgnored weak var undoManager: UndoManager?

    init() {
        do {
            let documents = try FileManager.default.url(for: .documentDirectory, in: .userDomainMask,
                                                        appropriateFor: nil, create: true)
            let store = try LibraryStore(directory: documents.appendingPathComponent("FilmRoom", isDirectory: true))
            self.store = store
            library = try store.load()
        } catch {
            lastError = "Could not open the film library: \(error.localizedDescription)"
        }
    }

    private func save() {
        do { try store?.save(library) } catch { lastError = "Save failed: \(error.localizedDescription)" }
    }

    /// Snapshot undo: the library is small (tags and play marks, no video),
    /// so keeping the previous copy is the simplest correct undo. Undoing
    /// registers the reverse step, which gives redo for free.
    private func registerUndo(previous: Library, name: String) {
        guard let undoManager, previous != library else { return }
        undoManager.registerUndo(withTarget: self) { model in
            MainActor.assumeIsolated {
                let current = model.library
                model.library = previous
                model.save()
                model.registerUndo(previous: current, name: name)
            }
        }
        undoManager.setActionName(name)
    }

    /// Undo snapshots taken before a team or film was added or removed would
    /// bring back (or drop) records whose video files no longer match, so
    /// those steps start a fresh undo history.
    private func clearUndo() { undoManager?.removeAllActions() }

    // MARK: Teams

    func team(_ id: UUID) -> Team? { library.teams.first { $0.id == id } }

    @discardableResult
    func addTeam(named name: String) -> Team {
        let team = Team(name: name)
        library.teams.append(team)
        clearUndo()
        save()
        return team
    }

    func updateTeam(_ id: UUID, undoName: String = "Roster Change", _ change: (inout Team) -> Void) {
        guard let i = library.teams.firstIndex(where: { $0.id == id }) else { return }
        let previous = library
        change(&library.teams[i])
        registerUndo(previous: previous, name: undoName)
        save()
    }

    /// Not undoable (deletes the team's film too). Views confirm first.
    func deleteTeam(_ id: UUID) {
        for game in library.games where game.teamID == id { deleteGame(game.id) }
        library.teams.removeAll { $0.id == id }
        clearUndo()
        save()
    }

    // MARK: Games

    func game(_ id: UUID) -> Game? { library.games.first { $0.id == id } }

    func updateGame(_ id: UUID, undoName: String = "Edit", _ change: (inout Game) -> Void) {
        guard let i = library.games.firstIndex(where: { $0.id == id }) else { return }
        let previous = library
        change(&library.games[i])
        registerUndo(previous: previous, name: undoName)
        save()
    }

    func updatePlay(gameID: UUID, playID: UUID, undoName: String = "Edit", _ change: (inout Play) -> Void) {
        updateGame(gameID, undoName: undoName) { game in
            guard let i = game.plays.firstIndex(where: { $0.id == playID }) else { return }
            change(&game.plays[i])
        }
    }

    /// Not undoable: the video file is deleted too. Views confirm first.
    func deleteGame(_ id: UUID) {
        guard let game = game(id) else { return }
        try? store?.deleteVideo(named: game.videoFileName)
        library.games.removeAll { $0.id == id }
        clearUndo()
        save()
    }

    func videoURL(for game: Game) -> URL? { store?.videoURL(for: game) }

    /// Brings a video into the library. Copying a long 1080p60 practice file
    /// can take a while, so it runs off the main thread.
    func importFilm(from url: URL, move: Bool, teamID: UUID, title: String, opponent: String) async throws {
        guard let store else { throw ImportError.noLibrary }
        let name = try await Task.detached(priority: .userInitiated) {
            try store.importVideo(from: url, move: move)
        }.value
        let info = try await VideoProbe.probe(store.filmDirectory.appendingPathComponent(name))
        let game = Game(teamID: teamID, title: title.isEmpty ? "Film" : title, opponent: opponent,
                        videoFileName: name, frameRate: info.frameRate, durationSeconds: info.duration)
        library.games.insert(game, at: 0)
        clearUndo()
        save()
    }

    enum ImportError: LocalizedError {
        case noLibrary
        var errorDescription: String? { "The film library is not available." }
    }
}
