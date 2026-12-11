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

    // MARK: Teams

    func team(_ id: UUID) -> Team? { library.teams.first { $0.id == id } }

    @discardableResult
    func addTeam(named name: String) -> Team {
        let team = Team(name: name)
        library.teams.append(team)
        save()
        return team
    }

    func updateTeam(_ id: UUID, _ change: (inout Team) -> Void) {
        guard let i = library.teams.firstIndex(where: { $0.id == id }) else { return }
        change(&library.teams[i])
        save()
    }

    func deleteTeam(_ id: UUID) {
        for game in library.games where game.teamID == id { deleteGame(game.id) }
        library.teams.removeAll { $0.id == id }
        save()
    }

    // MARK: Games

    func game(_ id: UUID) -> Game? { library.games.first { $0.id == id } }

    func updateGame(_ id: UUID, _ change: (inout Game) -> Void) {
        guard let i = library.games.firstIndex(where: { $0.id == id }) else { return }
        change(&library.games[i])
        save()
    }

    func updatePlay(gameID: UUID, playID: UUID, _ change: (inout Play) -> Void) {
        updateGame(gameID) { game in
            guard let i = game.plays.firstIndex(where: { $0.id == playID }) else { return }
            change(&game.plays[i])
        }
    }

    func deleteGame(_ id: UUID) {
        guard let game = game(id) else { return }
        try? store?.deleteVideo(named: game.videoFileName)
        library.games.removeAll { $0.id == id }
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
        save()
    }

    enum ImportError: LocalizedError {
        case noLibrary
        var errorDescription: String? { "The film library is not available." }
    }
}
