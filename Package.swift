// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "n4-touchstudio",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "StudioCore", swiftSettings: [.unsafeFlags(["-Ounchecked"], .when(configuration: .release))]),
        .executableTarget(name: "n4-touchstudio", dependencies: ["StudioCore"]),
        .executableTarget(name: "watch-judge", dependencies: ["StudioCore"]),
        .testTarget(name: "StudioCoreTests", dependencies: ["StudioCore"]),
    ]
)
