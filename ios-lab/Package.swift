// swift-tools-version:5.9
// Lets `swift test` check the rules without an iPhone or Xcode project.
import PackageDescription

let package = Package(
    name: "SukoonCore",
    platforms: [.macOS(.v13), .iOS(.v16)],
    targets: [
        .target(name: "SukoonCore", path: "Core"),
        .testTarget(name: "SukoonCoreTests", dependencies: ["SukoonCore"], path: "Tests"),
    ]
)
