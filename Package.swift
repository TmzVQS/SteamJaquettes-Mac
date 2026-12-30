// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "SteamJaquettes",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "SteamJaquettes",
            path: "Sources/SteamJaquettes",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        // Tests/run-unit.sh (ou `swift test`).
        .testTarget(
            name: "SteamJaquettesTests",
            dependencies: ["SteamJaquettes"],
            path: "Tests/SteamJaquettesTests",
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
