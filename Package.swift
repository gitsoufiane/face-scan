// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "FaceCore",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [.library(name: "FaceCore", targets: ["FaceCore"])],
    targets: [
        .target(name: "FaceCore"),
        .testTarget(name: "FaceCoreTests", dependencies: ["FaceCore"]),
    ],
    swiftLanguageModes: [.v5]
)
