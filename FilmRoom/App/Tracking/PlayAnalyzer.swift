import AVFoundation
import CoreImage
import Foundation
import FilmRoomKit

/// Runs the whole pipeline on one play's video, off the main thread:
///
///  1. decode the clip at `analysedFPS` (every 2nd frame of 60fps video),
///  2. detect players in tiles (our RF-DETR model, or Vision until then),
///  3. track them with ByteTrack so each player keeps one ID all play,
///     tuned for the camera view (TrackingProfile: All-22 or sideline;
///     sideline also follows the camera's pan and zoom),
///  4. sample each player's jersey color and try to read the number
///     every few frames,
///  5. split by jersey color and vote one number per track
///     (TrackFinalizer), leaving unsure ones blank for the coach.
final class PlayAnalyzer: @unchecked Sendable {
    struct Settings {
        /// Try to read numbers on a track every this many analysed frames.
        var readEvery = 3
        /// Readers are the slow part; cap them per frame.
        var maxReadsPerFrame = 10
        /// Stop reading a track once this many reads agree.
        var enoughAgreeingReads = 5
        var sampleColorEvery = 3
        /// Per-frame color samples for the tracker's color check are the
        /// costliest extra; cap them per frame (biggest boxes first).
        var maxColorChecksPerFrame = 40
    }

    let detector: TiledDetector
    let reader: JerseyNumberReader
    let profile: TrackingProfile
    let settings: Settings
    private let cropper = PlayerCropper()

    init(detector: PlayerDetecting, reader: JerseyNumberReader, profile: TrackingProfile = .allTwentyTwo,
         settings: Settings = Settings()) {
        let tiled = TiledDetector(detector: detector)
        tiled.overlap = profile.tileOverlap
        tiled.frameScaleOverride = profile.frameScale
        self.detector = tiled
        self.reader = reader
        self.profile = profile
        self.settings = settings
    }

    /// The best detector and reader bundled with the app, tuned for the
    /// game's camera view.
    static func makeDefault(view: CameraView) -> PlayAnalyzer {
        PlayAnalyzer(detector: RFDETRDetector.bundled() ?? VisionHumanDetector(),
                     reader: CoreMLJerseyReader.bundled() ?? VisionJerseyReader(),
                     profile: .preset(for: view))
    }

    var usesTrainedDetector: Bool { detector.detector is RFDETRDetector }

    /// `clipRange` is in seconds within the clip file. `progress` gets
    /// 0...1 and is called from the analysis thread.
    func analyze(clipURL: URL, clipID: UUID, clipRange: Range<Double>, playID: UUID, team: Team,
                 progress: @escaping @Sendable (Double) -> Void) async throws -> PlayTracking {
        let asset = AVURLAsset(url: clipURL)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw AnalyzeError.noVideo }
        let naturalSize = try await track.load(.naturalSize)
        let transform = try await track.load(.preferredTransform)
        let assetReader = try AVAssetReader(asset: asset)
        let timescale: CMTimeScale = 600
        assetReader.timeRange = CMTimeRange(start: CMTime(seconds: clipRange.lowerBound, preferredTimescale: timescale),
                                       end: CMTime(seconds: clipRange.upperBound, preferredTimescale: timescale))
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        ])
        output.alwaysCopiesSampleData = false
        assetReader.add(output)
        guard assetReader.startReading() else { throw assetReader.error ?? AnalyzeError.noVideo }

        // Drone footage is landscape with no rotation; film shot on a phone
        // may carry one, so frames are turned upright before detection.
        let upright = CGRect(origin: .zero, size: naturalSize).applying(transform)
        let width = abs(upright.width), height = abs(upright.height)

        let tracker = ByteTracker(settings: profile.tracker, analysedFPS: profile.analysedFPS)
        let cameraMotion = profile.compensateCameraMotion ? CameraMotionEstimator() : nil
        var tracks: [Int: PlayerTrack] = [:]
        let interval = 1 / profile.analysedFPS
        let total = max(clipRange.upperBound - clipRange.lowerBound, interval)
        var lastFrameIndex = -1
        var analysed = 0

        while let sample = output.copyNextSampleBuffer() {
            try Task.checkCancellation()
            let time = CMSampleBufferGetPresentationTimeStamp(sample).seconds - clipRange.lowerBound
            // Analysed frame k is the first decoded frame at or after k * interval.
            let index = Int((time / interval + 1e-3).rounded(.down))
            guard time >= -1e-3, index > lastFrameIndex,
                  let pixels = CMSampleBufferGetImageBuffer(sample) else { continue }
            lastFrameIndex = index
            analysed += 1

            var frame = CIImage(cvPixelBuffer: pixels)
            if !transform.isIdentity {
                frame = frame.transformed(by: transform)
                frame = frame.transformed(by: CGAffineTransform(translationX: -frame.extent.minX, y: -frame.extent.minY))
            }
            var detections = try autoreleasepool { try detector.detect(frame: frame) }
            if profile.tracker.maxColorDistance != nil { addColors(&detections, frame: frame) }
            let motion = autoreleasepool { cameraMotion?.estimate(frame: frame) }
            let visible = tracker.update(detections, cameraMotion: motion)

            var readsThisFrame = 0
            // Players with the fewest reads go first.
            let order = visible.sorted { (tracks[$0.trackID]?.readings.count ?? 0) < (tracks[$1.trackID]?.readings.count ?? 0) }
            for t in order {
                var track = tracks[t.trackID] ?? PlayerTrack(id: t.trackID)
                let normalised = t.box.clamped(width: width, height: height).scaled(x: 1 / width, y: 1 / height)
                track.samples.append(TrackSample(frame: index, box: normalised, score: t.score))
                if analysed % settings.sampleColorEvery == 0,
                   let color = cropper.averageColor(frame, box: PlayerCropper.colorPatch(of: t.detectionBox)) {
                    track.colorSamples.append(color)
                }
                if (analysed + t.trackID) % settings.readEvery == 0,
                   readsThisFrame < settings.maxReadsPerFrame,
                   t.detectionBox.height >= profile.minimumReadHeight,
                   !hasEnoughReads(track),
                   let crop = cropper.crop(frame, box: PlayerCropper.torso(of: t.detectionBox)) {
                    readsThisFrame += 1
                    if let read = autoreleasepool(invoking: { self.reader.read(crop: crop) }) {
                        track.readings.append(JerseyReading(number: read.number, confidence: read.confidence, frame: index))
                    }
                }
                tracks[t.trackID] = track
            }
            progress(min(max(time / total, 0), 1))
        }
        if assetReader.status == .failed { throw assetReader.error ?? AnalyzeError.noVideo }

        var result = PlayTracking(playID: playID, clipID: clipID, clipStartSeconds: clipRange.lowerBound,
                                  frameInterval: interval, frameCount: lastFrameIndex + 1,
                                  imageWidth: Int(width), imageHeight: Int(height),
                                  detector: detector.detector.name + " + " + self.reader.name,
                                  cameraView: profile.view,
                                  tracks: tracks.values.sorted { $0.id < $1.id })
        TrackFinalizer.finalize(&result, team: team)
        progress(1)
        return result
    }

    /// Torso color of each detection big enough to sample, for the
    /// tracker's color check (an offense and a defense player crossing
    /// shouldn't swap IDs). Biggest boxes first, capped per frame.
    private func addColors(_ detections: inout [PlayerDetection], frame: CIImage) {
        let order = detections.indices
            .filter { detections[$0].box.height >= profile.minimumColorHeight }
            .sorted { detections[$0].box.height > detections[$1].box.height }
            .prefix(settings.maxColorChecksPerFrame)
        for i in order {
            let patch = PlayerCropper.colorPatch(of: detections[i].box)
            detections[i].color = autoreleasepool { cropper.averageColor(frame, box: patch) }
        }
    }

    private func hasEnoughReads(_ track: PlayerTrack) -> Bool {
        guard track.readings.count >= settings.enoughAgreeingReads else { return false }
        var counts: [Int: Int] = [:]
        for r in track.readings { counts[r.number, default: 0] += 1 }
        return (counts.values.max() ?? 0) >= settings.enoughAgreeingReads
    }

    enum AnalyzeError: LocalizedError {
        case noVideo
        var errorDescription: String? { "Couldn't read the video for this play." }
    }
}
