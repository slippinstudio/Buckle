// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "BuckleCore",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "BuckleCore", targets: ["BuckleCore"]),
        .library(name: "BucklePermissionSupport", type: .static, targets: ["BucklePermissionSupport"]),
    ],
    dependencies: [
        .package(url: "https://github.com/slippinstudio/GrantKit.git", exact: "1.0.4"),
        .package(url: "https://github.com/slippinstudio/OnboardKit.git", exact: "1.0.5"),
    ],
    targets: [
        .target(name: "BuckleCore", path: "App/Core"),
        .target(
            name: "BucklePermissionSupport",
            dependencies: [
                .product(name: "GrantKit", package: "GrantKit"),
                .product(name: "OnboardKit", package: "OnboardKit"),
            ],
            path: "Support/PermissionGuidance"),
        .testTarget(name: "BuckleCoreTests", dependencies: ["BuckleCore"], path: "Tests/BuckleCoreTests"),
        .testTarget(
            name: "PermissionSupportTests", dependencies: ["BucklePermissionSupport"],
            path: "Tests/PermissionSupportTests"),
    ]
)
