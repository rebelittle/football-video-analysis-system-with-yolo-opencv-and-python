import Foundation

/// CSV export of defensive stats, one row per player, sorted by jersey number.
/// Opens in Numbers, Excel or Google Sheets.
public enum StatsExport {
    public static let header = ["No", "Name", "Pos", "Solo", "Ast", "Tot", "TFL", "Sacks", "PBU", "INT", "PD", "FF", "FR"]

    public static func csv(team: Team, totals: [UUID: StatLine], includeEmpty: Bool = false) -> String {
        var rows = [header.joined(separator: ",")]
        for p in team.players.sorted(by: { $0.number < $1.number }) {
            let line = totals[p.id] ?? StatLine()
            if line.isEmpty && !includeEmpty { continue }
            let fields: [String] = [
                String(p.number), escape(p.name), escape(p.position),
                String(line.soloTackles), String(line.assistedTackles), String(line.totalTackles),
                format(line.totalTFL), format(line.totalSacks),
                String(line.passBreakups), String(line.interceptions), String(line.passesDefended),
                String(line.forcedFumbles), String(line.fumbleRecoveries),
            ]
            rows.append(fields.joined(separator: ","))
        }
        return rows.joined(separator: "\n") + "\n"
    }

    /// 1.0 -> "1", 1.5 -> "1.5"
    public static func format(_ value: Double) -> String {
        value == value.rounded() ? String(Int(value)) : String(format: "%.1f", value)
    }

    static func escape(_ s: String) -> String {
        guard s.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" }) else { return s }
        return "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}

public enum RosterParser {
    /// Quick roster entry: one player per line, "22 Smith LB" or "22, Smith, LB",
    /// or just numbers separated by commas/spaces ("1 4 22 55").
    public static func parse(_ text: String, side: PlayerSide = .defense) -> [Player] {
        let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        // Single line of only numbers.
        if lines.count == 1 {
            let tokens = lines[0].split(whereSeparator: { $0 == "," || $0 == " " })
            let numbers = tokens.compactMap { Int($0) }
            if numbers.count == tokens.count, numbers.count > 1 {
                return numbers.map { Player(number: $0, side: side) }
            }
        }
        return lines.compactMap { line in
            let parts = line.split(whereSeparator: { $0 == "," || $0 == " " || $0 == "\t" }).map(String.init)
            guard let first = parts.first, let number = Int(first.trimmingCharacters(in: CharacterSet(charactersIn: "#"))) else { return nil }
            var rest = Array(parts.dropFirst())
            var position = ""
            // A trailing all-caps token of up to 4 letters is a position (LB, DE, FS, NICK).
            if let last = rest.last, last.count <= 4, last == last.uppercased(), last.contains(where: \.isLetter) {
                position = last
                rest.removeLast()
            }
            return Player(number: number, name: rest.joined(separator: " "), position: position, side: side)
        }
    }
}
