import XCTest
@testable import FilmRoomKit

/// The two camera-view tunings (All-22 and sideline) and the pieces they
/// switch on: cascaded buffers, camera motion compensation, color check.
final class TrackingProfileTests: XCTestCase {
    func testPresetsDifferWhereTheViewsDiffer() {
        let a = TrackingProfile.preset(for: .allTwentyTwo)
        let s = TrackingProfile.preset(for: .sideline)
        XCTAssertEqual(a.view, .allTwentyTwo)
        XCTAssertEqual(s.view, .sideline)
        // Small far players from behind the QB: less shrinking.
        XCTAssertGreaterThan(a.frameScale ?? 0, s.frameScale ?? 0)
        // Sideline players cross in depth: tighter matching boxes.
        XCTAssertLessThan(s.tracker.firstBuffer, a.tracker.firstBuffer)
        XCTAssertLessThan(s.tracker.secondBuffer, a.tracker.secondBuffer)
        // C-BIoU: small buffer first, bigger second.
        for p in [a, s] { XCTAssertLessThan(p.tracker.firstBuffer, p.tracker.secondBuffer) }
        // Sideline film pans; the drone hovers.
        XCTAssertTrue(s.compensateCameraMotion)
        XCTAssertFalse(a.compensateCameraMotion)
        XCTAssertGreaterThan(s.tracker.lostTrackSeconds, a.tracker.lostTrackSeconds)
    }

    func testOldGameWithoutCameraViewLoadsAsAllTwentyTwo() throws {
        let game = Game(teamID: UUID(), title: "Tue", cameraView: .sideline)
        let data = try LibraryStore.makeEncoder().encode(game)
        XCTAssertEqual(try LibraryStore.makeDecoder().decode(Game.self, from: data).cameraView, .sideline)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        object["cameraView"] = nil
        let old = try JSONSerialization.data(withJSONObject: object)
        XCTAssertEqual(try LibraryStore.makeDecoder().decode(Game.self, from: old).cameraView, .allTwentyTwo)
    }

    func testPlayTrackingRecordsTheView() throws {
        let t = PlayTracking(playID: UUID(), clipID: UUID(), clipStartSeconds: 0, frameInterval: 1.0 / 30,
                             imageWidth: 1920, imageHeight: 1080, detector: "test", cameraView: .sideline,
                             createdAt: Date(timeIntervalSince1970: 1_000))
        let data = try LibraryStore.makeEncoder().encode(t)
        XCTAssertEqual(try LibraryStore.makeDecoder().decode(PlayTracking.self, from: data).cameraView, .sideline)
    }
}

final class CameraMotionTests: XCTestCase {
    func testFitRecoversPanAndZoom() throws {
        let truth = CameraMotion(scale: 1.05, tx: -30, ty: 12)
        let from: [(x: Double, y: Double)] = [(0, 0), (1920, 0), (0, 1080), (960, 540), (1500, 900)]
        let to = from.map { truth.apply(x: $0.x, y: $0.y) }
        let m = try XCTUnwrap(CameraMotion.fit(from: from, to: to))
        XCTAssertEqual(m.scale, 1.05, accuracy: 1e-9)
        XCTAssertEqual(m.tx, -30, accuracy: 1e-6)
        XCTAssertEqual(m.ty, 12, accuracy: 1e-6)
    }

    func testHomographyInBottomLeftPixelsBecomesTopLeftMotion() throws {
        // A pure pan in CoreImage space: content moves right 20 and UP 10,
        // which in top-left pixels is right 20 and up (negative y) 10.
        let h: [[Double]] = [[1, 0, 20], [0, 1, 10], [0, 0, 1]]
        let m = try XCTUnwrap(CameraMotion.fit(homography: h, width: 480, height: 270, bottomLeftOrigin: true))
        XCTAssertEqual(m.scale, 1, accuracy: 1e-9)
        XCTAssertEqual(m.tx, 20, accuracy: 1e-9)
        XCTAssertEqual(m.ty, -10, accuracy: 1e-9)
        // Measured on a quarter-size frame: four times the pixels at full size.
        let full = m.upscaled(from: 0.25)
        XCTAssertEqual(full.tx, 80, accuracy: 1e-9)
        XCTAssertEqual(full.ty, -40, accuracy: 1e-9)
    }

    func testImplausibleMotionIsRejected() {
        XCTAssertTrue(CameraMotion(scale: 1.02, tx: 40, ty: -5).isPlausible(frameWidth: 1920, frameHeight: 1080))
        XCTAssertFalse(CameraMotion(scale: 1.5, tx: 0, ty: 0).isPlausible(frameWidth: 1920, frameHeight: 1080))
        XCTAssertFalse(CameraMotion(scale: 1, tx: 900, ty: 0).isPlausible(frameWidth: 1920, frameHeight: 1080))
    }

    /// Players standing still while the camera pans 40 px a frame (boxes
    /// are 30 px wide): without compensation the predicted boxes are left
    /// behind and the IDs are lost; with it every player keeps its ID.
    func testPanningCameraKeepsIDsWithCompensation() {
        func run(compensate: Bool) -> (framesWithAllIDs: Int, frames: Int) {
            let tracker = ByteTracker(settings: TrackingProfile.sideline.tracker, analysedFPS: 30)
            let field: [(Double, Double)] = [(400, 300), (700, 500), (1000, 350)]
            var offset = 0.0
            var good = 0, total = 0
            for f in 0..<30 {
                let pan = f >= 10 ? -40.0 : 0   // camera starts panning at frame 10
                offset += pan
                let dets = field.map {
                    PlayerDetection(box: BoxRect(x: $0.0 + offset, y: $0.1, width: 30, height: 60), score: 0.9)
                }
                let motion = compensate && pan != 0 ? CameraMotion(tx: pan) : nil
                let out = tracker.update(dets, cameraMotion: motion)
                if f >= 10 {
                    total += 1
                    if Set(out.map(\.trackID)) == [1, 2, 3] { good += 1 }
                }
            }
            return (good, total)
        }
        let with = run(compensate: true)
        XCTAssertEqual(with.framesWithAllIDs, with.frames)
        let without = run(compensate: false)
        XCTAssertLessThan(without.framesWithAllIDs, without.frames)
    }
}

final class ColorCheckTests: XCTestCase {
    private let scarlet = LabColor(red: 0.73, green: 0.0, blue: 0.0)
    private let white = LabColor(red: 0.95, green: 0.95, blue: 0.95)

    func testColorsUsedHereAreFarApart() {
        XCTAssertGreaterThan(scarlet.distance(to: white), 35)
    }

    func testDifferentJerseyNeverTakesOverATrack() {
        var settings = ByteTrackSettings()
        settings.maxColorDistance = 35
        let tracker = ByteTracker(settings: settings, analysedFPS: 30)
        for _ in 0..<5 {
            tracker.update([PlayerDetection(box: BoxRect(x: 100, y: 100, width: 30, height: 60), score: 0.9, color: scarlet)])
        }
        // Same spot, white jersey: a different player, not track 1.
        let out = tracker.update([PlayerDetection(box: BoxRect(x: 102, y: 100, width: 30, height: 60), score: 0.9, color: white)])
        XCTAssertFalse(out.contains { $0.trackID == 1 })
        // Without the check the same detection would continue track 1.
        let plain = ByteTracker(analysedFPS: 30)
        for _ in 0..<5 {
            plain.update([PlayerDetection(box: BoxRect(x: 100, y: 100, width: 30, height: 60), score: 0.9, color: scarlet)])
        }
        let same = plain.update([PlayerDetection(box: BoxRect(x: 102, y: 100, width: 30, height: 60), score: 0.9, color: white)])
        XCTAssertEqual(same.map(\.trackID), [1])
    }

    /// A receiver (white) and a corner (scarlet) run the same line in
    /// opposite directions and pass through each other: each ID must stay
    /// on one jersey color.
    func testCrossingPlayersKeepTheirOwnColors() {
        let tracker = ByteTracker(settings: TrackingProfile.sideline.tracker, analysedFPS: 30)
        var colorsByID: [Int: Set<String>] = [:]
        for f in 0..<40 {
            let a = PlayerDetection(box: BoxRect(x: 200 + Double(f) * 10, y: 300, width: 30, height: 60),
                                    score: 0.9, color: white)
            let b = PlayerDetection(box: BoxRect(x: 600 - Double(f) * 10, y: 302, width: 30, height: 60),
                                    score: 0.9, color: scarlet)
            for t in tracker.update([a, b]) {
                let isWhite = abs(t.detectionBox.x - a.box.x) < 1e-6 && abs(t.detectionBox.y - a.box.y) < 1e-6
                colorsByID[t.trackID, default: []].insert(isWhite ? "white" : "scarlet")
            }
        }
        XCTAssertFalse(colorsByID.isEmpty)
        for (_, colors) in colorsByID { XCTAssertEqual(colors.count, 1) }
    }
}

#if canImport(Vision) && canImport(CoreImage)
import CoreImage

/// Checks how Vision's registration result is read (which image is the
/// floating one, which way the warp goes, bottom-left pixels). Runs only on
/// Apple platforms.
final class CameraMotionEstimatorTests: XCTestCase {
    func testMeasuresAKnownPan() throws {
        // An opaque "field" with solid rectangles of many colors. Vision
        // can't register blurred random noise (it reports no movement),
        // so the texture needs distinct shapes, like players and lines.
        var seed: UInt64 = 42
        func next() -> Double {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Double(seed >> 11) / Double(UInt64(1) << 53)
        }
        var texture = CIImage(color: CIColor(red: 0.15, green: 0.45, blue: 0.15))
            .cropped(to: CGRect(x: -100, y: -100, width: 1160, height: 740))
        for _ in 0..<150 {
            let r = CGRect(x: next() * 1100 - 70, y: next() * 680 - 70, width: 10 + next() * 60, height: 10 + next() * 60)
            texture = CIImage(color: CIColor(red: next(), green: next(), blue: next())).cropped(to: r)
                .composited(over: texture)
        }
        let rect = CGRect(x: 0, y: 0, width: 960, height: 540)
        let first = texture.cropped(to: rect)
        // Content moves right 24 px and DOWN 12 px on screen (top-left
        // pixels), which is y -12 in CoreImage's bottom-left space.
        let second = texture.transformed(by: CGAffineTransform(translationX: 24, y: -12)).cropped(to: rect)
        let estimator = CameraMotionEstimator()
        XCTAssertNil(estimator.estimate(frame: first))
        // Compare the movement of the frame center: a tiny false zoom from
        // Vision (about 0.4% seen on a Mac) shifts tx/ty, which are measured
        // at the top-left corner, by a few pixels.
        func centerShift(_ m: CameraMotion) -> (x: Double, y: Double) {
            let c = m.apply(x: 480, y: 270)
            return (c.x - 480, c.y - 270)
        }
        let m = try XCTUnwrap(estimator.estimate(frame: second))
        XCTAssertEqual(centerShift(m).x, 24, accuracy: 3)
        XCTAssertEqual(centerShift(m).y, 12, accuracy: 3)
        XCTAssertEqual(m.scale, 1, accuracy: 0.02)
        // And back again: the opposite pan.
        let back = try XCTUnwrap(estimator.estimate(frame: first))
        XCTAssertEqual(centerShift(back).x, -24, accuracy: 3)
        XCTAssertEqual(centerShift(back).y, -12, accuracy: 3)
    }
}
#endif
