// swift-tools-version: 6.2
import PackageDescription

// Feature packages depend on core packages, never on each other (docs/02),
// except PortsFeature and AutomationsFeature. PortsFeature is the Ports sheet
// both the workspace detail screen and the chat pill present (DECISIONS P24),
// and the workspace proxy region that they, the terminal and Settings share.
// AutomationsFeature is used by Settings and the chat overview.
let core: [Target.Dependency] = [
    .product(name: "CoderModels", package: "CoderCore"),
    .product(name: "CoderAPI", package: "CoderCore"),
    .product(name: "DesignKit", package: "CoderUI"),
]

let package = Package(
    name: "CoderFeatures",
    defaultLocalization: "en",
    platforms: [.iOS(.v26)],
    products: [
        .library(name: "OnboardingFeature", targets: ["OnboardingFeature"]),
        .library(name: "SettingsFeature", targets: ["SettingsFeature"]),
        .library(name: "AgentsFeature", targets: ["AgentsFeature"]),
        .library(name: "ConversationFeature", targets: ["ConversationFeature"]),
        .library(name: "PanelFeature", targets: ["PanelFeature"]),
        .library(name: "WorkspacesFeature", targets: ["WorkspacesFeature"]),
        .library(name: "ProjectsFeature", targets: ["ProjectsFeature"]),
        .library(name: "PortsFeature", targets: ["PortsFeature"]),
        .library(name: "AutomationsFeature", targets: ["AutomationsFeature"]),
    ],
    dependencies: [
        .package(path: "../CoderCore"),
        .package(path: "../CoderUI"),
        .package(path: "../../../shared"),
    ],
    targets: [
        .target(
            name: "OnboardingFeature",
            dependencies: core + [
                .product(name: "CoderAuth", package: "CoderCore"),
                .product(name: "CoderNotifications", package: "CoderCore"),
            ],
            resources: [.process("Resources/Localizable.xcstrings")]
        ),
        .target(
            name: "SettingsFeature",
            dependencies: core + [
                .product(name: "CoderAuth", package: "CoderCore"),
                .product(name: "QueryCache", package: "CoderCore"),
                .product(name: "CoderVoice", package: "CoderCore"),
                .product(name: "CoderNotifications", package: "CoderCore"),
                .product(name: "SkillsKit", package: "CoderUI"),
                .product(name: "UsageKit", package: "CoderUI"),
                .product(name: "MarkdownKit", package: "CoderUI"),
                "PortsFeature",
            ],
            resources: [.process("Resources/Localizable.xcstrings")]
        ),
        .target(
            name: "AgentsFeature",
            dependencies: core + [
                .product(name: "QueryCache", package: "CoderCore"),
                .product(name: "CoderRealtime", package: "CoderCore"),
                .product(name: "CoderAuth", package: "CoderCore"),
            ],
            resources: [.process("Resources/Localizable.xcstrings")]
        ),
        .target(
            name: "ConversationFeature",
            dependencies: core + [
                .product(name: "QueryCache", package: "CoderCore"),
                .product(name: "CoderAuth", package: "CoderCore"),
                .product(name: "CoderRealtime", package: "CoderCore"),
                .product(name: "CoderVoice", package: "CoderCore"),
                .product(name: "MarkdownKit", package: "CoderUI"),
                .product(name: "DiffKit", package: "CoderUI"),
            ],
            resources: [
                .process("Resources/Localizable.xcstrings"),
                .process("Resources/HarnessIcons.xcassets"),
            ]
        ),
        .target(
            name: "PanelFeature",
            dependencies: core + [
                .product(name: "QueryCache", package: "CoderCore"),
                .product(name: "CoderRealtime", package: "CoderCore"),
                .product(name: "DiffKit", package: "CoderUI"),
                .product(name: "MarkdownKit", package: "CoderUI"),
                .product(name: "TerminalKit", package: "CoderUI"),
                "PortsFeature",
            ],
            resources: [.process("Resources/Localizable.xcstrings")]
        ),
        .target(
            name: "WorkspacesFeature",
            dependencies: core + [
                .product(name: "QueryCache", package: "CoderCore"),
                .product(name: "CoderAuth", package: "CoderCore"),
                .product(name: "CoderRealtime", package: "CoderCore"),
                .product(name: "MarkdownKit", package: "CoderUI"),
                .product(name: "TerminalKit", package: "CoderUI"),
                .product(name: "FileScripts", package: "shared"),
                "PortsFeature",
            ],
            resources: [.process("Resources/Localizable.xcstrings")]
        ),
        .target(
            name: "PortsFeature",
            dependencies: core + [.product(name: "QueryCache", package: "CoderCore")],
            resources: [.process("Resources/Localizable.xcstrings")]
        ),
        .target(
            name: "AutomationsFeature",
            dependencies: core,
            resources: [.process("Resources/Localizable.xcstrings")]
        ),
        .target(
            name: "ProjectsFeature",
            dependencies: core + [
                .product(name: "QueryCache", package: "CoderCore"),
                .product(name: "SkillsKit", package: "CoderUI"),
            ],
            resources: [.process("Resources/Localizable.xcstrings"), .copy("Resources/EmojiPickerData.json")]
        ),
        .testTarget(
            name: "PortsFeatureTests",
            dependencies: [
                "PortsFeature",
                .product(name: "CoderModels", package: "CoderCore"),
                .product(name: "CoderAPI", package: "CoderCore"),
                .product(name: "QueryCache", package: "CoderCore"),
                .product(name: "CoderTestSupport", package: "CoderCore"),
            ]
        ),
        .testTarget(
            name: "AutomationsFeatureTests",
            dependencies: [
                "AutomationsFeature",
                .product(name: "CoderModels", package: "CoderCore"),
                .product(name: "CoderTestSupport", package: "CoderCore"),
            ]
        ),
        .testTarget(
            name: "ProjectsFeatureTests",
            dependencies: [
                "ProjectsFeature",
                .product(name: "DesignKit", package: "CoderUI"),
                .product(name: "CoderModels", package: "CoderCore"),
                .product(name: "CoderAPI", package: "CoderCore"),
                .product(name: "QueryCache", package: "CoderCore"),
                .product(name: "SkillsKit", package: "CoderUI"),
            ]
        ),
        .testTarget(
            name: "WorkspacesFeatureTests",
            dependencies: [
                "WorkspacesFeature",
                "PortsFeature",
                .product(name: "FileScripts", package: "shared"),
                .product(name: "TerminalKit", package: "CoderUI"),
                .product(name: "CoderModels", package: "CoderCore"),
                .product(name: "CoderAuth", package: "CoderCore"),
                .product(name: "CoderAPI", package: "CoderCore"),
                .product(name: "CoderRealtime", package: "CoderCore"),
                .product(name: "QueryCache", package: "CoderCore"),
                .product(name: "CoderTestSupport", package: "CoderCore"),
            ]
        ),
        .testTarget(
            name: "PanelFeatureTests",
            dependencies: [
                "PanelFeature",
                "PortsFeature",
                .product(name: "CoderAPI", package: "CoderCore"),
                .product(name: "TerminalKit", package: "CoderUI"),
                .product(name: "CoderModels", package: "CoderCore"),
                .product(name: "CoderRealtime", package: "CoderCore"),
                .product(name: "QueryCache", package: "CoderCore"),
                .product(name: "DiffKit", package: "CoderUI"),
                .product(name: "CoderTestSupport", package: "CoderCore"),
                .product(name: "MarkdownKit", package: "CoderUI"),
            ]
        ),
        .testTarget(
            name: "ConversationFeatureTests",
            dependencies: [
                "ConversationFeature",
                .product(name: "CoderModels", package: "CoderCore"),
                .product(name: "CoderAuth", package: "CoderCore"),
                .product(name: "CoderVoice", package: "CoderCore"),
                .product(name: "CoderTestSupport", package: "CoderCore"),
            ],
            resources: [.copy("SmoothTextGoldens"), .copy("ReceiptFixtures.json")]
        ),
        .testTarget(
            name: "AgentsFeatureTests",
            dependencies: [
                "AgentsFeature",
                .product(name: "DesignKit", package: "CoderUI"),
                .product(name: "QueryCache", package: "CoderCore"),
                .product(name: "CoderModels", package: "CoderCore"),
                .product(name: "CoderAuth", package: "CoderCore"),
            ]
        ),
        .testTarget(
            name: "SettingsFeatureTests",
            dependencies: [
                "SettingsFeature",
                .product(name: "CoderAuth", package: "CoderCore"),
                .product(name: "CoderModels", package: "CoderCore"),
                .product(name: "CoderNotifications", package: "CoderCore"),
                .product(name: "CoderAPI", package: "CoderCore"),
                .product(name: "CoderVoice", package: "CoderCore"),
                .product(name: "QueryCache", package: "CoderCore"),
                .product(name: "SkillsKit", package: "CoderUI"),
            ]
        ),
        .testTarget(
            name: "OnboardingFeatureTests",
            dependencies: [
                "OnboardingFeature",
                .product(name: "CoderAuth", package: "CoderCore"),
                .product(name: "CoderNotifications", package: "CoderCore"),
                .product(name: "CoderAPI", package: "CoderCore"),
                .product(name: "CoderModels", package: "CoderCore"),
                .product(name: "CoderTestSupport", package: "CoderCore"),
            ]
        ),
    ]
)
