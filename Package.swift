// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "LaunchNova",
    platforms: [
        .macOS("26.0")
    ],
    products: [
        .library(
            name: "LaunchNovaCore",
            targets: ["LaunchNovaCore"]
        ),
        .executable(
            name: "LaunchNova",
            targets: ["LaunchNova"]
        )
    ],
    targets: [
        .target(
            name: "LaunchNovaCore",
            path: "Sources/LaunchNovaCore",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ],
            linkerSettings: [
                .linkedLibrary("sqlite3")
            ]
        ),
        .executableTarget(
            name: "LaunchNova",
            dependencies: ["LaunchNovaCore"],
            path: "Sources/LaunchNova",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ],
            linkerSettings: [
                .linkedLibrary("sqlite3"),
                .linkedFramework("Carbon")
            ]
        ),
        .testTarget(
            name: "LaunchNovaCoreTests",
            dependencies: ["LaunchNovaCore"],
            path: "Tests/LaunchNovaCoreTests",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .testTarget(
            name: "LaunchNovaTests",
            dependencies: ["LaunchNova", "LaunchNovaCore"],
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        )
    ]
)
