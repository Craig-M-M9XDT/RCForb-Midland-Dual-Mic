// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "RCForbCore", platforms: [.iOS(.v16), .macOS(.v13)],
    products: [.library(name: "RCForbCore", targets: ["RCForbCore"])],
    targets: [.target(name: "RCForbCore"), .testTarget(name: "RCForbCoreTests", dependencies: ["RCForbCore"])])
