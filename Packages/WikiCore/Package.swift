// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "WikiCore",
    platforms: [.iOS(.v17)],
    products: [.library(name: "WikiCore", targets: ["WikiCore"])],
    dependencies: [.package(path: "../WikiContract")],
    targets: [
        .target(name: "WikiCore", dependencies: ["WikiContract"]),
        .testTarget(
            name: "WikiCoreTests",
            dependencies: ["WikiCore", "WikiContract"],
            resources: [.process("Fixtures")]
        )
    ]
)
