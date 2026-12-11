// swift-tools-version:5.7

import PackageDescription

let deps: [(String, String)] = [
    ("CinemaCore", "../CinemaCore"),
    ("SharedCore", "../SharedCore"),
    ("TelegramContext", "../TelegramContext"),
    ("TelegramTheme", "../TelegramTheme"),
    ("TelegramMedia", "../TelegramMedia"),
]

let package = Package(
    name: "CinemaUI",
    platforms: [.macOS(.v12)],
    products: [
        .library(name: "CinemaUI", targets: ["CinemaUI"]),
    ],
    dependencies: deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "CinemaUI",
            dependencies: deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/CinemaUI"
        ),
    ]
)
