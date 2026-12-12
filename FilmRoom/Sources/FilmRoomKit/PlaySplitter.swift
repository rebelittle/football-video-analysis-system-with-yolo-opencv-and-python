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

    /// "New play here": starts a play at `time`.
    /// - Inside a play: splits it there.
    /// - In a gap (after a play was ended early), before the first play, or
    ///   after the last: inserts a play that runs to the next play's start,
    ///   or to the end of the video.
    ///
    /// `clipBoundaries` are the times where one clip ends and the next
    /// starts; a new play never runs past the end of its clip.
    public static func markSnap(_ plays: inout [Play], at time: Double, duration: Double,
                                frameRate: FrameRate, clipBoundaries: [Double] = []) {
        let t = frameRate.snap(time)
        guard t >= 0, t < duration else { return }
        if index(of: t, in: plays) != nil {
            split(&plays, at: t, frameRate: frameRate)
            return
        }
        if plays.contains(where: { $0.start == t }) { return }
        let insertAt = plays.firstIndex { $0.start > t } ?? plays.count
        var end = insertAt < plays.count ? plays[insertAt].start : duration
        if let clipEnd = clipBoundaries.filter({ $0 > t }).min() { end = min(end, clipEnd) }
        plays.insert(Play(start: t, end: end), at: insertAt)
    }

    /// "End play here": ends the play showing at `time` at that frame, so
    /// replay loops skip the huddle. Returns false if `time` is not inside
    /// a play or is its first frame.
    @discardableResult
    public static func endPlay(_ plays: inout [Play], at time: Double, frameRate: FrameRate) -> Bool {
        let t = frameRate.snap(time)
        guard let i = index(of: t, in: plays), t > plays[i].start else { return false }
        plays[i].end = t
        return true
    }

    /// Deletes a play. If it directly followed the previous play in the same
    /// clip (no gap), the previous play takes over its time; otherwise the
    /// time becomes a gap.
    public static func delete(_ plays: inout [Play], index: Int, clipBoundaries: [Double] = []) {
        guard plays.indices.contains(index) else { return }
        let start = plays[index].start
        if index > 0, plays[index - 1].end == start, !clipBoundaries.contains(start) {
            plays[index - 1].end = plays[index].end
        }
        plays.remove(at: index)
    }

    /// Index of the play showing at `time`, if any.
    public static func index(of time: Double, in plays: [Play]) -> Int? {
        plays.firstIndex { time >= $0.start && time < $0.end }
    }
}
