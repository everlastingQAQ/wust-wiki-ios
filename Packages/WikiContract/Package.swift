// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "WikiContract",
    platforms: [.iOS(.v17)],
    products: [.library(name: "WikiContract", targets: ["WikiContract"])],
    targets: [
        .target(name: "WikiContract"),
        .testTarget(
            name: "WikiContractTests",
            dependencies: ["WikiContract"],
            resources: [.process("Fixtures")]
        )
    ]
)
