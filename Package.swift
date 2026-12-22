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
        ),
        .library(
            name: "KeelStorage",
            targets: ["KeelStorage"]
        ),
        .library(
            name: "KeelSimulate",
            targets: ["KeelSimulate"]
        )
    ],
    targets: [
        .target(
            name: "KeelDomain",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .target(
            name: "KeelStorage",
            dependencies: ["KeelDomain"],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .target(
            name: "KeelSimulate",
            dependencies: ["KeelDomain"],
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
        ),
        .testTarget(
            name: "KeelStorageTests",
            dependencies: ["KeelDomain", "KeelStorage"],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .testTarget(
            name: "KeelSimulateTests",
            dependencies: ["KeelDomain", "KeelSimulate"],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        )
    ]
)
