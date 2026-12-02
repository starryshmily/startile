// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Startile",
    platforms: [.macOS("26.0")],
    targets: [
        .executableTarget(name: "Startile", swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "StartileTests", dependencies: ["Startile"], swiftSettings: [.swiftLanguageMode(.v5)])
    ]
)
