// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "Castor",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "CastorCore",
            targets: ["CastorCore"]
        ),
        .executable(
            name: "Castor",
            targets: ["Castor"]
        )
    ],
    targets: [
        .target(
            name: "CastorCore",
            path: "Sources/CastorCore",
            linkerSettings: [
                .linkedLibrary("sqlite3"),
                .linkedFramework("Carbon"),
                .linkedFramework("AppKit"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("CoreServices")
            ]
        ),
        .executableTarget(
            name: "Castor",
            dependencies: ["CastorCore"],
            path: "Sources/Castor"
        ),
        .testTarget(
            name: "CastorCoreTests",
            dependencies: ["CastorCore"],
            path: "Tests/CastorCoreTests"
        )
    ]
)
