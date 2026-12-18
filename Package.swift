// swift-tools-version: 6.0
import PackageDescription
// Only the portable test harness uses SwiftPM. Xcode compiles these files into the app.
let package = Package(name: "ChagokRules", platforms: [.macOS(.v14)], targets: [
    .target(name: "ChagokRules", path: "Chagok/Core"),
    .testTarget(name: "ChagokRulesTests", dependencies: ["ChagokRules"], path: "Tests")
])
