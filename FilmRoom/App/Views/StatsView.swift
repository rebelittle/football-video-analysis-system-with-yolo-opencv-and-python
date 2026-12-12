import SwiftUI
import FilmRoomKit

/// Per-defender totals for one game or the whole season, with CSV export.
struct StatsView: View {
    @Environment(AppModel.self) private var model
    let teamID: UUID
    /// nil = all games for this team.
    @State private var gameID: UUID?

    var body: some View {
        let team = model.team(teamID)
        let games = model.library.games.filter { $0.teamID == teamID }
        let scoped = gameID.map { id in games.filter { $0.id == id } } ?? games
        let totals = StatLedger.totals(for: scoped)
        let rows = (team?.players ?? []).sorted { $0.number < $1.number }.filter { !(totals[$0.id]?.isEmpty ?? true) }

        VStack(alignment: .leading) {
            HStack {
                Picker("Games", selection: $gameID) {
                    Text("All games").tag(UUID?.none)
                    ForEach(games) { Text($0.title).tag(UUID?.some($0.id)) }
                }
                Spacer()
                if let team, let file = csvFile(team: team, totals: totals) {
                    ShareLink(item: file) { Label("Export CSV", systemImage: "square.and.arrow.up") }
                }
            }
            .padding(.horizontal)

            if rows.isEmpty {
                ContentUnavailableView("No stats yet", systemImage: "list.number",
                                       description: Text("Tag plays in the film room and totals show up here."))
            } else {
                ScrollView([.horizontal, .vertical]) {
                    Grid(alignment: .trailing, horizontalSpacing: 18, verticalSpacing: 8) {
                        GridRow {
                            ForEach(StatsExport.header, id: \.self) { Text($0).bold() }
                        }
                        Divider()
                        ForEach(rows) { p in
                            let l = totals[p.id] ?? StatLine()
                            GridRow {
                                Text("\(p.number)")
                                Text(p.name).gridColumnAlignment(.leading)
                                Text(p.position)
                                Text("\(l.soloTackles)")
                                Text("\(l.assistedTackles)")
                                Text("\(l.totalTackles)").bold()
                                Text(StatsExport.format(l.totalTFL))
                                Text(StatsExport.format(l.totalSacks))
                                Text("\(l.passBreakups)")
                                Text("\(l.interceptions)")
                                Text("\(l.passesDefended)")
                                Text("\(l.forcedFumbles)")
                                Text("\(l.fumbleRecoveries)")
                            }
                            .font(.body.monospacedDigit())
                        }
                    }
                    .padding()
                }
            }
        }
    }

    private func csvFile(team: Team, totals: [UUID: StatLine]) -> URL? {
        let safeName = team.name.replacingOccurrences(of: "/", with: "-")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(safeName) defense.csv")
        do {
            try StatsExport.csv(team: team, totals: totals).write(to: url, atomically: true, encoding: .utf8)
            return url
        } catch {
            return nil
        }
    }
}
