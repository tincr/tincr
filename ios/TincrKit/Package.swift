// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "TincrKit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "TincrKit", targets: ["TincrKit"])],
    targets: [
        .target(name: "TincrKit"),
        .testTarget(name: "TincrKitTests", dependencies: ["TincrKit"]),
    ]
)
