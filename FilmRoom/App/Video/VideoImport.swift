import AVFoundation
import CoreTransferable
import UniformTypeIdentifiers
import FilmRoomKit

/// A movie picked from Photos. The system hands us a temporary file that is
/// deleted after the closure returns, so we copy it to our own temp location;
/// AppModel then moves it into the Film folder.
/// Pattern from Apple's "Bringing Photos picker to your SwiftUI app".
struct PickedMovie: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(movie.url)
        } importing: { received in
            let ext = received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension
            let destination = FileManager.default.temporaryDirectory
                .appendingPathComponent(UUID().uuidString)
                .appendingPathExtension(ext)
            try FileManager.default.copyItem(at: received.file, to: destination)
            return Self(url: destination)
        }
    }
}

/// Reads duration and frame rate from a video file. Works for any team's
/// film, not only 60fps drone footage.
enum VideoProbe {
    struct Info {
        var duration: Double
        var frameRate: FrameRate
    }

    static func probe(_ url: URL) async throws -> Info {
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration)
        var frameRate = FrameRate.fps30
        if let track = try await asset.loadTracks(withMediaType: .video).first {
            let nominal = try await track.load(.nominalFrameRate)
            if nominal > 0 { frameRate = FrameRate(nominalFPS: Double(nominal)) }
        }
        return Info(duration: duration.seconds.isFinite ? duration.seconds : 0, frameRate: frameRate)
    }
}
