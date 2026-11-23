// swift-tools-version:5.7

import PackageDescription

let deps: [(String, String)] = [
    ("CinemaCore", "../CinemaCore"),
    ("TGUIKit", "../TGUIKit"),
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
    dependencies: [
        .package(name: "SSignalKit", path: "../../submodules/telegram-ios/submodules/SSignalKit"),
        .package(name: "TelegramCore", path: "../../submodules/telegram-ios/submodules/TelegramCore"),
        .package(name: "Postbox", path: "../../submodules/telegram-ios/submodules/Postbox"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "CinemaUI",
            dependencies: [
                .product(name: "SwiftSignalKit", package: "SSignalKit", condition: nil),
                .product(name: "TelegramCore", package: "TelegramCore", condition: nil),
                .product(name: "Postbox", package: "Postbox", condition: nil),
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/CinemaUI"
        ),
    ]
)
