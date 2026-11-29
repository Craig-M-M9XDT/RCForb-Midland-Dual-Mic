// swift-tools-version: 5.9
// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Craig M (M9XDT)
// See LICENSE for licence terms and warranty disclaimer.
import PackageDescription
let package = Package(
    name: "MidlandPTT",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [.library(name: "MidlandPTT", targets: ["MidlandPTT"])],
    targets: [.target(name: "MidlandPTT"), .testTarget(name: "MidlandPTTTests", dependencies: ["MidlandPTT"])]
)
