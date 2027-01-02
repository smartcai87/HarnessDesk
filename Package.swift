// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "HarnessDesk",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "HarnessCore", linkerSettings: [.linkedLibrary("sqlite3")]),
        .executableTarget(name: "HarnessDesk", dependencies: ["HarnessCore"]),
        .testTarget(name: "HarnessCoreTests", dependencies: ["HarnessCore"]),
        .testTarget(name: "HarnessDeskTests", dependencies: ["HarnessDesk", "HarnessCore"])
    ]
)
