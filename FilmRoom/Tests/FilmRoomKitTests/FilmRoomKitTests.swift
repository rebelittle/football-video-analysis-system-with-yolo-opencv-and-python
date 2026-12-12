import XCTest
@testable import FilmRoomKit

final class FrameRateTests: XCTestCase {
    func testSixtyFPSFrameMath() {
        let r = FrameRate.fps60
        XCTAssertEqual(r.frame(at: 0), 0)
        XCTAssertEqual(r.frame(at: 3.0 / 60.0), 3)          // exact boundary
        XCTAssertEqual(r.frame(at: 1.0), 60)
        XCTAssertEqual(r.seconds(atFrame: 90), 1.5, accuracy: 1e-9)
    }

    func testNTSCSnapping() {
        let r = FrameRate(nominalFPS: 59.94)
        XCTAssertEqual(r, .fps5994)
        XCTAssertEqual(r.framesPerSecond, 59.94, accuracy: 0.001)
        // Round trip every frame of a 10 second clip.
        for f in 0..<600 { XCTAssertEqual(r.frame(at: r.seconds(atFrame: f)), f) }
    }

    func testOddRateKept() {
        XCTAssertEqual(FrameRate(nominalFPS: 25).framesPerSecond, 25, accuracy: 1e-9)
    }
}

final class PlaySplitterTests: XCTestCase {
    let r = FrameRate.fps60

    func testMarksBecomePlays() {
        let plays = PlaySplitter.plays(fromMarks: [40, 10, 25], duration: 60, frameRate: r)
        XCTAssertEqual(plays.map(\.start), [10, 25, 40])
        XCTAssertEqual(plays.map(\.end), [25, 40, 60])
    }

    func testDoubleTapIgnored() {
        let plays = PlaySplitter.plays(fromMarks: [10, 10.2, 30], duration: 60, frameRate: r)
        XCTAssertEqual(plays.map(\.start), [10, 30])
        XCTAssertEqual(plays[0].end, 30)
    }

    func testTinyTailMerged() {
        let plays = PlaySplitter.plays(fromMarks: [10, 59.5], duration: 60, frameRate: r)
        XCTAssertEqual(plays.count, 1)
        XCTAssertEqual(plays[0].end, 60)
    }

    func testSplitAndMerge() {
        var plays = [Play(start: 0, end: 20, tags: [
            StatTag(kind: .tackle, playerIDs: [UUID()], videoSeconds: 5),
            StatTag(kind: .passBreakup, playerIDs: [UUID()], videoSeconds: 15),
        ])]
        XCTAssertTrue(PlaySplitter.split(&plays, at: 10, frameRate: r))
        XCTAssertEqual(plays.count, 2)
        XCTAssertEqual(plays[0].tags.map(\.kind), [.tackle])
        XCTAssertEqual(plays[1].tags.map(\.kind), [.passBreakup])
        XCTAssertFalse(PlaySplitter.split(&plays, at: 10, frameRate: r)) // on a boundary
        XCTAssertTrue(PlaySplitter.mergeWithNext(&plays, index: 0))
        XCTAssertEqual(plays.count, 1)
        XCTAssertEqual(plays[0].end, 20)
        XCTAssertEqual(plays[0].tags.count, 2)
    }

    func testMarkSnapLiveAppend() {
        var plays: [Play] = []
        PlaySplitter.markSnap(&plays, at: 5, duration: 100, frameRate: r)
        PlaySplitter.markSnap(&plays, at: 30, duration: 100, frameRate: r)
        XCTAssertEqual(plays.map(\.start), [5, 30])
        XCTAssertEqual(plays[0].end, 30)
        XCTAssertEqual(PlaySplitter.index(of: 31, in: plays), 1)
    }

    func testEndPlayLeavesGapAndSnapFillsIt() {
        var plays: [Play] = []
        PlaySplitter.markSnap(&plays, at: 5, duration: 100, frameRate: r)
        PlaySplitter.markSnap(&plays, at: 40, duration: 100, frameRate: r)
        XCTAssertTrue(PlaySplitter.endPlay(&plays, at: 12, frameRate: r))
        XCTAssertEqual(plays[0].end, 12)
        XCTAssertNil(PlaySplitter.index(of: 20, in: plays))           // huddle gap
        PlaySplitter.markSnap(&plays, at: 30, duration: 100, frameRate: r)
        XCTAssertEqual(plays.map(\.start), [5, 30, 40])
        XCTAssertEqual(plays[1].end, 40)
        XCTAssertFalse(PlaySplitter.endPlay(&plays, at: 20, frameRate: r)) // in a gap
        PlaySplitter.markSnap(&plays, at: 30, duration: 100, frameRate: r)  // same frame again
        XCTAssertEqual(plays.count, 3)
    }

    func testDeleteKeepsGaps() {
        var plays = [Play(start: 0, end: 10), Play(start: 10, end: 20), Play(start: 25, end: 30)]
        PlaySplitter.delete(&plays, index: 2)
        XCTAssertEqual(plays.last?.end, 20)        // gap before it: not absorbed
        PlaySplitter.delete(&plays, index: 1)
        XCTAssertEqual(plays.map(\.end), [20])    // contiguous: absorbed
    }
}

final class StatLedgerTests: XCTestCase {
    let a = UUID(), b = UUID(), c = UUID()

    func testSoloAndAssistedTackles() {
        let plays = [
            Play(start: 0, end: 5, tags: [StatTag(kind: .tackle, playerIDs: [a])]),
            Play(start: 5, end: 10, tags: [StatTag(kind: .tackle, playerIDs: [a, b])]),
        ]
        let t = StatLedger.totals(for: plays)
        XCTAssertEqual(t[a]?.soloTackles, 1)
        XCTAssertEqual(t[a]?.assistedTackles, 1)
        XCTAssertEqual(t[a]?.totalTackles, 2)      // NCAA: solo + assisted
        XCTAssertEqual(t[b]?.totalTackles, 1)
    }

    func testHalfSack() {
        let plays = [
            Play(start: 0, end: 5, tags: [StatTag(kind: .sack, playerIDs: [a, b])]),
            Play(start: 5, end: 10, tags: [StatTag(kind: .sack, playerIDs: [a])]),
        ]
        let t = StatLedger.totals(for: plays)
        XCTAssertEqual(t[a]?.totalSacks, 1.5)
        XCTAssertEqual(t[b]?.totalSacks, 0.5)
        XCTAssertEqual(t[b]?.totalTFL, 0.5)
        XCTAssertEqual(t[a]?.totalTackles, 2)
    }

    func testSackNotDoubleCountedWithTackle() {
        let plays = [Play(start: 0, end: 5, tags: [
            StatTag(kind: .sack, playerIDs: [a]),
            StatTag(kind: .tackle, playerIDs: [a]),
            StatTag(kind: .tackleForLoss, playerIDs: [a]),
        ])]
        let t = StatLedger.totals(for: plays)
        XCTAssertEqual(t[a]?.totalTackles, 1)
        XCTAssertEqual(t[a]?.totalTFL, 1)
    }

    func testValidation() {
        XCTAssertEqual(StatLedger.validate(StatTag(kind: .interception, playerIDs: [a, b])), .tooManyPlayers(.interception))
        XCTAssertEqual(StatLedger.validate(StatTag(kind: .tackle, playerIDs: [])), .noPlayers)
        XCTAssertEqual(StatLedger.validate(StatTag(kind: .tackle, playerIDs: [a, a])), .duplicatePlayer)
        XCTAssertNil(StatLedger.validate(StatTag(kind: .tackle, playerIDs: [a, b, c])))
    }

    func testPassesDefended() {
        let plays = [
            Play(start: 0, end: 5, tags: [StatTag(kind: .passBreakup, playerIDs: [a])]),
            Play(start: 5, end: 10, tags: [StatTag(kind: .interception, playerIDs: [a])]),
        ]
        XCTAssertEqual(StatLedger.totals(for: plays)[a]?.passesDefended, 2)
    }
}

final class StoreAndExportTests: XCTestCase {
    func testRoundTrip() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = try LibraryStore(directory: dir)
        let team = Team(name: "Ohio State Club", players: [Player(number: 22, name: "Smith", position: "LB")])
        let game = Game(teamID: team.id, title: "Practice", frameRate: .fps5994,
                        clips: [Clip(videoFileName: "x.mov", frameRate: .fps5994, frameCount: 7193)],
                        plays: [Play(start: 0, end: 6, tags: [StatTag(kind: .sack, playerIDs: [team.players[0].id])])])
        let lib = Library(teams: [team], games: [game])
        try store.save(lib)
        XCTAssertEqual(try store.load(), lib)
    }

    func testCSV() {
        let p = Player(number: 22, name: "Smith, Jr.", position: "LB")
        let team = Team(name: "T", players: [p, Player(number: 1)])
        var line = StatLine(); line.soloSacks = 1; line.assistedSacks = 1; line.soloTackles = 2
        let csv = StatsExport.csv(team: team, totals: [p.id: line])
        let rows = csv.split(separator: "\n")
        XCTAssertEqual(rows.count, 2) // header + one non-empty player
        XCTAssertEqual(rows[1], "22,\"Smith, Jr.\",LB,2,0,2,0,1.5,0,0,0,0,0")
    }

    func testRosterParser() {
        XCTAssertEqual(RosterParser.parse("1, 4, 22 55").map(\.number), [1, 4, 22, 55])
        let ps = RosterParser.parse("22 John Smith LB\n#9 Jones\n7 Lee FS")
        XCTAssertEqual(ps.map(\.number), [22, 9, 7])
        XCTAssertEqual(ps[0].name, "John Smith")
        XCTAssertEqual(ps[0].position, "LB")
        XCTAssertEqual(ps[1].position, "")
        XCTAssertEqual(ps[2].position, "FS")
    }
}

final class ClipTests: XCTestCase {
    let r = FrameRate.fps60

    func clip(_ seconds: Int) -> Clip {
        Clip(videoFileName: UUID().uuidString + ".mp4", frameRate: r, frameCount: seconds * 60)
    }

    func testOnePlayPerClip() {
        var game = Game(teamID: UUID(), title: "Practice")
        game.appendClips([clip(8), clip(6), clip(10)], onePlayPerClip: true)
        XCTAssertEqual(game.durationSeconds, 24)
        XCTAssertEqual(game.clipStarts, [0, 8, 14])
        XCTAssertEqual(game.clipBoundaries, [8, 14])
        XCTAssertEqual(game.plays.map(\.start), [0, 8, 14])
        XCTAssertEqual(game.plays.map(\.end), [8, 14, 24])
        XCTAssertEqual(game.clipIndex(at: 13.9), 1)
        XCTAssertEqual(game.clipIndex(at: 14), 2)
        XCTAssertNil(game.clipIndex(at: 24))
        // Adding the next rep later appends a play at the end.
        game.appendClips([clip(5)], onePlayPerClip: true)
        XCTAssertEqual(game.plays.last?.start, 24)
        XCTAssertEqual(game.plays.last?.end, 29)
    }

    func testRemoveClipShiftsLaterPlays() {
        var game = Game(teamID: UUID(), title: "Practice")
        game.appendClips([clip(8), clip(6), clip(10)], onePlayPerClip: true)
        let removed = game.removeClip(id: game.clips[1].id)
        XCTAssertNotNil(removed)
        XCTAssertEqual(game.clips.count, 2)
        XCTAssertEqual(game.plays.map(\.start), [0, 8])
        XCTAssertEqual(game.plays.map(\.end), [8, 18])
    }

    func testSnapInGapStopsAtClipEnd() {
        var game = Game(teamID: UUID(), title: "Practice")
        game.appendClips([clip(10), clip(10)], onePlayPerClip: true)
        PlaySplitter.endPlay(&game.plays, at: 6, frameRate: r)          // trim rep 1
        PlaySplitter.markSnap(&game.plays, at: 7, duration: game.durationSeconds,
                              frameRate: r, clipBoundaries: game.clipBoundaries)
        XCTAssertEqual(game.plays.map(\.start), [0, 7, 10])
        XCTAssertEqual(game.plays[1].end, 10)                          // not past the clip
    }

    func testDeleteDoesNotAbsorbAcrossClips() {
        var game = Game(teamID: UUID(), title: "Practice")
        game.appendClips([clip(10), clip(10)], onePlayPerClip: true)
        PlaySplitter.delete(&game.plays, index: 1, clipBoundaries: game.clipBoundaries)
        XCTAssertEqual(game.plays.map(\.end), [10])
    }

    func testLegacyGameDecodes() throws {
        let teamID = UUID(), gameID = UUID()
        let json = """
        {"id":"\(gameID)","teamID":"\(teamID)","title":"Old","opponent":"","date":0,
         "videoFileName":"old.mov","frameRate":{"frameDuration":1,"timescale":60},
         "durationSeconds":20,"plays":[{"id":"\(UUID())","start":0,"end":20,"playType":"","result":"","notes":"","tags":[]}]}
        """
        let game = try JSONDecoder().decode(Game.self, from: Data(json.utf8))
        XCTAssertEqual(game.clips.count, 1)
        XCTAssertEqual(game.clips[0].videoFileName, "old.mov")
        XCTAssertEqual(game.clips[0].frameCount, 1200)
        XCTAssertEqual(game.durationSeconds, 20, accuracy: 1e-9)
        XCTAssertEqual(game.plays.count, 1)
        // Saves back in the new format.
        let again = try JSONDecoder().decode(Game.self, from: try JSONEncoder().encode(game))
        XCTAssertEqual(again, game)
    }
}
