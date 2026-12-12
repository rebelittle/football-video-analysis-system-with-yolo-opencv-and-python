import Foundation

/// Settings for `ByteTracker`. Defaults are ByteTrack's own
/// (track_thresh 0.5, match_thresh 0.8, track_buffer 30), except the
/// matching buffers and the color check, explained below. The tuned
/// per-camera values live in `TrackingProfile`.
public struct ByteTrackSettings: Hashable, Sendable {
    /// Detections at or above this start the first (confident) match.
    public var highScore: Double = 0.5
    /// Detections between this and `highScore` are only used to keep
    /// existing tracks alive (ByteTrack's key idea: a partly hidden player
    /// in a pile still scores low but is still that player).
    public var lowScore: Double = 0.1
    /// A new track starts only from a detection at or above this.
    public var newTrackScore: Double = 0.6
    /// Cost limits (1 - IoU) for the three matching passes.
    public var firstMatchLimit: Double = 0.8
    public var secondMatchLimit: Double = 0.5
    public var unconfirmedMatchLimit: Double = 0.7
    /// How long a lost track is kept for re-matching, in seconds (ByteTrack:
    /// 30 frames at 30fps). A player hidden in a pile for up to this long
    /// keeps the same track and jersey number.
    public var lostTrackSeconds: Double = 1.0
    /// Buffered IoU ("C-BIoU", Yang et al., WACV 2023): before IoU is
    /// measured, each box grows by this fraction of its width and height on
    /// every side (0.3 = 1.6x as wide). Players seen from a drone are small
    /// and fast, so at 30fps a cutting player's box can move past its own
    /// width between frames and plain IoU drops to 0. The paper matches
    /// first with a small buffer, then retries what's left with a bigger
    /// one; `firstBuffer` is used for the confident pass and for new
    /// tracks, `secondBuffer` for the low-score pass. 0 = plain ByteTrack.
    /// The defaults (0.15, i.e. 1.3x) are what earlier versions used.
    public var firstBuffer: Double = 0.15
    public var secondBuffer: Double = 0.15
    /// When set, a track and a detection whose torso colors (CIE76 delta E)
    /// are further apart than this never match, so an offense and a
    /// defense player who pass close to each other keep their own IDs.
    /// Only used when both have a color (the caller samples detections;
    /// small boxes are skipped). Different jersey colors are usually 30 or
    /// more apart; the same jersey in sun and shade much less. nil = off.
    public var maxColorDistance: Double?

    public init() {}

    /// Box growth factor for a buffer (1 + 2b).
    static func growth(_ buffer: Double) -> Double { 1 + 2 * max(buffer, 0) }
}

/// One tracked player on one analysed frame.
public struct TrackedBox: Hashable, Sendable {
    public var trackID: Int
    /// Kalman-smoothed box in pixels.
    public var box: BoxRect
    /// The detection box this frame (raw, for jersey crops).
    public var detectionBox: BoxRect
    public var score: Double
}

/// Multi-object tracker following ByteTrack (Zhang et al., ECCV 2022;
/// reference code github.com/ifzhang/ByteTrack, MIT license), written in
/// Swift so it runs on the iPad with no dependencies.
///
/// Feed it each analysed frame's detections in order; it returns the
/// confirmed tracks visible on that frame. Track IDs start at 1 and are
/// only handed out once a track is confirmed (seen on two frames in a row,
/// or on the very first frame), so the IDs a coach sees stay small.
public final class ByteTracker {
    enum State { case tracked, lost, removed }

    final class Track {
        var filter: KalmanBoxFilter
        var state: State = .tracked
        var isActivated = false
        var id = 0
        var score: Double
        var lastBox: BoxRect
        var startFrame: Int
        var lastFrame: Int
        /// Running torso color (nil until a sampled detection is matched).
        var color: LabColor?

        init(box: BoxRect, score: Double, frame: Int, color: LabColor?) {
            filter = KalmanBoxFilter(box: box)
            self.score = score
            lastBox = box
            startFrame = frame
            lastFrame = frame
            self.color = color
        }

        var box: BoxRect { filter.box }
    }

    public let settings: ByteTrackSettings
    private let maxLostFrames: Int
    private var tracked: [Track] = []
    private var lost: [Track] = []
    private var frame = 0
    private var nextID = 1

    /// `analysedFPS` is the rate frames are fed in (for example 30 when
    /// every second frame of 60fps video is analysed).
    public init(settings: ByteTrackSettings = ByteTrackSettings(), analysedFPS: Double = 30) {
        self.settings = settings
        maxLostFrames = max(1, Int((settings.lostTrackSeconds * analysedFPS).rounded()))
    }

    private func activate(_ track: Track) {
        if !track.isActivated {
            track.isActivated = true
            track.id = nextID
            nextID += 1
        }
    }

    private func costMatrix(_ tracks: [Track], _ dets: [PlayerDetection], buffer: Double) -> [[Double]] {
        let s = ByteTrackSettings.growth(buffer)
        func grow(_ b: BoxRect) -> BoxRect {
            BoxRect(centerX: b.centerX, centerY: b.centerY, width: b.width * s, height: b.height * s)
        }
        let maxColor = settings.maxColorDistance
        return tracks.map { t in
            let tb = grow(t.box)
            return dets.map { d -> Double in
                if let maxColor, let a = t.color, let b = d.color, a.distance(to: b) > maxColor {
                    return 2   // above every match limit: never paired
                }
                return 1 - tb.iou(grow(d.box))
            }
        }
    }

    private func apply(_ det: PlayerDetection, to track: Track) {
        track.filter.update(with: det.box)
        track.score = det.score
        track.lastBox = det.box
        track.lastFrame = frame
        track.state = .tracked
        if let c = det.color {
            // Slow running average: one frame where the torso sample hits
            // another player barely moves it.
            if let old = track.color {
                track.color = LabColor(l: old.l * 0.8 + c.l * 0.2, a: old.a * 0.8 + c.a * 0.2,
                                       b: old.b * 0.8 + c.b * 0.2)
            } else {
                track.color = c
            }
        }
        activate(track)
    }

    /// Runs one frame. Returns the confirmed, currently visible tracks.
    /// `cameraMotion` is how the camera moved since the previous analysed
    /// frame (nil = held still); every track is moved with it before
    /// matching, as BoT-SORT does.
    @discardableResult
    public func update(_ detections: [PlayerDetection], cameraMotion: CameraMotion? = nil) -> [TrackedBox] {
        frame += 1
        let high = detections.filter { $0.score >= settings.highScore }
        let low = detections.filter { $0.score > settings.lowScore && $0.score < settings.highScore }

        let unconfirmed = tracked.filter { !$0.isActivated }
        let confirmed = tracked.filter { $0.isActivated }
        var pool = confirmed
        for t in lost where !pool.contains(where: { $0 === t }) { pool.append(t) }
        for t in pool {
            if t.state != .tracked { t.filter.stopHeightChange() }
            t.filter.predict()
        }
        if let m = cameraMotion, m != .identity {
            for t in pool + unconfirmed { t.filter.apply(m) }
        }

        // 1. Confident detections against every confirmed or lost track.
        let first = Assignment.solve(cost: costMatrix(pool, high, buffer: settings.firstBuffer), columns: high.count, limit: settings.firstMatchLimit)
        for m in first.matches { apply(high[m.column], to: pool[m.row]) }

        // 2. Low-score detections against tracks still unmatched that were
        //    being tracked last frame (not ones already lost).
        let leftover = first.unmatchedRows.map { pool[$0] }.filter { $0.state == .tracked }
        let second = Assignment.solve(cost: costMatrix(leftover, low, buffer: settings.secondBuffer), columns: low.count, limit: settings.secondMatchLimit)
        for m in second.matches { apply(low[m.column], to: leftover[m.row]) }
        for i in second.unmatchedRows where leftover[i].state != .lost {
            leftover[i].state = .lost
        }

        // 3. Tracks born last frame get one chance at the remaining
        //    confident detections; otherwise they were noise.
        let remainingHigh = first.unmatchedColumns.map { high[$0] }
        let third = Assignment.solve(cost: costMatrix(unconfirmed, remainingHigh, buffer: settings.firstBuffer), columns: remainingHigh.count,
                                     limit: settings.unconfirmedMatchLimit)
        for m in third.matches { apply(remainingHigh[m.column], to: unconfirmed[m.row]) }
        for i in third.unmatchedRows { unconfirmed[i].state = .removed }

        // 4. New tracks from confident detections nobody claimed.
        var born: [Track] = []
        for j in third.unmatchedColumns where remainingHigh[j].score >= settings.newTrackScore {
            let t = Track(box: remainingHigh[j].box, score: remainingHigh[j].score, frame: frame,
                          color: remainingHigh[j].color)
            if frame == 1 { activate(t) }
            born.append(t)
        }

        // 5. Forget tracks lost for too long.
        let everything = unconfirmed + pool + born
        for t in everything where t.state == .lost && frame - t.lastFrame > maxLostFrames {
            t.state = .removed
        }
        var seen = Set<ObjectIdentifier>()
        tracked = everything.filter { $0.state == .tracked && seen.insert(ObjectIdentifier($0)).inserted }
        seen.removeAll()
        lost = everything.filter { $0.state == .lost && seen.insert(ObjectIdentifier($0)).inserted }
        removeDuplicates()

        return tracked.filter(\.isActivated).map {
            TrackedBox(trackID: $0.id, box: $0.box, detectionBox: $0.lastBox, score: $0.score)
        }
    }

    /// ByteTrack's remove_duplicate_stracks: a tracked and a lost track on
    /// the same spot are the same player; keep the longer-lived one.
    private func removeDuplicates() {
        var dropTracked = Set<ObjectIdentifier>(), dropLost = Set<ObjectIdentifier>()
        for a in tracked {
            for b in lost where 1 - a.box.iou(b.box) < 0.15 {
                let ageA = frame - a.startFrame, ageB = frame - b.startFrame
                if ageA > ageB { dropLost.insert(ObjectIdentifier(b)) } else { dropTracked.insert(ObjectIdentifier(a)) }
            }
        }
        tracked.removeAll { dropTracked.contains(ObjectIdentifier($0)) }
        lost.removeAll { dropLost.contains(ObjectIdentifier($0)) }
    }
}
