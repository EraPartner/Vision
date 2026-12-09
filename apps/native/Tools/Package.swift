// swift-tools-version: 6.2
import PackageDescription

// Developer tools for the Swift app, in Swift (no Bun, no JavaScript): the ban-list lint over
// apps/native/Sources and the data copy between the Electron and Swift apps. A package of its
// own, so neither tool builds the app's targets. Foundation and the system SQLite only.
//
//   swift run --package-path apps/native/Tools vision-native-lint [--update-baseline]
//   swift run --package-path apps/native/Tools vision-native-data <command> [args] [--execute]
//   swift test --package-path apps/native/Tools

// The same language-level safety settings as apps/native/Package.swift (ADR-274).
let safetySettings: [SwiftSetting] = [
    .unsafeFlags(["-warnings-as-errors"]),
    .enableUpcomingFeature("MemberImportVisibility"),
    .enableUpcomingFeature("ExistentialAny"),
    .enableUpcomingFeature("InferIsolatedConformances"),
    .enableUpcomingFeature("InternalImportsByDefault"),
]

// The lint scans about 270,000 lines from the pre-commit hook through `swift run`, which builds
// in debug: unoptimized, the scan takes over ten seconds; optimized, under two. The library is
// optimized in every configuration (the last -O flag wins over SwiftPM's -Onone).
let optimized: [SwiftSetting] = [.unsafeFlags(["-O"])]

let package = Package(
    name: "VisionNativeTools",
    platforms: [.macOS("26.0")],
    products: [
        .executable(name: "vision-native-lint", targets: ["vision-native-lint"]),
        .executable(name: "vision-native-data", targets: ["vision-native-data"]),
    ],
    targets: [
        .target(name: "VisionNativeTools", swiftSettings: safetySettings + optimized),
        .executableTarget(
            name: "vision-native-lint", dependencies: ["VisionNativeTools"], swiftSettings: safetySettings),
        .executableTarget(
            name: "vision-native-data", dependencies: ["VisionNativeTools"], swiftSettings: safetySettings),
        .testTarget(
            name: "VisionNativeToolsTests", dependencies: ["VisionNativeTools"], swiftSettings: safetySettings),
    ]
)
