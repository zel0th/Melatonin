// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "Melatonin", platforms: [.macOS(.v14)], products: [
    .library(name: "MelatoninCore", targets: ["MelatoninCore"]),
    .executable(name: "Melatonin", targets: ["Melatonin"])
], targets: [
    .target(name: "MelatoninCore"),
    .target(name: "MelatoninDisks", dependencies: ["MelatoninCore"]),
    .target(name: "MelatoninIOKit", publicHeadersPath: "include"),
    .executableTarget(name: "Melatonin", dependencies: ["MelatoninCore", "MelatoninDisks", "MelatoninIOKit"]),
    .testTarget(name: "MelatoninCoreTests", dependencies: ["MelatoninCore"])
])
