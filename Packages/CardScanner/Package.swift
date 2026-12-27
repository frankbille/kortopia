// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "CardScanner",
    platforms: [.iOS(.v26), .macOS(.v26)], // macOS only so `swift test` runs without a simulator
    products: [.library(name: "CardScanner", targets: ["CardScanner"])],
    targets: [
        .target(name: "CardScanner"),
        .testTarget(name: "CardScannerTests", dependencies: ["CardScanner"]),
    ]
)
