// swift-tools-version: 5.10
// Vendored subset of soniqo/speech-swift (Apache-2.0): MossTTSNano + the AudioCommon
// helpers it needs. Downloader code removed — ZMF's ModelManager installs the bundle.
import PackageDescription

let package = Package(
    name: "MossTTSNanoKit",
    platforms: [.iOS("18.0"), .macOS("15.0")],
    products: [.library(name: "MossTTSNano", targets: ["MossTTSNano"])],
    targets: [.target(name: "MossTTSNano", path: "Sources/MossTTSNano")]
)
