#if canImport(Vision) && canImport(CoreImage)
import CoreImage
import Foundation
import Vision

/// Measures how the camera panned and zoomed between consecutive analysed
/// frames, with Vision's homographic image registration, so the tracker
/// can move every track with the camera (needed for sideline film, where
/// the camera follows the ball).
///
/// Vision docs: the request is created with the targeted image "acting as
/// the floating image", and the result morphs "the floating image onto the
/// reference image" (the handler's image). So the previous frame is the
/// target and the current frame is the handler's image; the warp maps
/// previous-frame points to current-frame points in CoreImage pixel space
/// (bottom-left origin). That reading is checked by
/// CameraMotionEstimatorTests on a Mac, not assumed.
///
/// Known limit (seen on a Mac, 2026-12-12): on texture Vision can't lock
/// onto (blurred noise there; possibly plain turf on real film) it reports
/// "no movement" with full confidence. That can't be told apart from a
/// still camera, so on such frames tracking falls back to the old,
/// uncompensated behavior. Check on a real panning sideline clip.
///
/// Apple-only (Vision); FilmRoomKit still builds on Linux without it.
public final class CameraMotionEstimator {
    /// Frames are shrunk to this width first: camera motion is a whole-
    /// frame property, and registration on 1080p every frame is wasteful.
    public var workingWidth: Double = 480

    private let context = CIContext(options: [.cacheIntermediates: false])
    private var previous: CIImage?

    public init() {}

    public func reset() { previous = nil }

    /// `frame` is a whole video frame with its extent at the origin.
    /// Returns the motion since the previous call in full-size top-left
    /// pixels, or nil on the first frame, when registration fails, or when
    /// the estimate is implausible (then the tracker treats the camera as
    /// still, which is what it did before).
    public func estimate(frame: CIImage) -> CameraMotion? {
        let width = Double(frame.extent.width), height = Double(frame.extent.height)
        guard width > 0, height > 0 else { return nil }
        let factor = min(1, workingWidth / width)
        let shrunk = frame.transformed(by: CGAffineTransform(scaleX: factor, y: factor))
        // Render a private copy: the decoder may reuse the frame's pixel
        // buffer once the next sample is read.
        guard let cg = context.createCGImage(shrunk, from: shrunk.extent) else { previous = nil; return nil }
        let current = CIImage(cgImage: cg)
        defer { previous = current }
        guard let previous else { return nil }

        let request = VNHomographicImageRegistrationRequest(targetedCIImage: previous, options: [:])
        do {
            try VNImageRequestHandler(ciImage: current, options: [:]).perform([request])
        } catch {
            return nil
        }
        guard let observation = request.results?.first else { return nil }
        let m = observation.warpTransform   // simd column-major: m[column][row]
        let rows: [[Double]] = (0..<3).map { r in (0..<3).map { c in Double(m[c][r]) } }
        guard let motion = CameraMotion.fit(homography: rows, width: Double(current.extent.width),
                                            height: Double(current.extent.height), bottomLeftOrigin: true)?
            .upscaled(from: factor),
            motion.isPlausible(frameWidth: width, frameHeight: height) else { return nil }
        return motion
    }
}
#endif
