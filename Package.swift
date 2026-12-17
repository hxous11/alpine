// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "Alpine",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "Alpine",
            path: "Sources/Alpine",
            linkerSettings: [.linkedFramework("IOKit"), .linkedFramework("Carbon")]
        )
    ]
)
