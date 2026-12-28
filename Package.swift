// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "WakeGlass", platforms: [.macOS(.v14)], products: [
    .library(name: "WakeCore", targets: ["WakeCore"]),
    .executable(name: "WakeGlass", targets: ["WakeGlass"])
], targets: [
    .target(name: "WakeCore"),
    .executableTarget(name: "WakeGlass", dependencies: ["WakeCore"]),
    .testTarget(name: "WakeCoreTests", dependencies: ["WakeCore"])
])
