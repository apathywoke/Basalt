// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Basalt",
    platforms: [.macOS(.v26)],
    dependencies: [
        // Обновления. Версию меняем только вручную: этот код заменяет саму программу.
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.11.1"),
    ],
    targets: [
        .target(name: "SteamLibrary"),
        .target(name: "WindowsEngine"),
        .executableTarget(name: "Basalt", dependencies: ["SteamLibrary", "WindowsEngine", .product(name: "Sparkle", package: "Sparkle")],
                          linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]),
        .executableTarget(name: "steamcheck", dependencies: ["SteamLibrary"]),
        .executableTarget(name: "enginecheck", dependencies: ["SteamLibrary", "WindowsEngine"]),
    ]
)
