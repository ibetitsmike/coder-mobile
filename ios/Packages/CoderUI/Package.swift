// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "CoderUI",
    defaultLocalization: "en",
    platforms: [.iOS(.v26), .macOS(.v26)],
    products: [
        .library(name: "DesignKit", targets: ["DesignKit"]),
        .library(name: "HighlightKit", targets: ["HighlightKit"]),
        .library(name: "DiagramKit", targets: ["DiagramKit"]),
        .library(name: "MarkdownKit", targets: ["MarkdownKit"]),
        .library(name: "DiffKit", targets: ["DiffKit"]),
        .library(name: "SkillsKit", targets: ["SkillsKit"]),
        .library(name: "TerminalKit", targets: ["TerminalKit"]),
        .library(name: "UsageKit", targets: ["UsageKit"]),
    ],
    dependencies: [
        .package(path: "../CoderCore"),
        .package(path: "../../../shared"),
        .package(url: "https://github.com/swiftlang/swift-markdown.git", exact: "0.9.0"),
        .package(url: "https://github.com/migueldeicaza/SwiftTerm.git", exact: "1.11.2"),
    ],
    targets: [
        .target(
            name: "DesignKit",
            dependencies: [.product(name: "CoderModels", package: "CoderCore")],
            resources: [.copy("Resources/Fonts"), .process("Resources/Localizable.xcstrings"), .process("Resources/Assets.xcassets")]
        ),
        .testTarget(name: "DesignKitTests", dependencies: ["DesignKit"]),
        // shiki in JavaScriptCore, built by tools/shiki/build.sh.
        .target(name: "HighlightKit", dependencies: [.product(name: "RenderingAssets", package: "shared")]),
        .testTarget(
            name: "HighlightKitTests",
            dependencies: ["HighlightKit", .product(name: "CoderTestSupport", package: "CoderCore")]
        ),
        // mermaid in an offscreen WKWebView, built by tools/mermaid/build.sh.
        .target(name: "DiagramKit", dependencies: ["DesignKit", .product(name: "RenderingAssets", package: "shared")]),
        .testTarget(name: "DiagramKitTests", dependencies: ["DiagramKit"]),
        .target(
            name: "MarkdownKit",
            dependencies: [
                "DesignKit",
                "DiagramKit",
                "HighlightKit",
                .product(name: "RenderingAssets", package: "shared"),
                .product(name: "CoderModels", package: "CoderCore"),
                .product(name: "Markdown", package: "swift-markdown"),
            ],
            resources: [.process("Resources/Localizable.xcstrings")]
        ),
        .testTarget(name: "MarkdownKitTests", dependencies: ["MarkdownKit"]),
        .target(name: "DiffKit", dependencies: ["DesignKit", .product(name: "CoderModels", package: "CoderCore")], resources: [.process("Resources/Localizable.xcstrings")]),
        .testTarget(
            name: "DiffKitTests",
            dependencies: ["DiffKit"],
            resources: [.copy("WordDiffCorpus"), .copy("WordDiffGoldens")]
        ),
        // Skill lists and the SKILL.md editor, shared by personal skills
        // (SettingsFeature) and project skills (ProjectsFeature).
        .target(
            name: "SkillsKit",
            dependencies: [
                "DesignKit",
                .product(name: "CoderModels", package: "CoderCore"),
                .product(name: "CoderAPI", package: "CoderCore"),
            ],
            resources: [.process("Resources/Localizable.xcstrings")]
        ),
        .testTarget(name: "SkillsKitTests", dependencies: ["SkillsKit", "DesignKit", .product(name: "CoderAPI", package: "CoderCore")]),
        // The usage ring and the Settings Usage screen, shared by the app's
        // top bar and SettingsFeature.
        .target(
            name: "UsageKit",
            dependencies: [
                "DesignKit",
                .product(name: "CoderModels", package: "CoderCore"),
                .product(name: "CoderAPI", package: "CoderCore"),
                .product(name: "QueryCache", package: "CoderCore"),
            ],
            resources: [.process("Resources/Localizable.xcstrings")]
        ),
        .testTarget(
            name: "UsageKitTests",
            dependencies: [
                "UsageKit",
                .product(name: "CoderModels", package: "CoderCore"),
                .product(name: "QueryCache", package: "CoderCore"),
            ]
        ),
        // The PTY session client (docs/08 section 6) and the SwiftTerm view
        // with the extra keys row (docs/10 screen 14).
        .target(
            name: "TerminalKit",
            dependencies: [
                "DesignKit",
                .product(name: "CoderModels", package: "CoderCore"),
                .product(name: "CoderAPI", package: "CoderCore"),
                .product(name: "CoderRealtime", package: "CoderCore"),
                .product(name: "SwiftTerm", package: "SwiftTerm"),
            ],
            resources: [.process("Resources/Localizable.xcstrings")]
        ),
        .testTarget(
            name: "TerminalKitTests",
            dependencies: [
                "TerminalKit",
                .product(name: "CoderAPI", package: "CoderCore"),
                .product(name: "CoderRealtime", package: "CoderCore"),
            ]
        ),
    ]
)
