// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Notch",
    platforms: [.macOS(.v26)],
    targets: [
        .target(name: "NotchCore", linkerSettings: [.linkedLibrary("sqlite3")]),
        .target(name: "NotchUI", dependencies: ["NotchCore"], resources: [.copy("Logos")]),
        .executableTarget(name: "Notch", dependencies: ["NotchCore", "NotchUI"]),
        .testTarget(name: "NotchCoreTests", dependencies: ["NotchCore"]),
        .testTarget(name: "NotchUITests", dependencies: ["NotchUI"]),
    ]
)
