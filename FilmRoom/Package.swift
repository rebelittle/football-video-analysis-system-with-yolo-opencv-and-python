// swift-tools-version:5.9
// FilmRoomKit: the platform-neutral core (models, frame math, play splitting,
// NCAA stat rules, JSON storage). Foundation only, so it also builds and tests
// on Linux. The SwiftUI app in App/ depends on it (see project.yml).
import PackageDescription

let package = Package(
    name: "FilmRoomKit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "FilmRoomKit", targets: ["FilmRoomKit"]),
    ],
    targets: [
        .target(name: "FilmRoomKit"),
        .testTarget(name: "FilmRoomKitTests", dependencies: ["FilmRoomKit"]),
    ]
)
