// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AccountTray",
    platforms: [.macOS(.v13)],
    products: [
        // Expose the core library so the XCUITest host (an Xcode target) can depend on it.
        .library(name: "AccountTrayCore", targets: ["AccountTrayCore"]),
    ],
    targets: [
        .target(name: "AccountTrayCore"),
        .executableTarget(name: "AccountTray", dependencies: ["AccountTrayCore"]),
        .testTarget(name: "AccountTrayCoreTests", dependencies: ["AccountTrayCore"]),
        .testTarget(name: "AccountTrayAppTests", dependencies: ["AccountTray"]),
    ]
)
