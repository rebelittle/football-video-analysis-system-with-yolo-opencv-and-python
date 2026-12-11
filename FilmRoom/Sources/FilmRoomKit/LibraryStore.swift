import Foundation

/// Local JSON storage for the whole library (teams, rosters, games, plays,
/// tags). One small file; video files live next to it in `Film/`.
///
/// JSON was picked over SwiftData for v1 so the same code is testable on
/// Linux and the file is easy to back up or hand to a future sync backend.
public final class LibraryStore: Sendable {
    public let directory: URL
    public var libraryURL: URL { directory.appendingPathComponent("library.json") }
    public var filmDirectory: URL { directory.appendingPathComponent("Film", isDirectory: true) }

    public init(directory: URL) throws {
        self.directory = directory
        try FileManager.default.createDirectory(at: filmDirectory, withIntermediateDirectories: true)
    }

    public func load() throws -> Library {
        guard FileManager.default.fileExists(atPath: libraryURL.path) else { return Library() }
        let data = try Data(contentsOf: libraryURL)
        var library = try Self.makeDecoder().decode(Library.self, from: data)
        // Older files are converted while decoding (see Game.init(from:)),
        // so they are saved back in the current format.
        library.schemaVersion = Library.currentSchema
        return library
    }

    /// Atomic write, so a crash mid-save never leaves a half-written file.
    public func save(_ library: Library) throws {
        let data = try Self.makeEncoder().encode(library)
        try data.write(to: libraryURL, options: .atomic)
    }

    public func videoURL(for clip: Clip) -> URL {
        filmDirectory.appendingPathComponent(clip.videoFileName)
    }

    /// Puts a picked video into the Film folder under a unique name and
    /// returns that name. `move` is for temp copies we already own (Photos
    /// import); files picked from the Files app are copied.
    public func importVideo(from source: URL, move: Bool = false) throws -> String {
        let ext = source.pathExtension.isEmpty ? "mov" : source.pathExtension
        let name = "\(UUID().uuidString).\(ext)"
        let destination = filmDirectory.appendingPathComponent(name)
        if move {
            try FileManager.default.moveItem(at: source, to: destination)
        } else {
            try FileManager.default.copyItem(at: source, to: destination)
        }
        return name
    }

    public func deleteVideo(named name: String) throws {
        let url = filmDirectory.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
    }

    static func makeEncoder() -> JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }

    static func makeDecoder() -> JSONDecoder {
        let d = JSONDecoder()
        return d
    }
}
