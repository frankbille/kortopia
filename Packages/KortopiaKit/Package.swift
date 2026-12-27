// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "KortopiaKit",
    platforms: [.iOS(.v26), .macOS(.v26)], // macOS only so `swift test` runs without a simulator
    products: [.library(name: "KortopiaKit", targets: ["KortopiaKit"])],
    dependencies: [.package(url: "https://github.com/groue/GRDB.swift", from: "7.12.0")],
    targets: [
        .target(name: "KortopiaKit", dependencies: [.product(name: "GRDB", package: "GRDB.swift")]),
        .testTarget(name: "KortopiaKitTests", dependencies: ["KortopiaKit"], resources: [.copy("Fixtures")]),
    ]
)
