// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "CreditMonitor",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "CreditMonitor", path: "Sources/CreditMonitor")
    ]
)
