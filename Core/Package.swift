// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "AlfredCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "AlfredCore", targets: ["AlfredCore"])],
    targets: [
        .target(name: "AlfredCore"),
        .testTarget(name: "AlfredCoreTests", dependencies: ["AlfredCore"]),
    ]
)
