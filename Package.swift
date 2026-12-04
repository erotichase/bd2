// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "BD2Launcher",
    platforms: [.macOS(.v13)],
    products: [.executable(name: "BD2Launcher", targets: ["BD2Launcher"])],
    targets: [
        .systemLibrary(name: "CArchive"),
        .target(name: "BD2Core", dependencies: ["CArchive"]),
        .executableTarget(name: "BD2BuildSource", dependencies: ["BD2Core"]),
        .executableTarget(name: "BD2Launcher", dependencies: ["BD2Core"]),
        .executableTarget(name: "BD2Checks", dependencies: ["BD2Core"], path: "Tests/BD2CoreTests")
    ]
)
