// swift-tools-version:5.7

import PackageDescription

let package = Package(
    name: "CinemaCore",
    platforms: [.macOS(.v12)],
    products: [
        .library(name: "CinemaCore", targets: ["CinemaCore"]),
    ],
    targets: [
        .target(
            name: "CinemaCore",
            path: "Sources/CinemaCore"
        ),
        .testTarget(
            name: "CinemaCoreTests",
            dependencies: ["CinemaCore"],
            path: "Tests/CinemaCoreTests"
        ),
    ]
)
