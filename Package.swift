// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Mudra",
    platforms: [.macOS("14.4")],
    targets: [
        .executableTarget(name: "Mudra", path: "Sources/Mudra")
    ]
)
