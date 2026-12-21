// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ZeroType",
    platforms: [
        .macOS(.v14),
        .iOS(.v17)
    ],
    products: [
        .library(name: "ZeroTypeCore", targets: ["ZeroTypeCore"]),
        .executable(name: "ZeroType", targets: ["ZeroTypeApp"])
    ],
    targets: [
        .target(
            name: "ZeroTypeCore",
            path: "Sources/ZeroTypeCore"
        ),
        .executableTarget(
            name: "ZeroTypeApp",
            dependencies: ["ZeroTypeCore"],
            path: "Sources/ZeroTypeApp"
        ),
        .testTarget(
            name: "ZeroTypeCoreTests",
            dependencies: ["ZeroTypeCore"],
            path: "Tests/ZeroTypeCoreTests"
        )
    ]
)
