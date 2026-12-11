import AVFoundation
import Observation
import FilmRoomKit

/// Frame-accurate playback for film review.
///
/// - Seeks use zero tolerance so the frame shown is the frame asked for.
/// - Scrubbing uses the "chase" pattern: while one seek is running, only the
///   latest requested time is kept, so dragging never queues up stale seeks.
/// - Frame steps are exact seeks to frame N +/- k (FrameRate does the math),
///   which keeps the on-screen frame number and the video in agreement for
///   59.94 and 60fps files alike.
@MainActor
@Observable
final class PlaybackController {
    @ObservationIgnored let player = AVPlayer()
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var endObserver: NSObjectProtocol?
    @ObservationIgnored private var isSeeking = false
    @ObservationIgnored private var pendingSeek: Double?

    private(set) var currentSeconds: Double = 0
    private(set) var isPlaying = false
    private(set) var frameRate: FrameRate = .fps60
    private(set) var duration: Double = 0

    /// 0.25x / 0.5x for teaching, 1x, 2x to skip dead time.
    var playbackRate: Float = 1 {
        didSet { if isPlaying { player.rate = playbackRate } }
    }

    /// Instant-replay loop: when set, playback jumps back to the start of
    /// the range when it reaches the end.
    var loopRange: Range<Double>?

    /// Play boundaries, set by the film view. The controller works out which
    /// play is showing and only publishes a change when that play changes,
    /// so views that care about "which play" don't redraw 60 times a second.
    var playRanges: [Range<Double>] = [] {
        didSet { updatePlayIndex() }
    }
    private(set) var currentPlayIndex: Int?

    var currentFrame: Int { frameRate.frame(at: currentSeconds) }

    private func updatePlayIndex() {
        let index = playRanges.firstIndex { $0.contains(currentSeconds) }
        if index != currentPlayIndex { currentPlayIndex = index }
    }

    func load(url: URL, frameRate: FrameRate, duration: Double) {
        unload()
        self.frameRate = frameRate
        self.duration = duration
        let item = AVPlayerItem(url: url)
        player.replaceCurrentItem(with: item)
        player.actionAtItemEnd = .pause

        // Fire once per frame while playing so the timecode and the
        // "current play" highlight keep up at 60fps.
        let interval = CMTime(value: CMTimeValue(frameRate.frameDuration), timescale: frameRate.timescale)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            MainActor.assumeIsolated { self?.tick(time.seconds) }
        }
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.isPlaying = false }
        }
        currentSeconds = 0
    }

    func unload() {
        player.pause()
        isPlaying = false
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        timeObserver = nil
        endObserver = nil
        player.replaceCurrentItem(with: nil)
        currentPlayIndex = nil
    }

    private func tick(_ seconds: Double) {
        guard seconds.isFinite, !isSeeking else { return }
        if isPlaying, let loop = loopRange, seconds >= loop.upperBound {
            // Wrap before publishing the new time, so the UI never sees the
            // next play during an instant-replay loop.
            seek(to: loop.lowerBound)
            return
        }
        currentSeconds = seconds
        updatePlayIndex()
    }

    // MARK: Transport

    func togglePlay() { isPlaying ? pause() : play() }

    func play() {
        if let loop = loopRange, !loop.contains(currentSeconds) { seek(to: loop.lowerBound) }
        if currentSeconds >= duration - frameRate.secondsPerFrame { seek(to: 0) }
        player.rate = playbackRate
        isPlaying = true
    }

    func pause() {
        player.pause()
        isPlaying = false
    }

    /// Step by whole frames; pauses first, like Hudl's frame advance.
    func step(_ frames: Int) {
        pause()
        seek(to: frameRate.seconds(atFrame: currentFrame + frames))
    }

    func seek(to seconds: Double) {
        let last = max(duration - frameRate.secondsPerFrame, 0)
        let target = min(max(seconds, 0), last)
        currentSeconds = target
        updatePlayIndex()
        pendingSeek = target
        if !isSeeking { runPendingSeek() }
    }

    private func runPendingSeek() {
        guard let target = pendingSeek else { return }
        pendingSeek = nil
        isSeeking = true
        let frame = Int64(frameRate.frame(at: target))
        let time = CMTime(value: CMTimeValue(frame * frameRate.frameDuration), timescale: frameRate.timescale)
        player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.isSeeking = false
                self.runPendingSeek()
            }
        }
    }
}
