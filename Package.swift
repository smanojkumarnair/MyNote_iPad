// swift-tools-version:5.9
import PackageDescription

// NotebookCore is the platform-neutral domain + persistence layer.
// It deliberately does NOT import PencilKit/UIKit, so it can be unit-tested
// with `swift test` on a Mac and reused by future iPhone/macOS clients.
let package = Package(
    name: "NotebookCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "NotebookCore", targets: ["NotebookCore"])
    ],
    targets: [
        .target(name: "NotebookCore"),
        .testTarget(name: "NotebookCoreTests", dependencies: ["NotebookCore"])
    ]
)
