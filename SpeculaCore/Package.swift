// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Specula",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "SpeculaCore", targets: ["SpeculaCore"]),
    ],
    targets: [
        .target(name: "SpeculaCore"),
        // Prints live figures, coverage and the cost of a sample: `swift run -c release specula-probe`.
        .executableTarget(name: "specula-probe", dependencies: ["SpeculaCore"]),
        .testTarget(name: "SpeculaCoreTests", dependencies: ["SpeculaCore"]),
    ]
)
