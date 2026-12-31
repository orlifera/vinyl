// swift-tools-version:5.9
// Built with SwiftPM + scripts/build-app.sh (assembles Vinyl.app). No XcodeGen needed.
import PackageDescription

let package = Package(
    name: "Vinyl",
    platforms: [.macOS(.v14)],
    targets: [
        // The app's logic: no windows, no drawing. The tests cover all of it.
        .target(name: "VinylCore", path: "Sources/Core"),
        .executableTarget(name: "Vinyl", dependencies: ["VinylCore"], path: "Sources", exclude: ["Core"]),
        .testTarget(name: "VinylTests", dependencies: ["Vinyl", "VinylCore"], path: "Tests/VinylTests"),
    ]
)
