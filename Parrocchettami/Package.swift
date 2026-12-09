// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Parrocchettami",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/FluidInference/FluidAudio.git", exact: "0.15.5"),
        .package(url: "https://github.com/sparkle-project/Sparkle", "2.9.4"..<"3.0.0"),
    ],
    targets: [
        .executableTarget(
            name: "Parrocchettami",
            dependencies: [
                "FluidAudioBridge",
                .product(name: "Sparkle", package: "Sparkle"),
            ],
            path: "Sources/Parrocchettami",
            linkerSettings: [
                .unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"]),
            ]
        ),
        .target(name: "FluidAudioBridge"),
        .executableTarget(name: "ParrocchettamiFluidTranscriber", dependencies: ["FluidAudioBridge", .product(name: "FluidAudio", package: "FluidAudio")]),
        .testTarget(
            name: "ParrocchettamiTests",
            dependencies: ["Parrocchettami"],
            path: "Tests/ParrocchettamiTests"
        )
    ]
)
