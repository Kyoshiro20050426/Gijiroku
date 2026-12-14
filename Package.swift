// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "Gijiroku",
    defaultLocalization: "ja",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "Gijiroku",
            path: "Sources/Gijiroku",
            linkerSettings: [
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("AVFoundation"),
            ]
        ),
        .testTarget(
            name: "GijirokuTests",
            dependencies: ["Gijiroku"],
            path: "Tests/GijirokuTests"
        ),
    ]
)
