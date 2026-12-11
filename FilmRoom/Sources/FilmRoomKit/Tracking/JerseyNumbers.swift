import Foundation

/// One attempt to read a jersey number on one frame.
public struct JerseyReading: Codable, Hashable, Sendable {
    public var number: Int
    /// The reader's confidence, 0...1.
    public var confidence: Double
    /// Index of the analysed frame (see PlayTracking.frameTime).
    public var frame: Int

    public init(number: Int, confidence: Double, frame: Int) {
        self.number = number
        self.confidence = confidence
        self.frame = frame
    }
}

/// Turns raw OCR text into a jersey number, or nothing. Football numbers
/// are 0 to 99 (NCAA allows 0 and 00; 00 is read as 0 here).
public enum JerseyTextParser {
    /// Letters OCR commonly returns for digits on a jersey.
    static let lookalikes: [Character: Character] = [
        "O": "0", "o": "0", "D": "0", "Q": "0",
        "I": "1", "l": "1", "|": "1", "i": "1", "L": "1",
        "Z": "2", "z": "2",
        "S": "5", "s": "5",
        "G": "6", "b": "6",
        "T": "7",
        "B": "8",
        "g": "9", "q": "9",
    ]

    /// "23", "#23", "2 3" and "Z3" give 23. Text that is not one or two
    /// digits once spaces and look-alikes are handled gives nil, so a
    /// sponsor logo or a name bar never becomes a number.
    public static func number(from text: String) -> Int? {
        var digits = ""
        var sawRealDigit = false
        for ch in text where !ch.isWhitespace && ch != "#" && ch != "-" && ch != "." {
            if ch.isASCII && ch.isNumber {
                digits.append(ch)
                sawRealDigit = true
            } else if let d = lookalikes[ch] {
                digits.append(d)
            } else {
                return nil
            }
        }
        // Pure look-alike text ("OS", "IL") is far more likely to be letters.
        guard sawRealDigit, (1...2).contains(digits.count), let n = Int(digits) else { return nil }
        return n
    }
}

/// Adds up the readings for one track into a score per jersey number.
public enum JerseyVoting {
    /// Share of a one-digit reading given to two-digit numbers that contain
    /// that digit. From above, one digit of "23" is often hidden by an arm
    /// or the fold of the jersey, so a lone "3" is weak evidence for 23.
    public static let partialDigitWeight = 0.25

    /// `candidates` limits votes to numbers that exist (the roster for
    /// that jersey color); nil means any number 0...99 counts.
    public static func tally(_ readings: [JerseyReading], candidates: Set<Int>?) -> [Int: Double] {
        var scores: [Int: Double] = [:]
        for r in readings {
            let c = min(max(r.confidence, 0), 1)
            if candidates?.contains(r.number) ?? true { scores[r.number, default: 0] += c }
            if r.number < 10, let candidates {
                for n in candidates where n >= 10 && (n / 10 == r.number || n % 10 == r.number) {
                    scores[n, default: 0] += c * partialDigitWeight
                }
            }
        }
        return scores
    }
}

/// Picks one jersey number per track, without giving the same number to
/// two players of the same color who are on the field at the same time.
///
/// Greedy on evidence: the strongest (track, number) pair is fixed first,
/// then the next strongest that doesn't clash, and so on. A track whose
/// best number is weak or too close to its second best is left blank for
/// the coach rather than guessed.
public struct NumberAssigner: Sendable {
    public struct Candidate: Sendable {
        public var trackID: Int
        /// Tracks in different groups (jersey colors) may share a number.
        public var group: Int
        public var frames: ClosedRange<Int>
        public var tally: [Int: Double]
        /// A number the coach set by hand. Always kept.
        public var fixedNumber: Int?

        public init(trackID: Int, group: Int, frames: ClosedRange<Int>, tally: [Int: Double], fixedNumber: Int? = nil) {
            self.trackID = trackID
            self.group = group
            self.frames = frames
            self.tally = tally
            self.fixedNumber = fixedNumber
        }
    }

    public struct Choice: Hashable, Sendable {
        public var number: Int
        /// Share of the track's evidence behind this number, 0...1.
        public var confidence: Double
    }

    /// Total vote needed (about two clear reads).
    public var minimumScore: Double = 1.2
    /// The best number must beat the runner-up by this factor.
    public var minimumLead: Double = 1.5

    public init(minimumScore: Double = 1.2, minimumLead: Double = 1.5) {
        self.minimumScore = minimumScore
        self.minimumLead = minimumLead
    }

    public func assign(_ candidates: [Candidate]) -> [Int: Choice] {
        var result: [Int: Choice] = [:]
        var taken: [(group: Int, number: Int, frames: ClosedRange<Int>)] = []
        func clashes(_ c: Candidate, _ number: Int) -> Bool {
            taken.contains { $0.group == c.group && $0.number == number && $0.frames.overlaps(c.frames) }
        }
        for c in candidates {
            if let n = c.fixedNumber {
                result[c.trackID] = Choice(number: n, confidence: 1)
                taken.append((c.group, n, c.frames))
            }
        }
        var options: [(candidate: Candidate, number: Int, score: Double, total: Double)] = []
        for c in candidates where c.fixedNumber == nil {
            let ranked = c.tally.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            guard let best = ranked.first, best.value >= minimumScore else { continue }
            let runnerUp = ranked.dropFirst().first?.value ?? 0
            guard best.value >= runnerUp * minimumLead else { continue }
            let total = c.tally.values.reduce(0, +)
            // Every number above the bar is an option, so a track that loses
            // its best number to a stronger track can still take its next.
            for entry in ranked where entry.value >= minimumScore {
                options.append((c, entry.key, entry.value, total))
            }
        }
        options.sort { $0.score != $1.score ? $0.score > $1.score : $0.candidate.trackID < $1.candidate.trackID }
        for o in options where result[o.candidate.trackID] == nil {
            guard !clashes(o.candidate, o.number) else { continue }
            result[o.candidate.trackID] = Choice(number: o.number, confidence: o.total > 0 ? o.score / o.total : 0)
            taken.append((o.candidate.group, o.number, o.candidate.frames))
        }
        return result
    }
}
