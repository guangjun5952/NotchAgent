// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "NotchAgent",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "NotchAgent", targets: ["NotchAgent"])
    ],
    targets: [
        .executableTarget(
            name: "NotchAgent",
            path: "Sources/NotchAgent",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        )
    ]
)
