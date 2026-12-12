import SwiftUI
import FilmRoomKit

extension LabColor {
    var swiftUIColor: Color {
        let c = rgb
        return Color(red: c.red, green: c.green, blue: c.blue)
    }
}

extension PlayerTrack {
    /// Box and label color: the saved kit's, else the color group's.
    func displayColor(team: Team, tracking: PlayTracking) -> Color {
        if let kitID, let kit = team.kits.first(where: { $0.id == kitID }) { return kit.color.swiftUIColor }
        if let group, tracking.groupColors.indices.contains(group) { return tracking.groupColors[group].swiftUIColor }
        return .gray
    }
}

/// Player boxes and jersey numbers drawn over the video, following the
/// playhead. Tapping a box reports its track.
struct TrackOverlay: View {
    let tracking: PlayTracking
    let game: Game
    let team: Team
    let preferredSide: PlayerSide?
    let playback: PlaybackController
    /// Roster players picked in the tag panel, drawn thicker.
    let highlighted: Set<UUID>
    let onTapTrack: (Int) -> Void

    var body: some View {
        GeometryReader { geo in
            let rect = videoRect(in: geo.size)
            let frame = tracking.frame(atTimelineSeconds: playback.currentSeconds, in: game)
            Canvas { ctx, _ in
                guard let frame else { return }
                for entry in tracking.visibleBoxes(atFrame: frame) {
                    let b = entry.box
                    let r = CGRect(x: rect.minX + b.x * rect.width, y: rect.minY + b.y * rect.height,
                                   width: b.width * rect.width, height: b.height * rect.height)
                    let color = entry.track.displayColor(team: team, tracking: tracking)
                    let player = tracking.player(for: entry.track, in: team, preferredSide: preferredSide)
                    let picked = player.map { highlighted.contains($0.id) } ?? false
                    ctx.stroke(Path(roundedRect: r, cornerRadius: 3), with: .color(picked ? .yellow : color),
                               lineWidth: picked ? 3 : 1.5)
                    let label = ctx.resolve(Text(entry.track.number.map { "\($0)" } ?? "?")
                        .font(.caption2.bold().monospacedDigit())
                        .foregroundStyle(.white))
                    let size = label.measure(in: CGSize(width: 60, height: 30))
                    let tag = CGRect(x: r.midX - size.width / 2 - 3, y: r.minY - size.height - 3,
                                     width: size.width + 6, height: size.height + 2)
                    ctx.fill(Path(roundedRect: tag, cornerRadius: 3),
                             with: .color(entry.track.number == nil ? .black.opacity(0.55) : color.opacity(0.85)))
                    ctx.draw(label, in: tag.insetBy(dx: 3, dy: 1))
                }
            }
            .contentShape(Rectangle())
            .onTapGesture(count: 1, coordinateSpace: .local) { location in
                guard let frame, rect.width > 0, rect.height > 0 else { return }
                let x = (location.x - rect.minX) / rect.width
                let y = (location.y - rect.minY) / rect.height
                if let id = tracking.trackID(atX: x, y: y, frame: frame) { onTapTrack(id) }
            }
        }
        .accessibilityHidden(true)
    }

    /// Where the video sits inside the view (aspect fit).
    private func videoRect(in size: CGSize) -> CGRect {
        let w = Double(max(tracking.imageWidth, 1)), h = Double(max(tracking.imageHeight, 1))
        let scale = min(size.width / w, size.height / h)
        let fitted = CGSize(width: w * scale, height: h * scale)
        return CGRect(x: (size.width - fitted.width) / 2, y: (size.height - fitted.height) / 2,
                      width: fitted.width, height: fitted.height)
    }
}
