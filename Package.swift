// swift-tools-version:5.9
import PackageDescription

// The package holds the parser/renderer core, a CLI for debugging and the tests.
// The Quick Look extension itself is built by scripts/build.sh (it compiles the
// same NpyCore sources straight into the .appex).
let package = Package(
    name: "NpyQuickLook",
    platforms: [.macOS(.v12)],
    targets: [
        .target(name: "NpyCore"),
        .executableTarget(name: "npyview", dependencies: ["NpyCore"]),
        .testTarget(
            name: "NpyCoreTests",
            dependencies: ["NpyCore"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
