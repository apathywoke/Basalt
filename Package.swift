// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Basalt",
    platforms: [.macOS(.v26)],
    targets: [
        .target(name: "SteamLibrary"),
        .target(name: "WindowsEngine"),
        .executableTarget(name: "Basalt", dependencies: ["SteamLibrary", "WindowsEngine"]),
        .executableTarget(name: "steamcheck", dependencies: ["SteamLibrary"]),
        .executableTarget(name: "enginecheck", dependencies: ["SteamLibrary", "WindowsEngine"]),
    ]
)
