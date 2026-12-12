import Foundation

// MARK: - Roster

public enum PlayerSide: String, Codable, CaseIterable, Sendable {
    case offense, defense, specialTeams, both
}

public struct Player: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var number: Int
    public var name: String
    public var position: String
    public var side: PlayerSide

    public init(id: UUID = UUID(), number: Int, name: String = "", position: String = "", side: PlayerSide = .defense) {
        self.id = id
        self.number = number
        self.name = name
        self.position = position
        self.side = side
    }

    /// "#22 Smith" or "#22" when no name was entered.
    public var label: String { name.isEmpty ? "#\(number)" : "#\(number) \(name)" }
}

public struct Team: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var players: [Player]
    /// Jersey colors the player tracker has been taught (for example
    /// "Scarlet = defense, White = offense"). See Tracking/JerseyColor.swift.
    public var kits: [JerseyKit]

    public init(id: UUID = UUID(), name: String, players: [Player] = [], kits: [JerseyKit] = []) {
        self.id = id
        self.name = name
        self.players = players
        self.kits = kits
    }

    private enum CodingKeys: String, CodingKey { case id, name, players, kits }

    // Libraries saved before kits existed have no "kits" key.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        players = try c.decodeIfPresent([Player].self, forKey: .players) ?? []
        kits = try c.decodeIfPresent([JerseyKit].self, forKey: .kits) ?? []
    }

    public var defenders: [Player] {
        players.filter { $0.side == .defense || $0.side == .both || $0.side == .specialTeams }
            .sorted { $0.number < $1.number }
    }

    public func player(_ id: UUID) -> Player? { players.first { $0.id == id } }
}

// MARK: - Plays and tags

/// Hudl-style O/D/K column.
public enum PlayUnit: String, Codable, CaseIterable, Sendable {
    case offense = "O", defense = "D", kicking = "K"
}

/// Stats a coach taps on a play. Solo vs assisted is decided by how many
/// players are attached to the tag (1 = solo, 2 or more = assisted each).
public enum StatKind: String, Codable, CaseIterable, Sendable {
    case tackle
    case sack            // two players on one sack = a half-sack each
    case tackleForLoss
    case passBreakup
    case interception
    case forcedFumble
    case fumbleRecovery

    public var title: String {
        switch self {
        case .tackle: "Tackle"
        case .sack: "Sack"
        case .tackleForLoss: "TFL"
        case .passBreakup: "PBU"
        case .interception: "INT"
        case .forcedFumble: "FF"
        case .fumbleRecovery: "FR"
        }
    }

    /// Kinds that NCAA credits to one player only.
    public var isSinglePlayerOnly: Bool {
        switch self {
        case .passBreakup, .interception, .forcedFumble, .fumbleRecovery: true
        case .tackle, .sack, .tackleForLoss: false
        }
    }
}

public struct StatTag: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var kind: StatKind
    public var playerIDs: [UUID]
    /// Where in the video the tag was made, so "jump to tag" works.
    public var videoSeconds: Double?
    public var createdAt: Date

    public init(id: UUID = UUID(), kind: StatKind, playerIDs: [UUID], videoSeconds: Double? = nil, createdAt: Date = Date()) {
        self.id = id
        self.kind = kind
        self.playerIDs = playerIDs
        self.videoSeconds = videoSeconds
        self.createdAt = createdAt
    }

    public var isAssisted: Bool { playerIDs.count > 1 }
}

public struct Play: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    /// Seconds into the game video.
    public var start: Double
    public var end: Double
    public var unit: PlayUnit?
    public var down: Int?
    public var distance: Int?
    /// Signed yard line, negative = own side (Hudl convention: -25 is own 25).
    public var yardLine: Int?
    public var playType: String
    public var result: String
    public var gainLoss: Int?
    public var notes: String
    public var tags: [StatTag]

    public init(id: UUID = UUID(), start: Double, end: Double, unit: PlayUnit? = nil,
                down: Int? = nil, distance: Int? = nil, yardLine: Int? = nil,
                playType: String = "", result: String = "", gainLoss: Int? = nil,
                notes: String = "", tags: [StatTag] = []) {
        self.id = id
        self.start = start
        self.end = end
        self.unit = unit
        self.down = down
        self.distance = distance
        self.yardLine = yardLine
        self.playType = playType
        self.result = result
        self.gainLoss = gainLoss
        self.notes = notes
        self.tags = tags
    }

    public var duration: Double { end - start }
}

// MARK: - Clips and games

/// One video file. At practice the drone is started and stopped for each
/// rep, so a practice is many short clips; game film from another team is
/// usually one long clip. Both are handled the same way.
public struct Clip: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    /// File name inside the app's Film folder. Relative, so the library
    /// survives app reinstalls and container path changes.
    public var videoFileName: String
    public var frameRate: FrameRate
    /// Whole frames in the clip's video track. Durations are kept in frames
    /// so clip start times on the combined timeline are exact.
    public var frameCount: Int
    /// The name the file had on the drone or in Files, for reference.
    public var originalName: String
    /// From the file's metadata when present; used to order clips.
    public var recordedAt: Date?

    public init(id: UUID = UUID(), videoFileName: String, frameRate: FrameRate, frameCount: Int,
                originalName: String = "", recordedAt: Date? = nil) {
        self.id = id
        self.videoFileName = videoFileName
        self.frameRate = frameRate
        self.frameCount = frameCount
        self.originalName = originalName
        self.recordedAt = recordedAt
    }

    public var durationSeconds: Double { frameRate.seconds(atFrame: frameCount) }
}

/// A practice or a game: clips played back to back on one timeline, and the
/// plays cut from it. Play start/end times are on that combined timeline.
public struct Game: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var teamID: UUID
    public var title: String
    public var opponent: String
    public var date: Date
    /// Frame rate used for frame stepping on the combined timeline (the
    /// first clip's rate).
    public var frameRate: FrameRate
    public var clips: [Clip]
    public var plays: [Play]
    /// Where the film was shot from; picks the tracking tuning. Older
    /// libraries have none and load as All-22 (the drone at practice).
    public var cameraView: CameraView

    public init(id: UUID = UUID(), teamID: UUID, title: String, opponent: String = "",
                date: Date = Date(), frameRate: FrameRate = .fps60, clips: [Clip] = [], plays: [Play] = [],
                cameraView: CameraView = .allTwentyTwo) {
        self.id = id
        self.teamID = teamID
        self.title = title
        self.opponent = opponent
        self.date = date
        self.frameRate = frameRate
        self.clips = clips
        self.plays = plays
        self.cameraView = cameraView
    }

    /// Start of each clip on the combined timeline.
    public var clipStarts: [Double] {
        var starts: [Double] = []
        var t = 0.0
        for clip in clips {
            starts.append(t)
            t += clip.durationSeconds
        }
        return starts
    }

    /// Where one clip ends and the next begins. Plays never run across these.
    public var clipBoundaries: [Double] { Array(clipStarts.dropFirst()) }

    public var durationSeconds: Double { clips.reduce(0) { $0 + $1.durationSeconds } }

    /// Index of the clip showing at `time`.
    public func clipIndex(at time: Double) -> Int? {
        let starts = clipStarts
        for (i, start) in starts.enumerated().reversed() where time >= start {
            return time < start + clips[i].durationSeconds ? i : nil
        }
        return nil
    }

    /// Adds clips to the end of the timeline. With `onePlayPerClip`, each
    /// clip becomes a play covering the whole clip (start/stop per rep).
    public mutating func appendClips(_ newClips: [Clip], onePlayPerClip: Bool) {
        if clips.isEmpty, let first = newClips.first { frameRate = first.frameRate }
        for clip in newClips {
            let start = durationSeconds
            clips.append(clip)
            if onePlayPerClip {
                plays.append(Play(start: start, end: start + clip.durationSeconds))
            }
        }
    }

    /// Removes a clip, the plays that start inside it, and shifts later plays
    /// back. Returns the clip's video file name so the caller can delete it.
    @discardableResult
    public mutating func removeClip(id: UUID) -> String? {
        guard let i = clips.firstIndex(where: { $0.id == id }) else { return nil }
        let start = clipStarts[i]
        let length = clips[i].durationSeconds
        let end = start + length
        let name = clips[i].videoFileName
        plays.removeAll { $0.start >= start && $0.start < end }
        for j in plays.indices where plays[j].start >= end {
            plays[j].start -= length
            plays[j].end -= length
        }
        // A play that started earlier can't reach into the removed clip.
        for j in plays.indices where plays[j].end > start && plays[j].start < start {
            plays[j].end = start
        }
        clips.remove(at: i)
        return name
    }

    // Older libraries (schema 1) stored one video per game directly.
    private enum LegacyKeys: String, CodingKey {
        case videoFileName, durationSeconds
    }

    private enum CodingKeys: String, CodingKey {
        case id, teamID, title, opponent, date, frameRate, clips, plays, cameraView
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        teamID = try c.decode(UUID.self, forKey: .teamID)
        title = try c.decode(String.self, forKey: .title)
        opponent = try c.decodeIfPresent(String.self, forKey: .opponent) ?? ""
        date = try c.decode(Date.self, forKey: .date)
        frameRate = try c.decode(FrameRate.self, forKey: .frameRate)
        plays = try c.decodeIfPresent([Play].self, forKey: .plays) ?? []
        cameraView = try c.decodeIfPresent(CameraView.self, forKey: .cameraView) ?? .allTwentyTwo
        if let clips = try c.decodeIfPresent([Clip].self, forKey: .clips) {
            self.clips = clips
        } else {
            let legacy = try decoder.container(keyedBy: LegacyKeys.self)
            let name = try legacy.decode(String.self, forKey: .videoFileName)
            let seconds = try legacy.decode(Double.self, forKey: .durationSeconds)
            clips = [Clip(videoFileName: name, frameRate: frameRate,
                          frameCount: frameRate.frame(at: seconds), originalName: name)]
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(teamID, forKey: .teamID)
        try c.encode(title, forKey: .title)
        try c.encode(opponent, forKey: .opponent)
        try c.encode(date, forKey: .date)
        try c.encode(frameRate, forKey: .frameRate)
        try c.encode(clips, forKey: .clips)
        try c.encode(plays, forKey: .plays)
        try c.encode(cameraView, forKey: .cameraView)
    }
}

/// Everything the app stores locally. Team logins and sync are a later step;
/// see README "Later: team logins".
public struct Library: Codable, Sendable, Equatable {
    /// 2: games hold a list of clips (was one video per game).
    public static let currentSchema = 2
    public var schemaVersion: Int
    public var teams: [Team]
    public var games: [Game]

    public init(teams: [Team] = [], games: [Game] = []) {
        self.schemaVersion = Library.currentSchema
        self.teams = teams
        self.games = games
    }
}
