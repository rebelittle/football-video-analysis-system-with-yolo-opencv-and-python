import Foundation
import Observation
import FilmRoomKit

/// Tracking results for plays, plus the queue that makes them. Plays are
/// analysed one at a time so the film room stays smooth while a rep is
/// being processed in the background.
@MainActor
@Observable
final class TrackingCenter {
    /// Loaded results by play ID.
    private(set) var results: [UUID: PlayTracking] = [:]
    /// Progress 0...1 for plays queued or running.
    private(set) var progress: [UUID: Double] = [:]
    var lastError: String?

    @ObservationIgnored private let store: LibraryStore?
    @ObservationIgnored private var queue: [Job] = []
    @ObservationIgnored private var current: (playID: UUID, task: Task<Void, Never>)?
    @ObservationIgnored private var checkedOnDisk = Set<UUID>()

    private struct Job: Sendable {
        var playID: UUID
        var clipURL: URL
        var clipID: UUID
        var range: Range<Double>
        var team: Team
        var cameraView: CameraView
    }

    init(store: LibraryStore?) { self.store = store }

    /// Loads saved results for these plays (once each).
    func load(playIDs: [UUID]) {
        guard let store else { return }
        for id in playIDs where !checkedOnDisk.contains(id) {
            checkedOnDisk.insert(id)
            if let saved = try? store.loadTracking(playID: id) { results[id] = saved }
        }
    }

    func isQueued(_ playID: UUID) -> Bool { progress[playID] != nil }

    /// Queues a play. The play's clip is looked up from its start time.
    func analyze(_ play: Play, in game: Game, team: Team, videoURL: (Clip) -> URL?) {
        guard progress[play.id] == nil,
              let i = game.clipIndex(at: play.start), let url = videoURL(game.clips[i]) else { return }
        let clipStart = game.clipStarts[i]
        let clip = game.clips[i]
        let lower = max(play.start - clipStart, 0)
        let upper = min(play.end - clipStart, clip.durationSeconds)
        guard upper > lower else { return }
        queue.append(Job(playID: play.id, clipURL: url, clipID: clip.id, range: lower..<upper, team: team,
                         cameraView: game.cameraView))
        progress[play.id] = 0
        runNext()
    }

    func cancel(_ playID: UUID) {
        queue.removeAll { $0.playID == playID }
        if current?.playID == playID { current?.task.cancel() }
        progress[playID] = nil
    }

    private func runNext() {
        guard current == nil, !queue.isEmpty else { return }
        let job = queue.removeFirst()
        // Progress comes from the analysis thread; hop to the main actor.
        // A strong capture is fine: the run ends with the play.
        let report: @Sendable (Double) -> Void = { [center = self, id = job.playID] value in
            Task { @MainActor in
                if center.progress[id] != nil { center.progress[id] = value }
            }
        }
        let task = Task { [weak self] in
            let id = job.playID
            do {
                // A fresh analyzer per play: models load in well under a
                // second and nothing is shared between runs. analyze() is
                // nonisolated, so the frame loop runs off the main thread,
                // and cancelling this task stops it.
                let analyzer = PlayAnalyzer.makeDefault(view: job.cameraView)
                let result = try await analyzer.analyze(clipURL: job.clipURL, clipID: job.clipID, clipRange: job.range,
                                                        playID: id, team: job.team, progress: report)
                self?.finish(id, result: result)
            } catch is CancellationError {
                self?.finish(id, result: nil)
            } catch {
                self?.lastError = "Tracking failed: \(error.localizedDescription)"
                self?.finish(id, result: nil)
            }
        }
        current = (job.playID, task)
    }

    private func finish(_ playID: UUID, result: PlayTracking?) {
        if let result, progress[playID] != nil {
            results[playID] = result
            save(result)
        }
        progress[playID] = nil
        current = nil
        runNext()
    }

    /// Applies a correction and re-runs color split and number voting,
    /// which can change other tracks too (a number fixed on one player can
    /// free up the right number for another).
    func update(_ playID: UUID, team: Team, _ change: (inout PlayTracking) -> Void) {
        guard var t = results[playID] else { return }
        change(&t)
        TrackFinalizer.finalize(&t, team: team)
        results[playID] = t
        save(t)
    }

    /// After the team's jersey colors change, relabel every loaded play.
    func refinalize(playIDs: [UUID], team: Team) {
        for id in playIDs { update(id, team: team) { _ in } }
    }

    func delete(_ playID: UUID) {
        cancel(playID)
        results[playID] = nil
        try? store?.deleteTracking(playID: playID)
    }

    private func save(_ tracking: PlayTracking) {
        do { try store?.saveTracking(tracking) } catch { lastError = "Couldn't save tracking: \(error.localizedDescription)" }
    }
}

/// The stat being built in the tag panel. Shared with the video so tapping
/// a player's box adds that player to the tag.
@MainActor
@Observable
final class TagDraft {
    var kind: StatKind?
    var selected: [UUID] = []

    func toggle(_ id: UUID) {
        if let i = selected.firstIndex(of: id) {
            selected.remove(at: i)
        } else if kind?.isSinglePlayerOnly == true {
            selected = [id]
        } else {
            selected.append(id)
        }
    }

    func reset() {
        kind = nil
        selected = []
    }
}
