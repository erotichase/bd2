// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "BD2Starter",
    platforms: [.macOS(.v13)],
    products: [.executable(name: "BD2Starter", targets: ["BD2Starter"])],
    targets: [
        .systemLibrary(name: "CArchive"),
        .target(name: "BD2Core", dependencies: ["CArchive"]),
        .executableTarget(name: "BD2BuildSource", dependencies: ["BD2Core"]),
        .executableTarget(name: "BD2Starter", dependencies: ["BD2Core"]),
        .executableTarget(name: "BD2Checks", dependencies: ["BD2Core"], path: "Tests/BD2CoreTests")
    ]
)
