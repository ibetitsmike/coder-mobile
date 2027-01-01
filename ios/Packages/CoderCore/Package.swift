// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "CoderCore",
    platforms: [.iOS(.v26), .macOS(.v26)],
    products: [
        .library(name: "CoderModels", targets: ["CoderModels"]),
        .library(name: "CoderAPI", targets: ["CoderAPI"]),
        .library(name: "CoderAuth", targets: ["CoderAuth"]),
        .library(name: "CoderRealtime", targets: ["CoderRealtime"]),
        .library(name: "QueryCache", targets: ["QueryCache"]),
        .library(name: "CoderVoice", targets: ["CoderVoice"]),
        .library(name: "CoderNotifications", targets: ["CoderNotifications"]),
        .library(name: "CoderDemo", targets: ["CoderDemo"]),
        // Fixture loading and test doubles shared by the test targets of
        // both packages. The app never links it.
        .library(name: "CoderTestSupport", targets: ["CoderTestSupport"]),
    ],
    dependencies: [.package(path: "../../../shared")],
    targets: [
        .target(name: "CoderModels"),
        .target(name: "CoderAPI", dependencies: ["CoderModels"]),
        .target(name: "CoderAuth", dependencies: ["CoderModels", "CoderAPI"]),
        .target(name: "CoderRealtime", dependencies: ["CoderModels", "CoderAPI"]),
        .target(name: "QueryCache", dependencies: ["CoderModels"]),
        .target(name: "CoderVoice"),
        .target(name: "CoderNotifications", dependencies: ["CoderModels", "CoderAPI", "CoderRealtime"]),
        .target(
            name: "CoderDemo",
            dependencies: ["CoderModels", "CoderAPI", "CoderRealtime", .product(name: "DemoAssets", package: "shared")],
            exclude: ["BuiltinIcons/README.md"],
            // tools/emoji/build_emoji_data.py copies the built-in icons.
            resources: [.copy("BuiltinIcons/icon")]
        ),
        .target(name: "CoderTestSupport", dependencies: ["CoderModels", "CoderAPI", "CoderAuth"], path: "Tests/CoderTestSupport"),
        .testTarget(name: "CoderModelsTests", dependencies: ["CoderModels", "CoderTestSupport"]),
        .testTarget(name: "CoderAPITests", dependencies: ["CoderAPI", "CoderModels", "CoderTestSupport"]),
        .testTarget(name: "CoderAuthFlowTests", dependencies: ["CoderAuth", "CoderAPI", "CoderModels", "CoderTestSupport"]),
        .testTarget(name: "CoderAuthTests", dependencies: ["CoderAuth", "CoderAPI", "CoderModels", "CoderTestSupport"]),
        .testTarget(name: "QueryCacheTests", dependencies: ["QueryCache", "CoderModels", "CoderTestSupport"]),
        .testTarget(name: "CoderRealtimeTests", dependencies: ["CoderRealtime", "CoderAPI"]),
        .testTarget(name: "CoderVoiceTests", dependencies: ["CoderVoice"]),
        .testTarget(name: "CoderNotificationsTests", dependencies: ["CoderNotifications", "CoderModels", "CoderAPI", "CoderRealtime", "CoderTestSupport"]),
        .testTarget(name: "CoderDemoTests", dependencies: ["CoderDemo", "CoderModels", "CoderAPI", "CoderRealtime"]),
    ]
)
