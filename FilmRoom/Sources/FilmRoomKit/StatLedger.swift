import Foundation

/// Per-player defensive totals.
///
/// Scoring follows the NCAA Football Statisticians' Manual, Basic
/// Interpretations No. 18:
///   Solo tackles + assisted tackles = Total tackles
///   Solo TFL + 1/2 assisted TFL     = Total tackles for loss
///   Solo sacks + 1/2 assisted sacks = Total sacks
/// and Section 3 Art. 10 A.R. 5, where a sack also credits a tackle
/// (and a sack is a tackle for loss by definition).
/// Source: https://s3.amazonaws.com/fs.ncaa.org/Docs/stats/Stats_Manuals/Football.pdf
public struct StatLine: Codable, Hashable, Sendable {
    public var soloTackles = 0
    public var assistedTackles = 0
    public var soloTFL = 0
    public var assistedTFL = 0
    public var soloSacks = 0
    public var assistedSacks = 0
    public var passBreakups = 0
    public var interceptions = 0
    public var forcedFumbles = 0
    public var fumbleRecoveries = 0

    public init() {}

    public var totalTackles: Int { soloTackles + assistedTackles }
    public var totalTFL: Double { Double(soloTFL) + Double(assistedTFL) / 2 }
    /// Half-sacks show up here as .5.
    public var totalSacks: Double { Double(soloSacks) + Double(assistedSacks) / 2 }
    /// Hudl/NCAA "passes defended" style total.
    public var passesDefended: Int { passBreakups + interceptions }

    public var isEmpty: Bool { self == StatLine() }
}

public enum TagProblem: Equatable, Sendable {
    case noPlayers
    case tooManyPlayers(StatKind)
    case duplicatePlayer
}

public enum StatLedger {

    /// Checks a tag before saving it.
    public static func validate(_ tag: StatTag) -> TagProblem? {
        if tag.playerIDs.isEmpty { return .noPlayers }
        if Set(tag.playerIDs).count != tag.playerIDs.count { return .duplicatePlayer }
        if tag.kind.isSinglePlayerOnly && tag.playerIDs.count > 1 { return .tooManyPlayers(tag.kind) }
        return nil
    }

    /// Totals for every player who appears in the plays' tags.
    public static func totals(for plays: [Play]) -> [UUID: StatLine] {
        var lines: [UUID: StatLine] = [:]
        for play in plays {
            // A sack already credits a tackle and a TFL, so if the coach also
            // tapped Tackle/TFL for the same player on the same play, don't
            // count it twice.
            let sackers = Set(play.tags.filter { $0.kind == .sack }.flatMap(\.playerIDs))
            // Likewise a TFL already credits a tackle.
            let tflers = Set(play.tags.filter { $0.kind == .tackleForLoss }.flatMap(\.playerIDs))
            for tag in play.tags where validate(tag) == nil {
                let assisted = tag.isAssisted
                for id in tag.playerIDs {
                    var line = lines[id, default: StatLine()]
                    switch tag.kind {
                    case .sack:
                        if assisted {
                            line.assistedSacks += 1; line.assistedTackles += 1; line.assistedTFL += 1
                        } else {
                            line.soloSacks += 1; line.soloTackles += 1; line.soloTFL += 1
                        }
                    case .tackle:
                        if !sackers.contains(id) && !tflers.contains(id) {
                            if assisted { line.assistedTackles += 1 } else { line.soloTackles += 1 }
                        }
                    case .tackleForLoss:
                        if !sackers.contains(id) {
                            // A TFL is also a tackle.
                            if assisted {
                                line.assistedTFL += 1; line.assistedTackles += 1
                            } else {
                                line.soloTFL += 1; line.soloTackles += 1
                            }
                        }
                    case .passBreakup: line.passBreakups += 1
                    case .interception: line.interceptions += 1
                    case .forcedFumble: line.forcedFumbles += 1
                    case .fumbleRecovery: line.fumbleRecoveries += 1
                    }
                    lines[id] = line
                }
            }
        }
        return lines
    }

    /// Totals across several games (season view).
    public static func totals(for games: [Game]) -> [UUID: StatLine] {
        totals(for: games.flatMap(\.plays))
    }
}
