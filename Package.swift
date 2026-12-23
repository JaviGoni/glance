// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Glance",
    platforms: [.macOS(.v15)],
    targets: [
        .executableTarget(
            name: "Glance",
            path: "Sources/Glance",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        // `swift test`: parsers, forecasts and the log index against saved sample data.
        .testTarget(
            name: "GlanceTests",
            dependencies: ["Glance"],
            path: "Tests/GlanceTests",
            resources: [.copy("Fixtures")],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
    ]
)
