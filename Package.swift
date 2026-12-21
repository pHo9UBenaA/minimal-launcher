// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MacCommandPalette",
    platforms: [.macOS("26.5")],
    targets: [
        .target(name: "PaletteCore"),
        .executableTarget(name: "PaletteApp", dependencies: ["PaletteCore"]),
        .testTarget(name: "PaletteCoreTests", dependencies: ["PaletteCore"]),
        .testTarget(name: "PaletteAppTests", dependencies: ["PaletteApp", "PaletteCore"]),
    ]
)
