// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "Keel",
    platforms: [
        .macOS("27.0")
    ],
    products: [
        .library(
            name: "KeelDomain",
            targets: ["KeelDomain"]
        )
    ],
    targets: [
        .target(
            name: "KeelDomain",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .testTarget(
            name: "KeelDomainTests",
            dependencies: ["KeelDomain"],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        )
    ]
)
