// swift-tools-version:6.2
import PackageDescription

let package = Package(
    name: "StocksMonitor",
    platforms: [.macOS(.v26)],
    targets: [
        .executableTarget(
            name: "StocksMonitor",
            path: "Sources/StocksMonitor",
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
