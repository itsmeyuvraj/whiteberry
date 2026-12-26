// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "BBMSilicon",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "BBMSilicon", targets: ["BBMSilicon"])
    ],
    targets: [
        .executableTarget(
            name: "BBMSilicon",
            path: "Sources/BBMSilicon",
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
