// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "QuotaBar",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "QuotaBarCore", targets: ["QuotaBarCore"]),
        .executable(name: "QuotaBarApp", targets: ["QuotaBarApp"]),
        .executable(name: "quotabar-cli", targets: ["QuotaBarCLI"])
    ],
    targets: [
        .target(
            name: "QuotaBarCore",
            path: "Sources/QuotaBarCore"
        ),
        .executableTarget(
            name: "QuotaBarApp",
            dependencies: ["QuotaBarCore"],
            path: "Sources/QuotaBarApp",
            resources: [
                .process("Resources")
            ]
        ),
        .executableTarget(
            name: "QuotaBarCLI",
            dependencies: ["QuotaBarCore"],
            path: "Sources/QuotaBarCLI"
        ),
        .testTarget(
            name: "QuotaBarCoreTests",
            dependencies: ["QuotaBarCore"],
            path: "Tests/QuotaBarCoreTests"
        )
    ]
)
