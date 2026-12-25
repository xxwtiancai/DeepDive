// swift-tools-version: 5.9
import PackageDescription

let package = Package(
  name: "DeepDiveHost",
  platforms: [.macOS(.v14)],
  targets: [
    .executableTarget(name: "DeepDiveHost"), .target(name: "MiniSkydiveKit"),
    .executableTarget(name: "DeepDive", dependencies: ["MiniSkydiveKit"]),
  ]
)
