// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Shared",
    products: [
        .library(name: "RenderingAssets", targets: ["RenderingAssets"]),
        .library(name: "DemoAssets", targets: ["DemoAssets"]),
    ],
    targets: [
        .target(name: "DemoAssets", path: "demo", resources: [.process("assets/demo")]),
        .target(
            name: "RenderingAssets",
            path: "rendering",
            resources: [.copy("assets/shiki"), .copy("assets/mermaid"), .copy("assets/remend")]
        ),
    ]
)
