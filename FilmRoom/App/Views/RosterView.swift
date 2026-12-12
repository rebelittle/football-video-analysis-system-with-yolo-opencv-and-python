import SwiftUI
import FilmRoomKit

struct RosterView: View {
    @Environment(AppModel.self) private var model
    let teamID: UUID
    @State private var showQuickAdd = false

    var body: some View {
        let team = model.team(teamID)
        List {
            ForEach(PlayerSide.allCases, id: \.self) { side in
                let players = (team?.players ?? []).filter { $0.side == side }.sorted { $0.number < $1.number }
                if !players.isEmpty {
                    Section(title(side)) {
                        ForEach(players) { p in
                            PlayerRow(teamID: teamID, player: p)
                        }
                        .onDelete { offsets in
                            let ids = offsets.map { players[$0].id }
                            model.updateTeam(teamID) { $0.players.removeAll { ids.contains($0.id) } }
                        }
                    }
                }
            }
            if team?.players.isEmpty ?? true {
                Text("No players yet. Tap Add players and paste a roster.").foregroundStyle(.secondary)
            }
        }
        .toolbar {
            Button("Add players", systemImage: "person.badge.plus") { showQuickAdd = true }
        }
        .sheet(isPresented: $showQuickAdd) { QuickAddSheet(teamID: teamID) }
    }

    private func title(_ side: PlayerSide) -> String {
        switch side {
        case .offense: "Offense"
        case .defense: "Defense"
        case .specialTeams: "Special teams"
        case .both: "Both ways"
        }
    }
}

private struct PlayerRow: View {
    @Environment(AppModel.self) private var model
    let teamID: UUID
    let player: Player

    var body: some View {
        HStack {
            Text("#\(player.number)").font(.headline.monospacedDigit()).frame(width: 50, alignment: .leading)
            TextField("Name", text: bind(\.name))
            TextField("Pos", text: bind(\.position)).frame(width: 60)
            Picker("Side", selection: bind(\.side)) {
                Text("O").tag(PlayerSide.offense)
                Text("D").tag(PlayerSide.defense)
                Text("ST").tag(PlayerSide.specialTeams)
                Text("Both").tag(PlayerSide.both)
            }
            .labelsHidden()
            .frame(width: 90)
        }
    }

    private func bind<T>(_ keyPath: WritableKeyPath<Player, T>) -> Binding<T> {
        Binding(get: { player[keyPath: keyPath] },
                set: { value in
                    model.updateTeam(teamID) { team in
                        if let i = team.players.firstIndex(where: { $0.id == player.id }) {
                            team.players[i][keyPath: keyPath] = value
                        }
                    }
                })
    }
}

/// Paste a roster: "22 John Smith LB" per line, or just "1 4 22 55".
private struct QuickAddSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let teamID: UUID
    @State private var text = ""
    @State private var side: PlayerSide = .defense

    var body: some View {
        let parsed = RosterParser.parse(text, side: side)
        NavigationStack {
            Form {
                Picker("Side", selection: $side) {
                    ForEach(PlayerSide.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                }
                Section {
                    TextEditor(text: $text).frame(minHeight: 200).font(.body.monospaced())
                } footer: {
                    Text("One per line: number, name, position (e.g. 22 John Smith LB). Or just numbers: 1 4 22 55.")
                }
                Text("\(parsed.count) players found")
            }
            .navigationTitle("Add players")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        model.updateTeam(teamID) { $0.players += parsed }
                        dismiss()
                    }
                    .disabled(parsed.isEmpty)
                }
            }
        }
    }
}
