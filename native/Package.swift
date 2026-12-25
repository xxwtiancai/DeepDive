// swift-tools-version: 5.9
import PackageDescription

let package = Package(
  name: "DeepDiveHost",
  platforms: [.macOS(.v14)],
  targets: [
    .executableTarget(name: "DeepDiveHost"),
    .target(name: "FreefallKit"),
    .target(name: "AudioTap"),
    .executableTarget(name: "FreefallChecks", dependencies: ["FreefallKit"], path: "Tests/FreefallKitTests"),
    .target(name: "MiniSkydiveKit", dependencies: ["FreefallKit"]),
    .executableTarget(name: "DeepDive", dependencies: ["MiniSkydiveKit", "FreefallKit", "AudioTap"]),
  ]
)
