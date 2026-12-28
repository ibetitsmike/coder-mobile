// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Shared",
    products: [
        .library(name: "RenderingAssets", targets: ["RenderingAssets"]),
        .library(name: "DemoAssets", targets: ["DemoAssets"]),
        .library(name: "FileScripts", targets: ["FileScripts"]),
    ],
    targets: [
        .target(name: "DemoAssets", path: "demo", resources: [.process("assets/demo")]),
        .target(
            name: "RenderingAssets",
            path: "rendering",
            resources: [.copy("assets/shiki"), .copy("assets/mermaid"), .copy("assets/remend"), .copy("assets/filetypes.json")]
        ),
        .target(
            name: "FileScripts",
            path: "files",
            exclude: ["README.md", "test_scripts.py"],
            resources: [.copy("scripts")]
        ),
    ]
)
