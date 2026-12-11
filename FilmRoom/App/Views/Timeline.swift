import SwiftUI
import FilmRoomKit

/// Whole-film timeline: every play drawn as a block, the current play
/// highlighted, and a playhead. Tap or drag anywhere to jump there.
struct FilmTimeline: View {
    let playback: PlaybackController
    let plays: [Play]
    let duration: Double

    var body: some View {
        GeometryReader { geo in
            let width = max(geo.size.width, 1)
            let total = max(duration, 0.01)
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 4).fill(Color.secondary.opacity(0.2))
                ForEach(Array(plays.enumerated()), id: \.element.id) { index, play in
                    let x = width * play.start / total
                    let w = max(width * play.duration / total - 1, 2)
                    RoundedRectangle(cornerRadius: 2)
                        .fill(color(for: play, current: index == playback.currentPlayIndex))
                        .frame(width: w)
                        .offset(x: x)
                }
                Rectangle()
                    .fill(Color.primary)
                    .frame(width: 2)
                    .offset(x: min(width * playback.currentSeconds / total, width - 2))
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        playback.seek(to: Double(min(max(value.location.x / width, 0), 1)) * total)
                    }
            )
        }
        .frame(height: 22)
        .accessibilityElement()
        .accessibilityLabel("Film timeline")
        .accessibilityValue(playback.currentPlayIndex.map { "Play \($0 + 1)" } ?? "Between plays")
    }

    private func color(for play: Play, current: Bool) -> Color {
        if current { return .accentColor }
        switch play.unit {
        case .offense: return .green.opacity(0.6)
        case .defense: return .blue.opacity(0.6)
        case .kicking: return .orange.opacity(0.6)
        case nil: return play.tags.isEmpty ? .gray.opacity(0.6) : .teal.opacity(0.7)
        }
    }
}

/// Fine scrub bar for one play. Unlike Slider, a tap jumps straight to the
/// tapped frame. The range is frozen while dragging so it does not jump when
/// the playhead crosses into the next play.
struct ScrubBar: View {
    let playback: PlaybackController
    let range: ClosedRange<Double>
    @State private var dragRange: ClosedRange<Double>?

    var body: some View {
        GeometryReader { geo in
            let width = max(geo.size.width, 1)
            let r = dragRange ?? range
            let span = max(r.upperBound - r.lowerBound, 0.001)
            let fraction = min(max((playback.currentSeconds - r.lowerBound) / span, 0), 1)
            ZStack(alignment: .leading) {
                Capsule().fill(Color.secondary.opacity(0.25)).frame(height: 6)
                Capsule().fill(Color.accentColor).frame(width: width * fraction, height: 6)
                Circle()
                    .fill(Color.white)
                    .shadow(radius: 1)
                    .frame(width: 22, height: 22)
                    .offset(x: width * fraction - 11)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if dragRange == nil { dragRange = range }
                        let frozen = dragRange ?? range
                        let f = min(max(value.location.x / width, 0), 1)
                        playback.seek(to: frozen.lowerBound + Double(f) * (frozen.upperBound - frozen.lowerBound))
                    }
                    .onEnded { _ in dragRange = nil }
            )
        }
        .frame(height: 30)
    }
}
