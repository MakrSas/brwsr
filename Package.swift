// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "brwsr",
    platforms: [.macOS("15.4")],
    products: [.executable(name: "brwsr", targets: ["Browser"])],
    targets: [
        .target(name: "BrowserCore"),
        .executableTarget(name: "Browser", dependencies: ["BrowserCore"]),
        .testTarget(name: "BrowserCoreTests", dependencies: ["BrowserCore"]),
    ]
)
