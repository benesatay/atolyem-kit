// swift-tools-version: 5.9
import PackageDescription
let package = Package(
    name: "AtolyemKit",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [.library(name: "AtolyemKit", targets: ["AtolyemKit"])],
    targets: [
        .target(name: "AtolyemKit"),
        .testTarget(name: "AtolyemKitTests", dependencies: ["AtolyemKit"]),
    ]
)
