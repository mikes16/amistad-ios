// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "AmistadKit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "AmistadDesign", targets: ["AmistadDesign"]),
        .library(name: "AmistadAPI", targets: ["AmistadAPI"]),
    ],
    targets: [
        .target(name: "AmistadDesign"),
        .target(name: "AmistadAPI", resources: [.process("Operations")]),
        .testTarget(name: "AmistadAPITests", dependencies: ["AmistadAPI"]),
    ]
)
