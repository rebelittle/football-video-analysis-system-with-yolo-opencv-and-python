import Foundation

/// A video frame rate stored as an exact fraction, the same way AVFoundation
/// reports a track's `minFrameDuration` (value / timescale seconds per frame).
///
/// Drones often record "60fps" as 59.94 (1001 / 60000), so frame math must not
/// assume a whole number. Nothing here is hardcoded to 60: any team's all-22
/// film at 24, 30, 59.94 or 60 works.
public struct FrameRate: Codable, Hashable, Sendable {
    /// Seconds per frame = frameDuration / timescale.
    public var frameDuration: Int64
    public var timescale: Int32

    public init(frameDuration: Int64, timescale: Int32) {
        precondition(frameDuration > 0 && timescale > 0, "frame rate must be positive")
        self.frameDuration = frameDuration
        self.timescale = timescale
    }

    public static let fps60 = FrameRate(frameDuration: 1, timescale: 60)
    public static let fps5994 = FrameRate(frameDuration: 1001, timescale: 60000)
    public static let fps30 = FrameRate(frameDuration: 1, timescale: 30)

    /// Builds a rate from a nominal fps such as 59.94, snapping to the NTSC
    /// fraction when it is within 0.01 of one.
    public init(nominalFPS fps: Double) {
        for whole in [24.0, 30.0, 60.0, 120.0] {
            let ntsc = whole * 1000.0 / 1001.0
            if abs(fps - ntsc) < 0.01 {
                self.init(frameDuration: 1001, timescale: Int32(whole * 1000))
                return
            }
        }
        // Store to 1/1000 fps precision.
        self.init(frameDuration: 1000, timescale: Int32((fps * 1000).rounded()))
    }

    public var framesPerSecond: Double { Double(timescale) / Double(frameDuration) }
    public var secondsPerFrame: Double { Double(frameDuration) / Double(timescale) }

    /// The frame showing at `seconds`. A tiny epsilon keeps exact frame
    /// boundaries (e.g. frame 3 at 3/60 s) from rounding down to frame 2.
    public func frame(at seconds: Double) -> Int {
        guard seconds > 0 else { return 0 }
        return Int((seconds * framesPerSecond + 1e-6).rounded(.down))
    }

    /// Start time of a frame, in seconds.
    public func seconds(atFrame frame: Int) -> Double {
        Double(Int64(max(frame, 0)) * frameDuration) / Double(timescale)
    }

    /// Snap a time to the start of the frame it falls in.
    public func snap(_ seconds: Double) -> Double { self.seconds(atFrame: frame(at: seconds)) }

    /// "1:23.45" style label, plus frame-in-second for frame-by-frame review.
    public func timecode(_ seconds: Double) -> String {
        let f = frame(at: seconds)
        let fps = max(Int(framesPerSecond.rounded()), 1)
        let totalSeconds = Int(seconds.rounded(.down))
        let m = totalSeconds / 60
        let s = totalSeconds % 60
        let frameInSecond = f % fps
        return String(format: "%d:%02d:%02d", m, s, frameInSecond)
    }
}
