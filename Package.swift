// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "Kururuhand",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "Kururuhand",
            path: "Sources/Kururuhand"
        ),
        .testTarget(
            name: "KururuhandTests",
            dependencies: ["Kururuhand"],
            path: "Tests/KururuhandTests"
        )
    ]
)
