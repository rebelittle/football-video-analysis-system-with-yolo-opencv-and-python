import AVFoundation
import CoreTransferable
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers
import FilmRoomKit

/// A movie picked from Photos. The system hands us a temporary file that is
/// deleted after the closure returns, so we copy it to our own temp location;
/// AppModel then moves it into the Film folder.
/// Pattern from Apple's "Bringing Photos picker to your SwiftUI app".
struct PickedMovie: Transferable {
    let url: URL
    var originalName: String = ""

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(movie.url)
        } importing: { received in
            let ext = received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension
            let destination = FileManager.default.temporaryDirectory
                .appendingPathComponent(UUID().uuidString)
                .appendingPathExtension(ext)
            try FileManager.default.copyItem(at: received.file, to: destination)
            return Self(url: destination, originalName: received.file.lastPathComponent)
        }
    }
}

/// A video on its way into the library: a temp copy we own (move it) or a
/// file picked in Files (copy it).
struct IncomingVideo: Sendable {
    var url: URL
    var move: Bool
    var originalName: String
}

/// Turns picker results into videos ready for AppModel.importClips.
enum IncomingVideoLoader {
    /// Photos (where DJI Fly saves downloaded clips). Keeps picker order.
    static func fromPhotos(_ items: [PhotosPickerItem]) async throws -> [IncomingVideo] {
        var videos: [IncomingVideo] = []
        for item in items {
            guard let movie = try await item.loadTransferable(type: PickedMovie.self) else {
                throw CocoaError(.fileReadUnknown)
            }
            videos.append(IncomingVideo(url: movie.url, move: true, originalName: movie.originalName))
        }
        return videos
    }

    /// Files (SD card reader, USB drive, AirDrop, another team's film).
    /// Each file is copied to temp while its security-scoped access is open.
    static func fromFiles(_ urls: [URL]) throws -> [IncomingVideo] {
        try urls.map { url in
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let temp = FileManager.default.temporaryDirectory
                .appendingPathComponent(UUID().uuidString)
                .appendingPathExtension(url.pathExtension.isEmpty ? "mov" : url.pathExtension)
            try FileManager.default.copyItem(at: url, to: temp)
            return IncomingVideo(url: temp, move: true, originalName: url.lastPathComponent)
        }
    }
}

/// Reads what the library needs from a video file: frame rate, whole
/// frame count of the video track, and the recording date if the file has
/// one. Works for any team's film, not only 60fps drone footage.
enum VideoProbe {
    struct Info {
        var frameRate: FrameRate
        var frameCount: Int
        var recordedAt: Date?
    }

    static func probe(_ url: URL) async throws -> Info {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw ProbeError.noVideo
        }
        let (nominal, range) = try await track.load(.nominalFrameRate, .timeRange)
        let frameRate = nominal > 0 ? FrameRate(nominalFPS: Double(nominal)) : .fps30
        let seconds = range.duration.seconds.isFinite ? range.duration.seconds : 0
        // Round down so the clip's frame span never runs past the track's
        // real end when clips are joined into one timeline.
        let frameCount = frameRate.frame(at: seconds)
        var recordedAt: Date?
        if let item = try await asset.load(.creationDate) {
            recordedAt = try? await item.load(.dateValue)
        }
        return Info(frameRate: frameRate, frameCount: frameCount, recordedAt: recordedAt)
    }

    enum ProbeError: LocalizedError {
        case noVideo
        var errorDescription: String? { "That file has no video track." }
    }
}
