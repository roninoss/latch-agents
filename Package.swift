// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "LatchForAgents",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "LatchForAgents", targets: ["Latch"]),
        .executable(name: "latchctl", targets: ["LatchCLI"]),
        .executable(name: "latch-access", targets: ["LatchAccess"])
    ],
    targets: [
        .target(name: "LatchCore"),
        .executableTarget(name: "Latch", dependencies: ["LatchCore"]),
        .target(name: "LatchAgent", dependencies: ["LatchCore"]),
        .executableTarget(name: "LatchCLI", dependencies: ["LatchCore", "LatchAgent"]),
        .testTarget(name: "LatchCoreTests", dependencies: ["LatchCore"]),
        .testTarget(name: "LatchAgentTests", dependencies: ["LatchAgent", "LatchCore"]),
        .target(name: "LatchAccessCore", dependencies: ["LatchCore"]),
        .executableTarget(name: "LatchAccess", dependencies: ["LatchAccessCore"]),
        .testTarget(name: "LatchAccessTests", dependencies: ["LatchAccessCore", "LatchCore"])
    ],
    swiftLanguageModes: [.v5]
)
