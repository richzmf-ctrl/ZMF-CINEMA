// swift-tools-version: 5.10
// ZMFCore — Foundation-only production logic for ZMF Hollywood Studios — Mago Mobile Edition.
// Copyright (C) 2026 ZMF Hollywood Studios. Licensed under the GNU AGPL-3.0-only.
// Data model concepts (Project → Shot → Track → Clip → Asset, shot locks, character name
// aliases) are adapted from Mago Studio (https://github.com/MagoStudio/MagoStudio, AGPL-3.0-only).
import PackageDescription

let package = Package(
    name: "ZMFCore",
    platforms: [.iOS("18.0"), .macOS("14.0")],
    products: [.library(name: "ZMFCore", targets: ["ZMFCore"])],
    targets: [
        .target(name: "ZMFCore"),
        .testTarget(name: "ZMFCoreTests", dependencies: ["ZMFCore"]),
    ]
)
