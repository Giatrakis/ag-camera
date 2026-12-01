// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ag-camera",
    platforms: [
        .iOS("18.0")
    ],
    products: [
        .library(
            name: "AGCamera",
            targets: ["AGCamera"]
        )
    ],
    targets: [
        .target(
            name: "AGCamera",
            dependencies: [],
            path: "Sources/AGCamera",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        // A consumer fixture: imports the public product, never @testable.
        .target(
            name: "AGCameraExamples",
            dependencies: ["AGCamera"],
            path: "Examples/Integration",
            exclude: ["README.md"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "AGCameraTests",
            dependencies: ["AGCamera"],
            path: "Tests/AGCameraTests"
        )
    ]
)
