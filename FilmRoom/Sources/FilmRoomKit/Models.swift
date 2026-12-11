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

    public init(id: UUID = UUID(), name: String, players: [Player] = []) {
        self.id = id
        self.name = name
        self.players = players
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

// MARK: - Game (one video file)

public struct Game: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var teamID: UUID
    public var title: String
    public var opponent: String
    public var date: Date
    /// File name inside the app's Film folder. Relative, so the library
    /// survives app reinstalls and container path changes.
    public var videoFileName: String
    public var frameRate: FrameRate
    public var durationSeconds: Double
    public var plays: [Play]

    public init(id: UUID = UUID(), teamID: UUID, title: String, opponent: String = "",
                date: Date = Date(), videoFileName: String, frameRate: FrameRate,
                durationSeconds: Double, plays: [Play] = []) {
        self.id = id
        self.teamID = teamID
        self.title = title
        self.opponent = opponent
        self.date = date
        self.videoFileName = videoFileName
        self.frameRate = frameRate
        self.durationSeconds = durationSeconds
        self.plays = plays
    }
}

/// Everything the app stores locally. Team logins and sync are a later step;
/// see README "Later: team logins".
public struct Library: Codable, Sendable, Equatable {
    public static let currentSchema = 1
    public var schemaVersion: Int
    public var teams: [Team]
    public var games: [Game]

    public init(teams: [Team] = [], games: [Game] = []) {
        self.schemaVersion = Library.currentSchema
        self.teams = teams
        self.games = games
    }
}
