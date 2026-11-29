// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Mirror",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "Mirror", path: "Sources")
    ]
)
