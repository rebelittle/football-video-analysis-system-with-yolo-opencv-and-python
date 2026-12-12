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
    /// Player tracking results and the queue that makes them. Kept out of
    /// the library file (one JSON per play in Tracks/).
    @ObservationIgnored private(set) var tracking: TrackingCenter

    init() {
        tracking = TrackingCenter(store: nil)
        do {
            let documents = try FileManager.default.url(for: .documentDirectory, in: .userDomainMask,
                                                        appropriateFor: nil, create: true)
            let store = try LibraryStore(directory: documents.appendingPathComponent("FilmRoom", isDirectory: true))
            self.store = store
            library = try store.load()
            tracking = TrackingCenter(store: store)
            // Tracking for plays that were deleted, merged or re-split.
            store.pruneTracking(keeping: Set(library.games.flatMap { $0.plays.map(\.id) }))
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

    /// Not undoable: the video files are deleted too. Views confirm first.
    func deleteGame(_ id: UUID) {
        guard let game = game(id) else { return }
        for clip in game.clips { try? store?.deleteVideo(named: clip.videoFileName) }
        library.games.removeAll { $0.id == id }
        clearUndo()
        save()
    }

    func videoURL(for clip: Clip) -> URL? { store?.videoURL(for: clip) }

    /// Starts an empty practice or game; clips are added with importClips.
    func createGame(teamID: UUID, title: String, opponent: String, cameraView: CameraView = .allTwentyTwo) -> UUID {
        let fallback = "Practice " + Date().formatted(date: .abbreviated, time: .omitted)
        let game = Game(teamID: teamID, title: title.isEmpty ? fallback : title, opponent: opponent,
                        cameraView: cameraView)
        library.games.insert(game, at: 0)
        clearUndo()
        save()
        return game.id
    }

    /// Copies videos into the library and adds them to the end of a game's
    /// timeline. With `onePlayPerClip` (drone started and stopped for each
    /// rep), each clip becomes a play. Copying runs off the main thread.
    ///
    /// Clips are ordered by the recording date in their metadata when every
    /// clip has one, otherwise in the order they were picked.
    /// Returns how many clips failed to import.
    @discardableResult
    func importClips(_ videos: [IncomingVideo], into gameID: UUID, onePlayPerClip: Bool) async throws -> Int {
        guard let store else { throw ImportError.noLibrary }
        var clips: [Clip] = []
        var failures = 0
        for video in videos {
            do {
                let name = try await Task.detached(priority: .userInitiated) {
                    try store.importVideo(from: video.url, move: video.move)
                }.value
                do {
                    let info = try await VideoProbe.probe(store.filmDirectory.appendingPathComponent(name))
                    guard info.frameCount > 0 else { throw VideoProbe.ProbeError.noVideo }
                    clips.append(Clip(videoFileName: name, frameRate: info.frameRate, frameCount: info.frameCount,
                                      originalName: video.originalName, recordedAt: info.recordedAt))
                } catch {
                    try? store.deleteVideo(named: name)
                    throw error
                }
            } catch {
                failures += 1
            }
        }
        if clips.allSatisfy({ $0.recordedAt != nil }) {
            clips.sort { ($0.recordedAt ?? .distantPast) < ($1.recordedAt ?? .distantPast) }
        }
        guard !clips.isEmpty, let i = library.games.firstIndex(where: { $0.id == gameID }) else {
            if failures > 0 { throw ImportError.nothingImported(failures) }
            return failures
        }
        library.games[i].appendClips(clips, onePlayPerClip: onePlayPerClip)
        clearUndo()
        save()
        return failures
    }

    /// Deletes one clip's video and the plays cut from it. Not undoable.
    func removeClip(_ clipID: UUID, from gameID: UUID) {
        guard let i = library.games.firstIndex(where: { $0.id == gameID }) else { return }
        if let name = library.games[i].removeClip(id: clipID) {
            try? store?.deleteVideo(named: name)
        }
        clearUndo()
        save()
    }

    // MARK: Player tracking

    /// Queues player detection, tracking and number reading for a play.
    func trackPlay(_ play: Play, in game: Game) {
        guard let team = team(game.teamID) else { return }
        tracking.analyze(play, in: game, team: team) { clip in videoURL(for: clip) }
    }

    /// Re-splits every tracked play of a team after its jersey colors change.
    func relabelTrackedPlays(teamID: UUID) {
        guard let team = team(teamID) else { return }
        let ids = library.games.filter { $0.teamID == teamID }.flatMap { $0.plays.map(\.id) }
        tracking.load(playIDs: ids)
        tracking.refinalize(playIDs: ids.filter { tracking.results[$0] != nil }, team: team)
    }

    enum ImportError: LocalizedError {
        case noLibrary
        case nothingImported(Int)
        var errorDescription: String? {
            switch self {
            case .noLibrary: "The film library is not available."
            case .nothingImported(let n): n == 1 ? "That video couldn't be imported." : "None of the \(n) videos could be imported."
            }
        }
    }
}
