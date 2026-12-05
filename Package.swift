// swift-tools-version: 6.0
import PackageDescription

let package = Package(
  name: "lx",
  platforms: [.macOS(.v14)],
  targets: [
    .target(name: "LxCore", linkerSettings: [.linkedLibrary("sqlite3")]),
    .executableTarget(
      name: "lx", dependencies: ["LxCore"], swiftSettings: [.swiftLanguageMode(.v5)]),
    .testTarget(name: "LxCoreTests", dependencies: ["LxCore"]),
  ]
)
