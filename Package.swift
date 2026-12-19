// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "DemoBetter",
    platforms: [.macOS("26.0")],
    targets: [
        .executableTarget(
            name: "DemoBetter",
            path: "Sources/DemoBetter",
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
