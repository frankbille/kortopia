// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "KortopiaKit",
    platforms: [.iOS(.v26), .macOS(.v26)], // macOS only so `swift test` runs without a simulator
    products: [.library(name: "KortopiaKit", targets: ["KortopiaKit"])],
    dependencies: [
        .package(url: "https://github.com/groue/GRDB.swift", exact: "7.12.1"), // exact, so that the tests and the app get the same one
        .package(path: "../CardScanner"), // for AppLogic only: KortopiaKit must not depend on the scanner
    ],
    targets: [
        .target(name: "KortopiaKit", dependencies: [.product(name: "GRDB", package: "GRDB.swift")]),
        // The app's logic, which needs nothing from iOS: a link to App/Logic, so that it is tested here instead of in a
        // simulator. The app doesn't use this target: it compiles the same files itself.
        .target(name: "AppLogic", dependencies: ["KortopiaKit", .product(name: "CardScanner", package: "CardScanner")],
                swiftSettings: [.defaultIsolation(MainActor.self)]),
        .testTarget(name: "KortopiaKitTests", dependencies: ["KortopiaKit"], resources: [.copy("Fixtures")]),
        .testTarget(name: "AppLogicTests", dependencies: ["AppLogic", "KortopiaKit", .product(name: "CardScanner", package: "CardScanner"),
                                                          .product(name: "GRDB", package: "GRDB.swift")],
                    swiftSettings: [.defaultIsolation(MainActor.self)]),
    ]
)
