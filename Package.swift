// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "BD2Launcher",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "BD2Launcher", targets: ["BD2Launcher"]),
        .executable(name: "BD2Dashboard", targets: ["BD2Dashboard"])
    ],
    targets: [
        .systemLibrary(name: "CArchive"),
        .target(name: "BD2Core", dependencies: ["CArchive"]),
        .target(
            name: "BD2Account",
            dependencies: ["BD2Core"],
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
        .executableTarget(name: "BD2BuildSource", dependencies: ["BD2Core"]),
        .executableTarget(name: "BD2Launcher", dependencies: ["BD2Core", "BD2Account"]),
        .executableTarget(name: "BD2Dashboard", dependencies: ["BD2Core", "BD2Account"]),
        .executableTarget(name: "BD2Checks", dependencies: ["BD2Core", "BD2Account"], path: "Tests/BD2CoreTests")
    ]
)
