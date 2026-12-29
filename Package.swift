// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "dji-vibe-mic",
    platforms: [.macOS(.v26)],
    products: [.executable(name: "dji-vibe-mic", targets: ["MenuApp"])],
    targets: [
        .target(
            name: "LC3", path: "Vendor/liblc3",
            exclude: ["src/makefile.mk", "src/meson.build", "LICENSE", "UPSTREAM.txt"],
            sources: ["src"], publicHeadersPath: "include",
            cSettings: [.headerSearchPath("src")]
        ),
        .target(name: "MicAudio", dependencies: ["LC3"]),
        .target(name: "RemoteCore", dependencies: ["MicAudio"]),
        .executableTarget(
            name: "MenuApp", dependencies: ["RemoteCore", "MicAudio"],
            swiftSettings: [.defaultIsolation(MainActor.self)]
        ),
        .target(name: "RadioFixtures", dependencies: ["LC3"], path: "Tests/RadioFixtures"),
        .testTarget(name: "RemoteCoreTests", dependencies: ["RemoteCore", "RadioFixtures", "LC3"]),
        .testTarget(name: "MenuAppTests", dependencies: ["MenuApp", "RemoteCore", "RadioFixtures"]),
    ],
    cLanguageStandard: .c11
)
