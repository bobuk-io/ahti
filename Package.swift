// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Ahti",
    platforms: [.macOS(.v14)],
    dependencies: [.package(url: "https://github.com/bobuk-io/BobukKit.git", branch: "main")],
    targets: [
        // Pure logic: rules, the disk walk, what is inside a folder, removal, Jev, what the agent is told and what is taken from its answer. No AppKit.
        .target(name: "AhtiCore", dependencies: [.product(name: "BobukCore", package: "BobukKit")]),
        .executableTarget(name: "Ahti", dependencies: ["AhtiCore", .product(name: "BobukCore", package: "BobukKit"),
                                                  .product(name: "BobukSystem", package: "BobukKit"), .product(name: "BobukUI", package: "BobukKit")]),
        .testTarget(name: "AhtiTests", dependencies: ["AhtiCore", "Ahti", .product(name: "BobukTestSupport", package: "BobukKit")]),
    ]
)
