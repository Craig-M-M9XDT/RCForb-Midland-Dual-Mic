// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "RCForbCore", platforms: [.iOS(.v16), .macOS(.v13)],
    products: [.library(name: "RCForbCore", targets: ["RCForbCore"])],
    dependencies: [
        .package(url: "https://github.com/alta/swift-opus.git", revision: "6f3cb6bd3ffed1fe5f06d00a962d5c191a50daf8")
    ],
    targets: [
        .target(name: "CSpeex", publicHeadersPath: "public",
            cSettings: [.headerSearchPath("speex"), .headerSearchPath("headers"), .define("HAVE_CONFIG_H")]),
        .target(name: "RCForbCore", dependencies: ["CSpeex", .product(name: "Copus", package: "swift-opus")]),
        .testTarget(name: "RCForbCoreTests", dependencies: ["RCForbCore", "CSpeex", .product(name: "Copus", package: "swift-opus")])
    ])
