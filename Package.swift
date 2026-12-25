// swift-tools-version:5.9
// This file is only for testing the shared logic on a computer (Linux, Mac or Windows).
// The iPhone app itself is described by project.yml and built by GitHub Actions.
import PackageDescription

let package = Package(
    name: "UltronCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "UltronCore", targets: ["UltronCore"])],
    targets: [
        .target(name: "UltronCore", path: "Core/Sources/UltronCore",
                swiftSettings: [.unsafeFlags(["-swift-version", "5"])]),
        .executableTarget(name: "ultron-cli", dependencies: ["UltronCore"], path: "Tools/ultron-cli",
                          swiftSettings: [.unsafeFlags(["-swift-version", "5"])]),
        .testTarget(name: "UltronCoreTests", dependencies: ["UltronCore"], path: "Core/Tests/UltronCoreTests",
                    swiftSettings: [.unsafeFlags(["-swift-version", "5"])]),
    ]
)
