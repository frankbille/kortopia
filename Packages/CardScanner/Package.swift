// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "CardScanner",
    platforms: [.iOS(.v26), .macOS(.v26)],
    products: [
        .library(name: "CardScanner", targets: ["CardScanner"]),
        .executable(name: "cardtool", targets: ["cardtool"]),
    ],
    targets: [
        .target(name: "CardScanner"),
        .executableTarget(name: "cardtool", dependencies: ["CardScanner"]),
        .testTarget(name: "CardScannerTests", dependencies: ["CardScanner"]),
        .testTarget(name: "CardDataTests", dependencies: ["CardScanner"]),
    ],
    swiftLanguageModes: [.v6]
)
