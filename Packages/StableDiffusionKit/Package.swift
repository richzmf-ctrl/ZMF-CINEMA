// swift-tools-version: 5.8
// Vendored subset of apple/ml-stable-diffusion (MIT). SD3/T5 sources removed so the
// package no longer pins swift-transformers 0.1.8 (conflicts with MLX Swift LM).
import PackageDescription

let package = Package(
    name: "StableDiffusionKit",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [.library(name: "StableDiffusion", targets: ["StableDiffusion"])],
    targets: [.target(name: "StableDiffusion", path: "Sources/StableDiffusion")]
)
