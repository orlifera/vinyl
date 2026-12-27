// swift-tools-version:5.9
// Built with SwiftPM + scripts/build-app.sh (assembles Vinyl.app). No XcodeGen needed.
import PackageDescription

let package = Package(
    name: "Vinyl",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "Vinyl", path: "Sources"),
        .testTarget(name: "VinylTests", dependencies: ["Vinyl"], path: "Tests/VinylTests"),
    ]
)
