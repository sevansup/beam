// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "Beam",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "Beam",
            path: "Sources/Beam",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("Carbon"),
                .linkedFramework("ServiceManagement"),
            ]
        )
    ]
)
