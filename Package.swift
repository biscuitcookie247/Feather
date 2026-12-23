// swift-tools-version:5.9
import PackageDescription
// Only for testing the keyboard's logic with `swift test`. The app itself is built from project.yml.
let package = Package(name: "Core", targets: [
    .target(name: "Core", path: "Core"),
    .testTarget(name: "CoreTests", dependencies: ["Core"], path: "Tests"),
])
