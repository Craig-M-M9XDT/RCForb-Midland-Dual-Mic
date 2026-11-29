// swift-tools-version: 5.9
import PackageDescription
let package = Package(
    name: "MidlandPTT",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [.library(name: "MidlandPTT", targets: ["MidlandPTT"])],
    targets: [.target(name: "MidlandPTT"), .testTarget(name: "MidlandPTTTests", dependencies: ["MidlandPTT"])]
)
