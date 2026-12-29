// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SchoolSession",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "SchoolSession", targets: ["SchoolSession"])],
    dependencies: [.package(path: "../WikiContract"), .package(path: "../WikiCore")],
    targets: [
        .target(name: "SchoolSession", dependencies: ["WikiContract", "WikiCore"]),
        .testTarget(
            name: "SchoolSessionTests",
            dependencies: ["SchoolSession", "WikiContract", "WikiCore"],
            resources: [.process("Fixtures")]
        )
    ]
)
