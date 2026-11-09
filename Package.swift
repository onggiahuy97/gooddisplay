// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "MonitorToggle",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(name: "MonitorToggle", path: "Sources/MonitorToggle")
    ]
)
