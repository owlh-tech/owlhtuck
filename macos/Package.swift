// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "OwlhTuc",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "StashCore", targets: ["StashCore"]),
        .executable(name: "OwlhTuc", targets: ["StashApp"]),
    ],
    targets: [
        // Ren logik: geometri, poser, stapel. Ingen AppKit. Testas på alla plattformar.
        .target(name: "StashCore"),
        // AppKit-skalet: Accessibility, pekare, hotkeys, taggar, meny-bar.
        .executableTarget(name: "StashApp", dependencies: ["StashCore"], resources: [.process("Resources")]),
        .testTarget(name: "StashCoreTests", dependencies: ["StashCore"]),
    ]
)
