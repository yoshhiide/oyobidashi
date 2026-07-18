// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Oyobidashi",
    platforms: [
        .macOS(.v14)
    ],
    targets: [
        .target(
            name: "OyobidashiCore"),
        .executableTarget(
            name: "Oyobidashi",
            dependencies: ["OyobidashiCore"]),
    ]
)
