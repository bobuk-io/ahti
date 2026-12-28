// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Ahti",
    defaultLocalization: "en",
    platforms: [.macOS(.v14)],
    dependencies: [.package(url: "https://github.com/bobuk-io/BobukKit.git", branch: "main")],
    targets: [
        // Pure logic: rules, the disk walk, what is inside a folder, removal, Jev, what the agent is told and what is taken from its answer. No AppKit.
        .target(name: "AhtiCore", dependencies: [.product(name: "BobukCore", package: "BobukKit")], resources: [.process("Resources")]),
        .executableTarget(name: "Ahti", dependencies: ["AhtiCore", .product(name: "BobukCore", package: "BobukKit"),
                                                  .product(name: "BobukSystem", package: "BobukKit"), .product(name: "BobukUI", package: "BobukKit")],
                          exclude: ["Resources"]),  // The words of Info.plist: Scripts/release/package.sh copies them into the app.
        .testTarget(name: "AhtiTests", dependencies: ["AhtiCore", "Ahti", .product(name: "BobukTestSupport", package: "BobukKit")]),
    ]
)
