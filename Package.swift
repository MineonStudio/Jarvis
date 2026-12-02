// swift-tools-version: 6.2
import PackageDescription

// The NES core is built by script/build_nes_engine.sh into this directory.
let nesLibraryDirectory = "/Users/Shared/Jarvis/NESEngine/release"
let nesLinkerSettings: [LinkerSetting] = [
    .unsafeFlags(["-L\(nesLibraryDirectory)"])
]

let package = Package(
    name: "Jarvis",
    platforms: [
        .macOS(.v26)
    ],
    products: [
        .executable(name: "Jarvis", targets: ["Jarvis"])
    ],
    dependencies: [],
    targets: [
        .target(name: "JarvisDesignSystem"),
        .target(
            name: "LANTransfer",
            dependencies: ["JarvisDesignSystem"],
            path: "Sources/LANTransfer",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .systemLibrary(
            name: "JarvisNESHost",
            path: "Engine/NES/host/include"
        ),
        .executableTarget(
            name: "Jarvis",
            dependencies: [
                "LANTransfer",
                "JarvisDesignSystem",
                "JarvisNESHost"
            ],
            path: "Sources/Jarvis",
            swiftSettings: [.swiftLanguageMode(.v6)],
            linkerSettings: nesLinkerSettings
        ),
        .testTarget(
            name: "JarvisTests",
            dependencies: ["Jarvis", "LANTransfer", "JarvisNESHost"],
            path: "Tests/JarvisTests",
            swiftSettings: [.swiftLanguageMode(.v6)],
            linkerSettings: nesLinkerSettings
        ),
        .testTarget(
            name: "LANTransferTests",
            dependencies: ["LANTransfer"],
            path: "Tests/LANTransferTests",
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
