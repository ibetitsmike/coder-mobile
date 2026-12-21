// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Shared",
    products: [.library(name: "RenderingAssets", targets: ["RenderingAssets"])],
    targets: [
        .target(
            name: "RenderingAssets",
            path: "rendering",
            resources: [.copy("assets/shiki"), .copy("assets/mermaid")]
        ),
    ]
)
