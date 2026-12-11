import Foundation

/// Splitting one long video into plays.
///
/// v1 is manual and fast: while watching (or right after a rep at practice),
/// the coach taps "New play" at the snap. Each mark starts a play; the play
/// ends where the next one starts. Automatic snap detection is a later step
/// (see README "Later: auto play splitting").
public enum PlaySplitter {

    /// Builds plays from snap marks. Marks are snapped to frame starts,
    /// de-duplicated, clamped to the video, and plays shorter than
    /// `minimumPlaySeconds` are dropped (an accidental double tap).
    public static func plays(fromMarks marks: [Double], duration: Double,
                             frameRate: FrameRate, minimumPlaySeconds: Double = 1.0) -> [Play] {
        // Drop marks too close to the previous kept mark (double taps).
        var starts: [Double] = []
        for mark in normalizedMarks(marks, duration: duration, frameRate: frameRate) {
            if let last = starts.last, mark - last < minimumPlaySeconds { continue }
            starts.append(mark)
        }
        var plays: [Play] = []
        for (i, start) in starts.enumerated() {
            let end = i + 1 < starts.count ? starts[i + 1] : duration
            plays.append(Play(start: start, end: end))
        }
        // A tiny tail after the last mark belongs to the previous play.
        if plays.count > 1, let last = plays.last, last.duration < minimumPlaySeconds {
            plays.removeLast()
            plays[plays.count - 1].end = duration
        }
        return plays
    }

    static func normalizedMarks(_ marks: [Double], duration: Double, frameRate: FrameRate) -> [Double] {
        let snapped = marks
            .filter { $0 >= 0 && $0 < duration }
            .map { frameRate.snap($0) }
        return Array(Set(snapped)).sorted()
    }

    /// Splits the play containing `time` into two at that frame.
    /// Tags stay with the first half unless they were made after the split.
    /// Returns false if `time` is not strictly inside a play.
    @discardableResult
    public static func split(_ plays: inout [Play], at time: Double, frameRate: FrameRate) -> Bool {
        let t = frameRate.snap(time)
        guard let i = plays.firstIndex(where: { t > $0.start && t < $0.end }) else { return false }
        var first = plays[i]
        var second = Play(start: t, end: first.end, unit: first.unit)
        first.end = t
        second.tags = first.tags.filter { ($0.videoSeconds ?? -1) >= t }
        first.tags.removeAll { ($0.videoSeconds ?? -1) >= t }
        plays.replaceSubrange(i...i, with: [first, second])
        return true
    }

    /// Merges play `index` with the one after it. Metadata of the first wins;
    /// tags from both are kept.
    @discardableResult
    public static func mergeWithNext(_ plays: inout [Play], index: Int) -> Bool {
        guard index >= 0, index + 1 < plays.count else { return false }
        var merged = plays[index]
        let next = plays[index + 1]
        merged.end = next.end
        merged.tags += next.tags
        if merged.notes.isEmpty { merged.notes = next.notes }
        plays.replaceSubrange(index...(index + 1), with: [merged])
        return true
    }

    /// Adds a play starting at `time` when the video has no plays yet or the
    /// time is past the last play (live, between-reps use). Otherwise splits.
    public static func markSnap(_ plays: inout [Play], at time: Double, duration: Double, frameRate: FrameRate) {
        let t = frameRate.snap(time)
        if plays.isEmpty {
            plays.append(Play(start: t, end: duration))
        } else if t >= plays[plays.count - 1].end {
            plays.append(Play(start: t, end: duration))
        } else if t < plays[0].start {
            plays.insert(Play(start: t, end: plays[0].start), at: 0)
        } else {
            split(&plays, at: t, frameRate: frameRate)
        }
    }

    /// Index of the play showing at `time`, if any.
    public static func index(of time: Double, in plays: [Play]) -> Int? {
        plays.firstIndex { time >= $0.start && time < $0.end }
    }
}
