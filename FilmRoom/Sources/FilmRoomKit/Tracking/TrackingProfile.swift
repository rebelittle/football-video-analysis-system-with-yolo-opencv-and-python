import Foundation

/// Where the film was shot from. Tracking is tuned differently for each
/// because players look and move differently on screen.
public enum CameraView: String, Codable, CaseIterable, Hashable, Sendable {
    /// Drone behind the quarterback (end zone side), whole field in view.
    /// Players are small, numbers are seen on backs and fronts, the camera
    /// mostly holds still.
    case allTwentyTwo = "all22"
    /// High vantage point on the sideline (press box, scaffold, hill).
    /// Players are bigger, cross in front of each other a lot, and the
    /// camera usually pans (and sometimes zooms) to follow the ball.
    case sideline

    public var title: String {
        switch self {
        case .allTwentyTwo: "All-22 (behind the QB)"
        case .sideline: "Sideline (high)"
        }
    }

    public var summary: String {
        switch self {
        case .allTwentyTwo: "Drone behind the quarterback with the whole field in view."
        case .sideline: "High vantage point on the sideline; the camera may pan or zoom."
        }
    }
}

/// Every tracking setting that depends on the camera view, in one place,
/// so the two views can be tuned separately.
///
/// IMPORTANT: no real drone or sideline footage has been run through
/// these yet. Each value below says whether it comes from a published
/// source or is a reasoned default to be tuned on real film (see
/// ML/README.md, "Tracking modes").
public struct TrackingProfile: Hashable, Sendable {
    public var view: CameraView
    public var tracker: ByteTrackSettings
    /// Frames analysed per second (every second frame of 60fps video at 30).
    public var analysedFPS: Double
    /// How much the frame is shrunk before tiling for our trained detector.
    /// nil = use the value baked into the model (`filmroom.frame_scale`).
    public var frameScale: Double?
    /// Tile overlap, 0...0.9 of a tile.
    public var tileOverlap: Double
    /// Estimate the camera's pan/zoom between frames and move every track
    /// with it before matching (BoT-SORT's camera motion compensation).
    public var compensateCameraMotion: Bool
    /// Boxes shorter than this (source pixels) are too small to read a number.
    public var minimumReadHeight: Double
    /// Boxes shorter than this (source pixels) don't get a per-frame color
    /// sample for the tracker's color check (too few torso pixels).
    public var minimumColorHeight: Double

    public init(view: CameraView, tracker: ByteTrackSettings, analysedFPS: Double, frameScale: Double?,
                tileOverlap: Double, compensateCameraMotion: Bool, minimumReadHeight: Double,
                minimumColorHeight: Double) {
        self.view = view
        self.tracker = tracker
        self.analysedFPS = analysedFPS
        self.frameScale = frameScale
        self.tileOverlap = tileOverlap
        self.compensateCameraMotion = compensateCameraMotion
        self.minimumReadHeight = minimumReadHeight
        self.minimumColorHeight = minimumColorHeight
    }

    public static func preset(for view: CameraView) -> TrackingProfile {
        switch view {
        case .allTwentyTwo: allTwentyTwo
        case .sideline: sideline
        }
    }

    /// Drone behind the QB, 1080p60, whole field in view.
    public static let allTwentyTwo: TrackingProfile = {
        var t = ByteTrackSettings()
        // Score thresholds: ByteTrack's own (0.5 / 0.1 / 0.6). SOURCE.
        // Buffers: C-BIoU (Yang et al., WACV 2023) cascaded matching, small
        // buffer first then larger. 0.3 / 0.5 are the defaults of
        // Roboflow trackers' CBIoUTracker; the paper grid-searches them
        // per dataset and does not publish values. SOURCE (library
        // default), NOT tuned on our film.
        t.firstBuffer = 0.3
        t.secondBuffer = 0.5
        // A player hidden behind a lineman: ByteTrack's 30 frames at
        // 30fps. SOURCE (ByteTrack default). REASONED: piles at the line
        // rarely hide a player longer than this from above.
        t.lostTrackSeconds = 1.0
        // Color check: an offense and a defense player who pass close to
        // each other must not swap IDs. REASONED default, see
        // ByteTrackSettings.maxColorDistance.
        t.maxColorDistance = 35
        return TrackingProfile(
            view: .allTwentyTwo, tracker: t, analysedFPS: 30,
            // REASONED: Mini 5 Pro about 30 yd behind the line is about
            // 12 px per foot at the line at 1080p, so a safety 15 yd deeper
            // is roughly 40 to 50 px tall; 0.6 would shrink him to 24 to
            // 30 px, small for the detector. 0.8 keeps him near 32 px and costs 9 tiles
            // (384x672) per frame instead of 4. Drop to 0.6 if too slow.
            frameScale: 0.8,
            tileOverlap: 0.15,
            // REASONED: a hovering drone holds position (GPS + gimbal), so
            // skip the extra work. Turn on if the pilot pans or drifts.
            compensateCameraMotion: false,
            minimumReadHeight: 40, minimumColorHeight: 24)
    }()

    /// High vantage point on the sideline.
    public static let sideline: TrackingProfile = {
        var t = ByteTrackSettings()
        // REASONED: players are bigger and cross in front of each other in
        // depth, so a big buffer makes neighbours look like matches.
        // Smaller than All-22, still inside the 0.1-0.7 / 0.2-1.0 ranges
        // Roboflow trackers documents for C-BIoU.
        t.firstBuffer = 0.2
        t.secondBuffer = 0.4
        // Longer occlusions (a receiver running behind a corner for a
        // while). Deep-EIoU (Huang et al., WACVW 2024) keeps lost sports
        // tracks 60 frames at SportsMOT's 25fps, 2.4 s, instead of 30.
        // SOURCE for "longer than pedestrians"; 1.5 s is a REASONED middle
        // because we have no appearance model to stop wrong re-matches.
        t.lostTrackSeconds = 1.5
        t.maxColorDistance = 35
        return TrackingProfile(
            view: .sideline, tracker: t, analysedFPS: 30,
            // REASONED: players are larger from the sideline; 0.6 keeps
            // 4 tiles per 1080p frame.
            frameScale: 0.6,
            // REASONED: bigger players are cut by tile edges more often.
            tileOverlap: 0.25,
            // Sideline film pans and zooms with the ball. BoT-SORT (Aharon
            // et al., 2022) compensates camera motion before matching.
            // SOURCE for the method; that it helps on our film is untested.
            compensateCameraMotion: true,
            minimumReadHeight: 40, minimumColorHeight: 24)
    }()
}

/// Camera movement between two analysed frames as a similarity transform
/// in pixels (top-left origin): a point p in the previous frame is at
/// `scale * p + (tx, ty)` in the current frame. Pan is (tx, ty); zoom is
/// `scale`. Rotation is ignored (sideline cameras pan and zoom, they
/// don't roll).
public struct CameraMotion: Hashable, Sendable {
    public var scale: Double
    public var tx: Double
    public var ty: Double

    public init(scale: Double = 1, tx: Double = 0, ty: Double = 0) {
        self.scale = scale
        self.tx = tx
        self.ty = ty
    }

    public static let identity = CameraMotion()

    public func apply(x: Double, y: Double) -> (x: Double, y: Double) {
        (scale * x + tx, scale * y + ty)
    }

    public func apply(_ box: BoxRect) -> BoxRect {
        let c = apply(x: box.centerX, y: box.centerY)
        return BoxRect(centerX: c.x, centerY: c.y, width: box.width * scale, height: box.height * scale)
    }

    /// Least-squares scale + translation mapping `from[i]` onto `to[i]`.
    /// nil with fewer than two distinct points.
    public static func fit(from: [(x: Double, y: Double)], to: [(x: Double, y: Double)]) -> CameraMotion? {
        let n = min(from.count, to.count)
        guard n >= 2 else { return nil }
        var mfx = 0.0, mfy = 0.0, mtx = 0.0, mty = 0.0
        for i in 0..<n {
            mfx += from[i].x; mfy += from[i].y; mtx += to[i].x; mty += to[i].y
        }
        let k = Double(n)
        mfx /= k; mfy /= k; mtx /= k; mty /= k
        var num = 0.0, den = 0.0
        for i in 0..<n {
            let fx = from[i].x - mfx, fy = from[i].y - mfy
            num += fx * (to[i].x - mtx) + fy * (to[i].y - mty)
            den += fx * fx + fy * fy
        }
        guard den > 1e-9 else { return nil }
        let s = num / den
        return CameraMotion(scale: s, tx: mtx - s * mfx, ty: mty - s * mfy)
    }

    /// Rejects estimates no real camera makes in 1/30 s (a failed
    /// registration on grass can return nonsense): zoom over 10% or a pan
    /// over a fifth of the frame.
    public func isPlausible(frameWidth: Double, frameHeight: Double) -> Bool {
        scale.isFinite && tx.isFinite && ty.isFinite
            && abs(scale - 1) <= 0.1
            && abs(tx) <= frameWidth * 0.2 && abs(ty) <= frameHeight * 0.2
    }
}

extension CameraMotion {
    /// The pan and zoom closest to a 3x3 homography `h` (row-major,
    /// h[row][col]) that maps points of the previous frame to the current
    /// one, for frames `width` x `height` pixels. With `bottomLeftOrigin`
    /// (CoreImage and Vision's pixel space) the result is turned into our
    /// top-left pixel space. Fitted on a 3x3 grid of points across the
    /// frame. nil when the homography sends a point to infinity.
    public static func fit(homography h: [[Double]], width: Double, height: Double,
                           bottomLeftOrigin: Bool) -> CameraMotion? {
        guard h.count == 3, h.allSatisfy({ $0.count == 3 }) else { return nil }
        var from: [(x: Double, y: Double)] = [], to: [(x: Double, y: Double)] = []
        for fy in [0.1, 0.5, 0.9] {
            for fx in [0.1, 0.5, 0.9] {
                let x = fx * width, y = fy * height            // top-left pixels
                let yIn = bottomLeftOrigin ? height - y : y
                let px = h[0][0] * x + h[0][1] * yIn + h[0][2]
                let py = h[1][0] * x + h[1][1] * yIn + h[1][2]
                let pw = h[2][0] * x + h[2][1] * yIn + h[2][2]
                guard abs(pw) > 1e-9 else { return nil }
                let ox = px / pw, oyIn = py / pw
                from.append((x, y))
                to.append((ox, bottomLeftOrigin ? height - oyIn : oyIn))
            }
        }
        return fit(from: from, to: to)
    }

    /// The same motion measured on a copy of the frame shrunk by `factor`
    /// (0.25 = quarter size), expressed in full-size pixels.
    public func upscaled(from factor: Double) -> CameraMotion {
        guard factor > 0 else { return self }
        return CameraMotion(scale: scale, tx: tx / factor, ty: ty / factor)
    }
}
