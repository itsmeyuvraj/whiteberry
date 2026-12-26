// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "WhiteBerry",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "WhiteBerry", targets: ["WhiteBerry"])
    ],
    targets: [
        .executableTarget(
            name: "WhiteBerry",
            path: "Sources/WhiteBerry",
            linkerSettings: [
                .linkedFramework("IOKit"),
                .linkedFramework("CryptoKit"),
                .linkedFramework("Security"),
                .linkedFramework("Network"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("CoreImage"),
                .linkedFramework("UserNotifications"),
                .linkedFramework("AppKit")
            ]
        )
    ]
)
