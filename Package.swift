// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "MiniStats",
    platforms: [
        .macOS(.v13)
    ],
    targets: [
        .executableTarget(
            name: "MiniStats",
            path: "Sources/MiniStats"
        ),
        .testTarget(
            name: "MiniStatsTests",
            dependencies: ["MiniStats"],
            path: "Tests/MiniStatsTests"
        )
    ]
)
