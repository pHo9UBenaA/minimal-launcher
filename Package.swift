// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MinimalLauncher",
    platforms: [.macOS("26.5")],
    targets: [
        .target(name: "LauncherCore"),
        .executableTarget(name: "LauncherApp", dependencies: ["LauncherCore"]),
        .testTarget(name: "LauncherCoreTests", dependencies: ["LauncherCore"]),
        .testTarget(name: "LauncherAppTests", dependencies: ["LauncherApp", "LauncherCore"]),
    ]
)
