import Foundation

/// A tracked box on one analysed frame, stored as fractions of the frame
/// (0...1, top-left origin) so it overlays the video at any size.
public struct TrackSample: Codable, Hashable, Sendable {
    public var frame: Int
    public var box: BoxRect
    public var score: Double

    public init(frame: Int, box: BoxRect, score: Double) {
        self.frame = frame
        self.box = box
        self.score = score
    }
}

/// One player followed through one play.
public struct PlayerTrack: Codable, Identifiable, Hashable, Sendable {
    public var id: Int
    /// In frame order.
    public var samples: [TrackSample]
    /// Torso colors sampled during the play (kept so the split can be
    /// redone after the coach names the jersey colors).
    public var colorSamples: [LabColor]
    public var readings: [JerseyReading]

    // Filled in by TrackFinalizer.
    public var color: LabColor?
    public var kitID: UUID?
    /// Color group when no kits are saved yet (0 or 1), nil if neither fits.
    public var group: Int?
    public var autoNumber: Int?
    public var autoConfidence: Double

    // Set by the coach.
    public var manualNumber: Int?
    /// Officials, coaches, anyone who isn't a player in the play.
    public var isIgnored: Bool

    public init(id: Int, samples: [TrackSample] = [], colorSamples: [LabColor] = [], readings: [JerseyReading] = [],
                color: LabColor? = nil, kitID: UUID? = nil, group: Int? = nil, autoNumber: Int? = nil,
                autoConfidence: Double = 0, manualNumber: Int? = nil, isIgnored: Bool = false) {
        self.id = id
        self.samples = samples
        self.colorSamples = colorSamples
        self.readings = readings
        self.color = color
        self.kitID = kitID
        self.group = group
        self.autoNumber = autoNumber
        self.autoConfidence = autoConfidence
        self.manualNumber = manualNumber
        self.isIgnored = isIgnored
    }

    /// The number shown and credited: the coach's if set, else the read one.
    public var number: Int? { isIgnored ? nil : (manualNumber ?? autoNumber) }

    public var frameRange: ClosedRange<Int>? {
        guard let first = samples.first?.frame, let last = samples.last?.frame else { return nil }
        return first...last
    }

    /// The box at a (fractional) analysed frame, blended between samples.
    /// nil before the track starts, after it ends, or inside a gap longer
    /// than `maxGap` frames (the player was hidden; better no box than a
    /// box sliding across the field).
    public func box(atFrame f: Double, maxGap: Int = 8) -> BoxRect? {
        guard let first = samples.first, let last = samples.last else { return nil }
        if f < Double(first.frame) - 0.5 || f > Double(last.frame) + 0.5 { return nil }
        // Binary search for the last sample at or before f.
        var lo = 0, hi = samples.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if Double(samples[mid].frame) <= f { lo = mid } else { hi = mid - 1 }
        }
        let a = samples[lo]
        if Double(a.frame) >= f || lo == samples.count - 1 { return a.box }
        let b = samples[lo + 1]
        if b.frame - a.frame > maxGap { return nil }
        let t = (f - Double(a.frame)) / Double(b.frame - a.frame)
        return a.box.interpolated(to: b.box, t: t)
    }

    /// The sample with the biggest box, for a "who is this?" thumbnail.
    public var bestSample: TrackSample? { samples.max { $0.box.area < $1.box.area } }
}

/// Everything found in one play: every player's track and number. Stored
/// next to the library (Tracks/<play id>.json), not in it, because a play
/// holds thousands of boxes.
public struct PlayTracking: Codable, Sendable, Equatable {
    public static let currentSchema = 1
    public var schemaVersion: Int
    public var playID: UUID
    /// The clip the play was analysed from. Times are kept relative to the
    /// clip, not the game timeline, so deleting an earlier clip (which
    /// shifts the timeline) doesn't throw the boxes off.
    public var clipID: UUID
    /// Seconds into the clip of analysed frame 0.
    public var clipStartSeconds: Double
    /// Seconds between analysed frames (1/30 when every second frame of
    /// 60fps video is used).
    public var frameInterval: Double
    public var frameCount: Int
    /// Source video size in pixels, for turning fractions back into pixels.
    public var imageWidth: Int
    public var imageHeight: Int
    /// Which detector made the boxes ("RF-DETR PlayerDetector",
    /// "Vision human rectangles"), so results can be compared.
    public var detector: String
    /// The tracking tuning used (nil in results made before modes existed).
    public var cameraView: CameraView?
    public var createdAt: Date
    public var tracks: [PlayerTrack]
    /// Group colors from the last split when no kits were saved.
    public var groupColors: [LabColor]

    public init(playID: UUID, clipID: UUID, clipStartSeconds: Double, frameInterval: Double, frameCount: Int = 0,
                imageWidth: Int, imageHeight: Int, detector: String, cameraView: CameraView? = nil, createdAt: Date = Date(),
                tracks: [PlayerTrack] = [], groupColors: [LabColor] = []) {
        self.schemaVersion = Self.currentSchema
        self.playID = playID
        self.clipID = clipID
        self.clipStartSeconds = clipStartSeconds
        self.frameInterval = frameInterval
        self.frameCount = frameCount
        self.imageWidth = imageWidth
        self.imageHeight = imageHeight
        self.detector = detector
        self.cameraView = cameraView
        self.createdAt = createdAt
        self.tracks = tracks
        self.groupColors = groupColors
    }

    /// Analysed frame (fractional) at a time in the clip.
    public func frame(atClipSeconds t: Double) -> Double { (t - clipStartSeconds) / frameInterval }
    /// Time in the clip of an analysed frame.
    public func clipSeconds(atFrame f: Int) -> Double { clipStartSeconds + Double(f) * frameInterval }

    /// Analysed frame at a time on the game's timeline, or nil when the
    /// clip is gone or the time is in another clip.
    public func frame(atTimelineSeconds t: Double, in game: Game) -> Double? {
        guard let i = game.clips.firstIndex(where: { $0.id == clipID }) else { return nil }
        let start = game.clipStarts[i]
        guard t >= start, t < start + game.clips[i].durationSeconds else { return nil }
        return frame(atClipSeconds: t - start)
    }

    /// Timeline time of an analysed frame (for "jump to this player").
    public func timelineSeconds(atFrame f: Int, in game: Game) -> Double? {
        guard let i = game.clips.firstIndex(where: { $0.id == clipID }) else { return nil }
        return game.clipStarts[i] + clipSeconds(atFrame: f)
    }

    public func track(_ id: Int) -> PlayerTrack? { tracks.first { $0.id == id } }

    /// Boxes to draw at an analysed frame (ignored tracks left out).
    public func visibleBoxes(atFrame f: Double) -> [(track: PlayerTrack, box: BoxRect)] {
        tracks.compactMap { track in
            guard !track.isIgnored, let box = track.box(atFrame: f) else { return nil }
            return (track: track, box: box)
        }
    }

    /// The track under a tap (fractions of the video), smallest box first
    /// so a tap on a player in front of another picks the nearer one.
    /// `slack` widens small boxes so a fingertip can hit them.
    public func trackID(atX x: Double, y: Double, frame: Double, slack: Double = 0.01) -> Int? {
        visibleBoxes(atFrame: frame)
            .filter { entry in
                let b = entry.box
                return BoxRect(x: b.x - slack, y: b.y - slack, width: b.width + 2 * slack,
                               height: b.height + 2 * slack).contains(x: x, y: y)
            }
            .min { $0.box.area < $1.box.area }?
            .track.id
    }

    /// The roster player a track stands for, or nil (no number yet, an
    /// opponent, or the number isn't on the roster). When offense and
    /// defense share a number at practice, the jersey color decides; with
    /// no saved colors, `preferredSide` (from the play's O/D) breaks the tie.
    public func player(for track: PlayerTrack, in team: Team, preferredSide: PlayerSide? = nil) -> Player? {
        guard let number = track.number else { return nil }
        let wearing = team.players.filter { $0.number == number }
        if let kitID = track.kitID, let kit = team.kits.first(where: { $0.id == kitID }) {
            return wearing.first { kit.allows($0) }
        }
        if wearing.count <= 1 { return wearing.first }
        if let preferredSide, let match = wearing.first(where: { $0.side == preferredSide }) { return match }
        return nil
    }

    /// Roster players found in this play, in jersey order.
    public func players(in team: Team, preferredSide: PlayerSide? = nil) -> [Player] {
        var seen = Set<UUID>()
        return tracks.compactMap { player(for: $0, in: team, preferredSide: preferredSide) }
            .filter { seen.insert($0.id).inserted }
            .sorted { $0.number < $1.number }
    }
}

/// Turns raw tracks into labelled ones: jersey color group, then jersey
/// number by voting. Safe to run again after any correction; the coach's
/// own numbers and "ignore" marks are kept and respected.
public enum TrackFinalizer {
    public struct Settings: Sendable {
        /// Tracks shorter than this (analysed frames) are not voted on.
        public var minimumSamples = 4
        /// How close (delta E) a track's color must be to a saved kit.
        public var kitMatchDistance = 30.0
        public var assigner = NumberAssigner()
        public init() {}
    }

    public static func finalize(_ tracking: inout PlayTracking, team: Team, settings: Settings = Settings()) {
        for i in tracking.tracks.indices {
            tracking.tracks[i].color = LabColor.median(tracking.tracks[i].colorSamples)
            tracking.tracks[i].kitID = nil
            tracking.tracks[i].group = nil
        }
        splitByColor(&tracking, team: team, settings: settings)

        var candidates: [NumberAssigner.Candidate] = []
        for track in tracking.tracks where !track.isIgnored {
            guard let frames = track.frameRange else { continue }
            if track.manualNumber == nil && track.samples.count < settings.minimumSamples { continue }
            let kit = track.kitID.flatMap { id in team.kits.first { $0.id == id } }
            let allowed: Set<Int>?
            if let kit {
                allowed = kit.side == nil ? nil : Set(team.players.filter { kit.allows($0) }.map(\.number))
            } else {
                allowed = team.players.isEmpty ? nil : Set(team.players.map(\.number))
            }
            // Tracks with no color group can't clash with anyone.
            let group = track.kitID.flatMap { id in team.kits.firstIndex { $0.id == id } }
                ?? track.group.map { 1_000 + $0 } ?? (-1 - track.id)
            candidates.append(.init(trackID: track.id, group: group, frames: frames,
                                    tally: JerseyVoting.tally(track.readings, candidates: allowed),
                                    fixedNumber: track.manualNumber))
        }
        let choices = settings.assigner.assign(candidates)
        for i in tracking.tracks.indices {
            let choice = choices[tracking.tracks[i].id]
            tracking.tracks[i].autoNumber = tracking.tracks[i].manualNumber == nil ? choice?.number : nil
            tracking.tracks[i].autoConfidence = choice?.confidence ?? 0
        }
    }

    static func splitByColor(_ tracking: inout PlayTracking, team: Team, settings: Settings) {
        if !team.kits.isEmpty {
            for i in tracking.tracks.indices {
                guard let color = tracking.tracks[i].color else { continue }
                let nearest = team.kits.min { $0.color.distance(to: color) < $1.color.distance(to: color) }
                if let nearest, nearest.color.distance(to: color) <= settings.kitMatchDistance {
                    tracking.tracks[i].kitID = nearest.id
                }
            }
            tracking.groupColors = []
            return
        }
        let usable = tracking.tracks.indices.filter {
            tracking.tracks[$0].color != nil && !tracking.tracks[$0].isIgnored
                && tracking.tracks[$0].samples.count >= settings.minimumSamples
        }
        let colors = usable.compactMap { tracking.tracks[$0].color }
        guard colors.count >= 2 else { tracking.groupColors = []; return }
        let (centers, labels) = JerseyClustering.twoGroups(colors)
        // Officials and stray sideline people sit far from both groups.
        let distances = zip(colors, labels).map { $0.0.distance(to: centers[$0.1]) }
        let typical = distances.sorted()[distances.count / 2]
        let cutoff = max(20, typical * 2.5)
        for (k, i) in usable.enumerated() where distances[k] <= cutoff {
            tracking.tracks[i].group = labels[k]
        }
        tracking.groupColors = centers
    }
}

extension LibraryStore {
    public var tracksDirectory: URL { directory.appendingPathComponent("Tracks", isDirectory: true) }

    private func tracksURL(_ playID: UUID) -> URL {
        tracksDirectory.appendingPathComponent("\(playID.uuidString).json")
    }

    public func loadTracking(playID: UUID) throws -> PlayTracking? {
        let url = tracksURL(playID)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try JSONDecoder().decode(PlayTracking.self, from: Data(contentsOf: url))
    }

    public func saveTracking(_ tracking: PlayTracking) throws {
        try FileManager.default.createDirectory(at: tracksDirectory, withIntermediateDirectories: true)
        // Compact (not pretty-printed): a play is thousands of boxes.
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(tracking).write(to: tracksURL(tracking.playID), options: .atomic)
    }

    public func deleteTracking(playID: UUID) throws {
        let url = tracksURL(playID)
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
    }

    /// Removes tracking files for plays that no longer exist (deleted,
    /// merged or re-split). Returns how many were removed.
    @discardableResult
    public func pruneTracking(keeping playIDs: Set<UUID>) -> Int {
        let files = (try? FileManager.default.contentsOfDirectory(at: tracksDirectory, includingPropertiesForKeys: nil)) ?? []
        var removed = 0
        for file in files where file.pathExtension == "json" {
            let name = file.deletingPathExtension().lastPathComponent
            if let id = UUID(uuidString: name), !playIDs.contains(id) {
                try? FileManager.default.removeItem(at: file)
                removed += 1
            }
        }
        return removed
    }
}
