// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "Keel",
    defaultLocalization: "en",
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
        ),
        .library(
            name: "KeelCore",
            targets: ["KeelCore"]
        ),
        .library(
            name: "KeelUI",
            targets: ["KeelUI"]
        ),
        .executable(
            name: "KeelApp",
            targets: ["KeelApp"]
        ),
        // T09 — IB Wire & Mock Transport
        .library(
            name: "KeelWire",
            targets: ["KeelWire"]
        ),
        .library(
            name: "KeelMock",
            targets: ["KeelMock"]
        ),
        // T11 — IB Session Client
        .library(
            name: "KeelIB",
            targets: ["KeelIB"]
        ),
        // A193 — the helper that lies inside Keel.app
        .executable(
            name: "KeelPlacer",
            targets: ["KeelPlacer"]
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
        .target(
            name: "KeelCore",
            dependencies: ["KeelDomain", "KeelStorage"],
            resources: [
                .process("Resources"),
                .copy("Sounds")
            ],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .target(
            name: "KeelUI",
            dependencies: ["KeelDomain", "KeelCore"],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .executableTarget(
            name: "KeelApp",
            dependencies: ["KeelDomain", "KeelStorage", "KeelSimulate", "KeelCore", "KeelUI", "KeelGateway", "KeelUpdate"],
            exclude: [
                "Resources/Info.plist"
            ],
            // A61: the pages of the result cards
            resources: [
                .copy("Resources/Cards")
            ],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        // Keeps a test process alive when macOS stops the run loop of its main thread; every test target has it through KeelTestSupport
        .target(
            name: "KeelTestStart",
            path: "Tests/KeelTestStart"
        ),
        // A22 — what the tests of several targets need: the store of the sample day, and a broker that knows nothing of it
        .target(
            name: "KeelTestSupport",
            dependencies: ["KeelDomain", "KeelStorage", "KeelSimulate", "KeelCore", "KeelTestStart"],
            path: "Tests/KeelTestSupport",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .testTarget(
            name: "KeelDomainTests",
            dependencies: ["KeelDomain", "KeelTestSupport"],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .testTarget(
            name: "KeelStorageTests",
            dependencies: ["KeelDomain", "KeelStorage", "KeelTestSupport", "KeelLogProbe"],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .testTarget(
            name: "KeelSimulateTests",
            dependencies: ["KeelDomain", "KeelSimulate", "KeelTestSupport"],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .testTarget(
            name: "KeelCoreTests",
            dependencies: ["KeelDomain", "KeelStorage", "KeelSimulate", "KeelCore", "KeelTestSupport"],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .testTarget(
            name: "KeelUITests",
            dependencies: ["KeelDomain", "KeelCore", "KeelUI", "KeelTestSupport", "KeelTestStart"],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .testTarget(
            name: "KeelAppTests",
            dependencies: ["KeelDomain", "KeelStorage", "KeelSimulate", "KeelCore", "KeelUI", "KeelApp", "KeelTestSupport"],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        // T09 — IB Wire & Mock Transport
        .target(
            name: "KeelWire",
            dependencies: ["KeelDomain"],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .target(
            name: "KeelMock",
            dependencies: ["KeelDomain", "KeelWire"],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .testTarget(
            name: "KeelWireTests",
            dependencies: ["KeelDomain", "KeelWire", "KeelMock"],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        // T11 — IB Session Client
        .target(
            name: "KeelIB",
            dependencies: ["KeelDomain", "KeelWire"],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .testTarget(
            name: "KeelIBTests",
            dependencies: ["KeelDomain", "KeelStorage", "KeelCore", "KeelWire", "KeelIB", "KeelMock", "KeelSimulate", "KeelTestSupport"],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        // H01 — the way to a real IB Gateway
        .target(
            name: "KeelGateway",
            dependencies: ["KeelDomain", "KeelWire", "KeelIB"],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .testTarget(
            name: "KeelGatewayTests",
            dependencies: [
                "KeelDomain", "KeelStorage", "KeelSimulate", "KeelCore", "KeelUI", "KeelApp", "KeelWire", "KeelIB", "KeelMock", "KeelGateway",
                "KeelTestSupport", "KeelRehearsalKit", "KeelRehearsal", "KeelUpdate", "KeelUpdateRehearsalKit"
            ],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        // A55 — a program that the tests of the log start and end by force; it is no part of the app
        .executableTarget(
            name: "KeelLogProbe",
            dependencies: ["KeelDomain", "KeelStorage"],
            path: "Tests/KeelLogProbe",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        // A77 — the mock gateway behind a real socket: what listens, for the tests and for the program of a rehearsal; no part of the app
        .target(
            name: "KeelRehearsalKit",
            dependencies: ["KeelDomain", "KeelWire", "KeelMock", "KeelGateway"],
            path: "Tests/KeelRehearsalKit",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .executableTarget(
            name: "KeelRehearsal",
            dependencies: ["KeelRehearsalKit"],
            path: "Tests/KeelRehearsal",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        // A193 — a new version: proves the package and puts it in place
        .target(
            name: "KeelUpdate",
            dependencies: ["KeelDomain"],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        // A193 — the helper inside Keel.app that exchanges the versions while Keel is closed
        .executableTarget(
            name: "KeelPlacer",
            dependencies: ["KeelUpdate"],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        // A193 — invented little apps, and the program in them that is app and helper at once; no part of the app
        .target(
            name: "KeelUpdateRehearsalKit",
            dependencies: ["KeelDomain", "KeelUpdate"],
            path: "Tests/KeelUpdateRehearsalKit",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .executableTarget(
            name: "KeelPlacerRehearsal",
            dependencies: ["KeelDomain", "KeelUpdate", "KeelUpdateRehearsalKit"],
            path: "Tests/KeelPlacerRehearsal",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .testTarget(
            name: "KeelUpdateTests",
            dependencies: ["KeelDomain", "KeelUpdate", "KeelUpdateRehearsalKit", "KeelPlacerRehearsal", "KeelPlacer", "KeelTestSupport"],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        )
    ]
)
