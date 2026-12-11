// swift-tools-version:5.9
import PackageDescription

// Onedict macOS app (M2). Links the Rust core via the prebuilt XCFramework
// produced by `../OnedictCore/build-xcframework.sh` (a host-arch build is
// enough for local `swift build`). For the shipping app this target moves into
// an Xcode App project (app bundle + Info.plist + signing); the sources here
// are the real views, buildable as-is.
let package = Package(
    name: "Onedict",
    platforms: [.macOS(.v13)],
    targets: [
        .binaryTarget(
            name: "OnedictCore",
            path: "../OnedictCore/OnedictCore.xcframework"
        ),
        // Vendored libogg + libspeex (BSD): Ogg/Speex audio decoding for MDD
        // pronunciation (AVFoundation has no Speex decoder on macOS).
        .target(
            name: "CSpeex",
            path: "Sources/CSpeex",
            exclude: ["README.md", "LICENSE-libogg", "LICENSE-libspeex"],
            publicHeadersPath: "include",
            cSettings: [
                .define("FLOATING_POINT"),
                // libspeex uses EXPORT as a visibility annotation; empty is correct.
                .unsafeFlags(["-DEXPORT="]),
            ]
        ),
        .executableTarget(
            name: "Onedict",
            dependencies: ["OnedictCore", "CSpeex"],
            path: "Sources/Onedict",
            linkerSettings: [
                // System frameworks the Rust static library depends on.
                .linkedFramework("CoreFoundation"),
                .linkedFramework("Security"),
                .linkedFramework("SystemConfiguration"),
            ]
        ),
        .testTarget(
            name: "OnedictTests",
            dependencies: ["Onedict"],
            path: "Tests/OnedictTests"
        ),
    ]
)
