// swift-tools-version:6.2
import PackageDescription

let package = Package(
    name: "Launcher",
    platforms: [.macOS(.v26)],
    targets: [
        .target(name: "LauncherCore"),
        .target(name: "Dictation", swiftSettings: [.swiftLanguageMode(.v6)]),
        .executableTarget(name: "Launcher", dependencies: ["LauncherCore", "Dictation"]),
        .testTarget(name: "LauncherCoreTests", dependencies: ["LauncherCore"]),
    ],
    swiftLanguageModes: [.v5]
)
