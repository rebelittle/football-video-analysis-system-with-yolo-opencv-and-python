import XCTest
@testable import FilmRoomKit

final class AssignmentTests: XCTestCase {
    func testPicksCheapestPairing() {
        // Greedy would take (0,0)=1 then (1,1)=9; the best total is 2+2.
        let cost: [[Double]] = [[1, 2], [2, 9]]
        let r = Assignment.solve(cost: cost, limit: 100)
        XCTAssertEqual(r.matches.map { [$0.row, $0.column] }.sorted { $0[0] < $1[0] }, [[0, 1], [1, 0]])
    }

    func testCostLimitLeavesPairsUnmatched() {
        let r = Assignment.solve(cost: [[0.9, 0.1], [0.95, 0.85]], limit: 0.8)
        XCTAssertEqual(r.matches.map { [$0.row, $0.column] }, [[0, 1]])
        XCTAssertEqual(r.unmatchedRows, [1])
        XCTAssertEqual(r.unmatchedColumns, [0])
    }

    func testRectangularAndEmpty() {
        let r = Assignment.solve(cost: [[0.1, 0.5, 0.2]], limit: 0.8)
        XCTAssertEqual(r.matches.map { $0.column }, [0])
        XCTAssertEqual(r.unmatchedColumns, [1, 2])
        let e = Assignment.solve(cost: [], limit: 0.8)
        XCTAssertTrue(e.matches.isEmpty)
        // No tracks yet: every detection must come back unmatched, or no
        // track could ever start.
        let first = Assignment.solve(cost: [], columns: 3, limit: 0.8)
        XCTAssertEqual(first.unmatchedColumns, [0, 1, 2])
    }
}

final class ByteTrackerTests: XCTestCase {
    private func det(_ x: Double, _ y: Double, _ score: Double = 0.9) -> PlayerDetection {
        PlayerDetection(box: BoxRect(x: x, y: y, width: 30, height: 60), score: score)
    }

    func testTwoRunnersKeepTheirIDs() {
        let tracker = ByteTracker(analysedFPS: 30)
        var idsA = Set<Int>(), idsB = Set<Int>()
        for f in 0..<60 {
            // A runs right, B runs left, 6 px a frame, 200 px apart vertically.
            let out = tracker.update([det(100 + Double(f) * 6, 300), det(700 - Double(f) * 6, 500)])
            for t in out {
                if t.box.centerY < 400 { idsA.insert(t.trackID) } else { idsB.insert(t.trackID) }
            }
        }
        XCTAssertEqual(idsA.count, 1)
        XCTAssertEqual(idsB.count, 1)
        XCTAssertNotEqual(idsA, idsB)
    }

    func testFastPlayerStillMatchedWithBufferedIoU() {
        // 22 px a frame on a 30 px wide box: plain IoU from one frame to the
        // next is about 0.15, under what ByteTrack's 0.8 cost limit accepts.
        let tracker = ByteTracker(analysedFPS: 30)
        var ids = Set<Int>()
        for f in 0..<20 {
            for t in tracker.update([det(100 + Double(f) * 22, 300)]) { ids.insert(t.trackID) }
        }
        XCTAssertEqual(ids.count, 1)
    }

    func testLowScoreDetectionKeepsTrackAlive() {
        let tracker = ByteTracker(analysedFPS: 30)
        for f in 0..<10 { tracker.update([det(100 + Double(f) * 2, 300)]) }
        // In a pile: the detector is unsure (0.3) but it's the same player.
        let out = tracker.update([det(120, 300, 0.3)])
        XCTAssertEqual(out.map(\.trackID), [1])
    }

    func testHiddenPlayerReturnsWithSameID() {
        let tracker = ByteTracker(analysedFPS: 30)
        for f in 0..<10 { tracker.update([det(100 + Double(f) * 3, 300)]) }
        for _ in 0..<12 { XCTAssertTrue(tracker.update([]).isEmpty) }   // 0.4 s behind a lineman
        let back = tracker.update([det(100 + 22 * 3, 300)])
        XCTAssertEqual(back.map(\.trackID), [1])
    }

    func testOneFrameNoiseNeverGetsAnID() {
        let tracker = ByteTracker(analysedFPS: 30)
        tracker.update([det(100, 300)])                 // frame 1: confirmed at once
        let out = tracker.update([det(100, 300), det(900, 900)])   // a blip
        XCTAssertEqual(out.map(\.trackID), [1])
        let next = tracker.update([det(100, 300)])
        XCTAssertEqual(next.map(\.trackID), [1])
    }
}

final class TilingTests: XCTestCase {
    func testTilesCoverFrameEdgeToEdge() {
        let tiles = Tiling.tiles(width: 1152, height: 648, tileWidth: 672, tileHeight: 384, overlap: 0.15)
        XCTAssertEqual(tiles.count, 4)
        XCTAssertEqual(tiles.map(\.maxX).max(), 1152)
        XCTAssertEqual(tiles.map(\.maxY).max(), 648)
        XCTAssertEqual(tiles.map(\.minX).min(), 0)
    }

    func testSmallFrameIsOneTile() {
        XCTAssertEqual(Tiling.tiles(width: 300, height: 200, tileWidth: 384, tileHeight: 384).count, 1)
    }

    func testSuppressMergesTileDuplicates() {
        let a = PlayerDetection(box: BoxRect(x: 100, y: 100, width: 30, height: 60), score: 0.9)
        let b = PlayerDetection(box: BoxRect(x: 102, y: 101, width: 30, height: 60), score: 0.8)
        let half = PlayerDetection(box: BoxRect(x: 100, y: 100, width: 15, height: 60), score: 0.7)
        let other = PlayerDetection(box: BoxRect(x: 300, y: 100, width: 30, height: 60), score: 0.6)
        XCTAssertEqual(Tiling.suppress([b, half, a, other]), [a, other])
    }
}

final class JerseyColorTests: XCTestCase {
    func testKnownLabValues() {
        let white = LabColor(red: 1, green: 1, blue: 1)
        XCTAssertEqual(white.l, 100, accuracy: 0.05)
        XCTAssertEqual(white.a, 0, accuracy: 0.05)
        XCTAssertEqual(white.b, 0, accuracy: 0.05)
        // Pure sRGB red is about L 53.24, a 80.09, b 67.20.
        let red = LabColor(red: 1, green: 0, blue: 0)
        XCTAssertEqual(red.l, 53.24, accuracy: 0.1)
        XCTAssertEqual(red.a, 80.09, accuracy: 0.2)
        XCTAssertEqual(red.b, 67.20, accuracy: 0.2)
        let back = red.rgb
        XCTAssertEqual(back.red, 1, accuracy: 0.01)
        XCTAssertEqual(back.green, 0, accuracy: 0.01)
    }

    func testTwoGroupsSplitScarletFromWhite() {
        let scarlet = (0..<6).map { i in LabColor(red: 0.73 + Double(i) * 0.01, green: 0, blue: 0.0) }
        let white = (0..<5).map { i in LabColor(red: 0.9 - Double(i) * 0.02, green: 0.9, blue: 0.9) }
        let (_, labels) = JerseyClustering.twoGroups(scarlet + white)
        XCTAssertEqual(Set(labels.prefix(6)).count, 1)
        XCTAssertEqual(Set(labels.suffix(5)).count, 1)
        XCTAssertNotEqual(labels.first, labels.last)
    }
}

final class JerseyNumberTests: XCTestCase {
    func testParser() {
        XCTAssertEqual(JerseyTextParser.number(from: "23"), 23)
        XCTAssertEqual(JerseyTextParser.number(from: "#7"), 7)
        XCTAssertEqual(JerseyTextParser.number(from: "2 3"), 23)
        XCTAssertEqual(JerseyTextParser.number(from: "Z3"), 23)
        XCTAssertEqual(JerseyTextParser.number(from: "0"), 0)
        XCTAssertNil(JerseyTextParser.number(from: "123"))
        XCTAssertNil(JerseyTextParser.number(from: "OHIO"))
        XCTAssertNil(JerseyTextParser.number(from: "OS"))
        XCTAssertNil(JerseyTextParser.number(from: ""))
    }

    func testVotingWithRosterAndPartialDigits() {
        let reads = [JerseyReading(number: 23, confidence: 0.8, frame: 1),
                     JerseyReading(number: 3, confidence: 0.6, frame: 2),
                     JerseyReading(number: 28, confidence: 0.5, frame: 3),
                     JerseyReading(number: 77, confidence: 0.9, frame: 4)]
        let tally = JerseyVoting.tally(reads, candidates: [23, 28, 3])
        XCTAssertEqual(tally[23] ?? 0, 0.8 + 0.6 * 0.25, accuracy: 1e-9)
        XCTAssertEqual(tally[3] ?? 0, 0.6, accuracy: 1e-9)
        XCTAssertNil(tally[77])   // not on the roster
    }

    func testAssignerKeepsNumbersUniqueOnField() {
        let a = NumberAssigner.Candidate(trackID: 1, group: 0, frames: 0...100, tally: [23: 5, 28: 2])
        let b = NumberAssigner.Candidate(trackID: 2, group: 0, frames: 10...90, tally: [23: 3, 28: 2.5])
        // Same number, other jersey color: allowed.
        let c = NumberAssigner.Candidate(trackID: 3, group: 1, frames: 0...100, tally: [23: 4])
        // Same color but a later stretch of the same player (track broke): allowed.
        let d = NumberAssigner.Candidate(trackID: 4, group: 0, frames: 101...150, tally: [23: 2])
        let out = NumberAssigner().assign([a, b, c, d])
        XCTAssertEqual(out[1]?.number, 23)
        XCTAssertNil(out[2])   // best 23 is taken; 28 is not 1.5x ahead of 23 so it isn't trusted
        XCTAssertEqual(out[3]?.number, 23)
        XCTAssertEqual(out[4]?.number, 23)
    }

    func testAssignerFallsBackToClearSecondChoice() {
        let a = NumberAssigner.Candidate(trackID: 1, group: 0, frames: 0...100, tally: [23: 6])
        let b = NumberAssigner.Candidate(trackID: 2, group: 0, frames: 0...100, tally: [23: 4, 28: 1.3])
        let out = NumberAssigner().assign([a, b])
        XCTAssertEqual(out[1]?.number, 23)
        XCTAssertEqual(out[2]?.number, 28)
    }

    func testManualNumberWins() {
        let a = NumberAssigner.Candidate(trackID: 1, group: 0, frames: 0...100, tally: [23: 9], fixedNumber: 45)
        let b = NumberAssigner.Candidate(trackID: 2, group: 0, frames: 0...100, tally: [45: 9])
        let out = NumberAssigner().assign([a, b])
        XCTAssertEqual(out[1]?.number, 45)
        XCTAssertNil(out[2])
    }
}

final class PlayTrackingTests: XCTestCase {
    private let scarlet = LabColor(red: 0.73, green: 0.0, blue: 0.0)
    private let white = LabColor(red: 0.92, green: 0.92, blue: 0.92)

    private func track(_ id: Int, color: LabColor, reads: [Int], frames: ClosedRange<Int> = 0...20) -> PlayerTrack {
        PlayerTrack(id: id,
                    samples: frames.map { TrackSample(frame: $0, box: BoxRect(x: 0.1 * Double(id), y: 0.5, width: 0.02, height: 0.05), score: 0.9) },
                    colorSamples: Array(repeating: color, count: 5),
                    readings: reads.enumerated().map { JerseyReading(number: $0.element, confidence: 0.8, frame: $0.offset) })
    }

    func testFinalizeWithKitsCreditsRightSide() {
        let defense = JerseyKit(name: "Scarlet", color: scarlet, side: .defense)
        let offense = JerseyKit(name: "White", color: white, side: .offense)
        let lb = Player(number: 22, name: "LB", side: .defense)
        let rb = Player(number: 22, name: "RB", side: .offense)
        let team = Team(name: "T", players: [lb, rb], kits: [defense, offense])
        var t = PlayTracking(playID: UUID(), clipID: UUID(), clipStartSeconds: 10, frameInterval: 1.0 / 30, imageWidth: 1920, imageHeight: 1080,
                             detector: "test", tracks: [track(1, color: scarlet, reads: [22, 22]),
                                                        track(2, color: white, reads: [22, 22, 22])])
        TrackFinalizer.finalize(&t, team: team)
        XCTAssertEqual(t.tracks.map(\.number), [22, 22])
        XCTAssertEqual(t.player(for: t.tracks[0], in: team)?.id, lb.id)
        XCTAssertEqual(t.player(for: t.tracks[1], in: team)?.id, rb.id)
    }

    func testFinalizeWithoutKitsSplitsIntoTwoGroups() {
        let team = Team(name: "T", players: [Player(number: 5), Player(number: 9)])
        var t = PlayTracking(playID: UUID(), clipID: UUID(), clipStartSeconds: 0, frameInterval: 1.0 / 30, imageWidth: 1920, imageHeight: 1080,
                             detector: "test", tracks: [track(1, color: scarlet, reads: [5, 5]),
                                                        track(2, color: scarlet, reads: []),
                                                        track(3, color: white, reads: [9, 9])])
        TrackFinalizer.finalize(&t, team: team)
        XCTAssertEqual(t.groupColors.count, 2)
        XCTAssertEqual(t.tracks[0].group, t.tracks[1].group)
        XCTAssertNotEqual(t.tracks[0].group, t.tracks[2].group)
        XCTAssertEqual(t.tracks.map(\.number), [5, nil, 9])
    }

    func testBoxLookupInterpolatesAndTapFindsTrack() throws {
        var tr = PlayerTrack(id: 7)
        tr.samples = [TrackSample(frame: 0, box: BoxRect(x: 0.1, y: 0.1, width: 0.1, height: 0.2), score: 1),
                      TrackSample(frame: 2, box: BoxRect(x: 0.3, y: 0.1, width: 0.1, height: 0.2), score: 1),
                      TrackSample(frame: 20, box: BoxRect(x: 0.9, y: 0.1, width: 0.1, height: 0.2), score: 1)]
        XCTAssertEqual(tr.box(atFrame: 1)?.x ?? -1, 0.2, accuracy: 1e-9)
        XCTAssertNil(tr.box(atFrame: 10))      // 18 frame gap: hidden
        XCTAssertNil(tr.box(atFrame: 25))      // after the track ends
        // The play's clip is the second one; frame 1 is 5.5 s into the clip.
        let first = Clip(videoFileName: "a.mov", frameRate: .fps60, frameCount: 600)
        let second = Clip(videoFileName: "b.mov", frameRate: .fps60, frameCount: 600)
        var game = Game(teamID: UUID(), title: "Practice")
        game.appendClips([first, second], onePlayPerClip: true)
        let t = PlayTracking(playID: UUID(), clipID: second.id, clipStartSeconds: 5, frameInterval: 0.5,
                             imageWidth: 1920, imageHeight: 1080, detector: "test", tracks: [tr])
        let f = try XCTUnwrap(t.frame(atTimelineSeconds: 15.5, in: game))
        XCTAssertEqual(f, 1, accuracy: 1e-9)
        XCTAssertNil(t.frame(atTimelineSeconds: 5.5, in: game))       // that's the first clip
        XCTAssertEqual(t.timelineSeconds(atFrame: 2, in: game) ?? -1, 16, accuracy: 1e-9)
        XCTAssertEqual(t.trackID(atX: 0.25, y: 0.2, frame: f), 7)
        XCTAssertNil(t.trackID(atX: 0.8, y: 0.8, frame: f))
        // Deleting the first clip shifts the timeline; the boxes follow.
        game.removeClip(id: first.id)
        XCTAssertEqual(t.frame(atTimelineSeconds: 5.5, in: game) ?? -1, 1, accuracy: 1e-9)
    }

    func testTrackingRoundTripsThroughStore() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = try LibraryStore(directory: dir)
        defer { try? FileManager.default.removeItem(at: dir) }
        var tr = PlayerTrack(id: 1, samples: [TrackSample(frame: 0, box: BoxRect(x: 0, y: 0, width: 0.1, height: 0.1), score: 0.5)])
        tr.manualNumber = 44
        let t = PlayTracking(playID: UUID(), clipID: UUID(), clipStartSeconds: 1, frameInterval: 1.0 / 30, frameCount: 1,
                             imageWidth: 1920, imageHeight: 1080, detector: "test",
                             createdAt: Date(timeIntervalSince1970: 1_000), tracks: [tr])
        try store.saveTracking(t)
        XCTAssertEqual(try store.loadTracking(playID: t.playID), t)
        XCTAssertEqual(store.pruneTracking(keeping: []), 1)
        XCTAssertNil(try store.loadTracking(playID: t.playID))
    }

    func testOldTeamWithoutKitsStillLoads() throws {
        let json = #"{"id":"7C9E6679-7425-40DE-944B-E07FC1F90AE7","name":"T","players":[]}"#
        let team = try JSONDecoder().decode(Team.self, from: Data(json.utf8))
        XCTAssertTrue(team.kits.isEmpty)
    }
}
