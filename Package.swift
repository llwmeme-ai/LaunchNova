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
        // 固定官方发行包及其校验值，避免引入不同版本的签名工具。
        .binaryTarget(
            name: "Sparkle",
            url: "https://github.com/sparkle-project/Sparkle/releases/download/2.11.1/Sparkle-for-Swift-Package-Manager.zip",
            checksum: "a2117a9371eae8058cee212525e16c0613b553ab068e66e70642e3b0a3ef9628"
        ),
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
            dependencies: ["LaunchNovaCore", "Sparkle"],
            path: "Sources/LaunchNova",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ],
            linkerSettings: [
                .linkedLibrary("sqlite3"),
                .linkedFramework("Carbon"),
                .unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])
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
