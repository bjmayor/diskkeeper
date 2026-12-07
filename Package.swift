// swift-tools-version: 6.2
import PackageDescription

// Setapp 版：DISKKEEPER_SETAPP=1 时链接 Setapp Framework 并定义 SETAPP（见 ADR 0004、`make setapp`）。
// 用单独的 --scratch-path，和普通构建的缓存互不干扰。
let setapp = Context.environment["DISKKEEPER_SETAPP"] == "1"

let package = Package(
    name: "DiskKeeper",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "DiskKeeperCore", targets: ["DiskKeeperCore"]),
        .executable(name: "dk", targets: ["dk"]),
    ],
    dependencies: setapp
        ? [.package(url: "https://github.com/MacPaw/Setapp-framework.git", exact: "5.5.6")]
        : [],
    targets: [
        .target(name: "DiskKeeperCore"),
        .executableTarget(name: "dk", dependencies: ["DiskKeeperCore"]),
        .executableTarget(
            name: "DiskKeeper",
            dependencies: ["DiskKeeperCore"]
                + (setapp ? [.product(name: "Setapp", package: "Setapp-framework")] : []),
            swiftSettings: setapp ? [.define("SETAPP")] : []
        ),
        .testTarget(
            name: "DiskKeeperCoreTests",
            dependencies: ["DiskKeeperCore"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
