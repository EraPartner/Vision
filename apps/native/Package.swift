// swift-tools-version: 6.2
import PackageDescription
import Foundation

// Xcode's optional Metal Toolchain is required for .process on a .metal file. Hosts without
// it retain asynchronous runtime compilation. Release builders can opt into a bundled library.
let auroraShader: Resource = ProcessInfo.processInfo.environment["VISION_PRECOMPILE_METAL"] == "1"
    ? .process("Resources/Shaders") : .copy("Resources/Shaders/Aurora.metal")

// Language-level safety settings (ADR-274), shared by every target: warnings are errors, and
// every Swift 6.2 upcoming feature the codebase compiles under is on. Strict memory safety
// (`-strict-memory-safety`) is deferred: the 6.2 model requires per-expression `unsafe`
// annotations across the whole C-interop surface (ADR-274's open item), which the lint's
// strict unsafe-pointer rules keep disciplined until that audit lands.
let safetySettings: [SwiftSetting] = [
    .unsafeFlags(["-warnings-as-errors"]),
    .enableUpcomingFeature("MemberImportVisibility"),
    .enableUpcomingFeature("ExistentialAny"),
    .enableUpcomingFeature("InferIsolatedConformances"),
    .enableUpcomingFeature("InternalImportsByDefault"),
]

// The SwiftUI module is MainActor-isolated by default (ADR-274): every screen, model and
// helper in VisionNativeUI is main-actor unless it says `nonisolated`.
let mainActorIsolation: SwiftSetting = .defaultIsolation(MainActor.self)

// Vision Native (ADR-204). VisionNativeCore holds the non-UI logic; VisionNativeUI holds the
// SwiftUI screens of phase 2 and the generated String Catalog. The app target in project.yml
// links both; `swift test --package-path apps/native` runs the tests.
let package = Package(
    name: "VisionNativeCore",
    defaultLocalization: "en",
    platforms: [.macOS("26.0")],
    products: [
        .library(name: "VisionNativeCore", targets: ["VisionNativeCore"]),
        .library(name: "VisionNativeUI", targets: ["VisionNativeUI"]),
        .library(name: "VisionBackend", targets: ["VisionBackend"]),
    ],
    targets: [
        .target(name: "VisionNativeCore", swiftSettings: safetySettings),
        .target(
            name: "VisionNativeUI",
            dependencies: ["VisionNativeCore"],
            // Strings holds one JSON table per language, owned by Swift (ADR-280).
            // Fonts holds the web's latin subsets (@fontsource, OFL-1.1) as TrueType, registered by
            // VisionFonts: Inter 400, 400 italic, 500, 600 and 700, and Fraunces 400, 600 and 700, with the
            // OFL texts (OFL.txt for Fraunces, OFL-Inter.txt for Inter).
            resources: [.copy("Resources/Strings"), .copy("Resources/Fonts"), auroraShader],
            swiftSettings: [mainActorIsolation] + safetySettings
        ),
        // The request client the screens had before their typed services (ADR-289), kept for the
        // tests that answer a screen with recorded JSON. No product links it.
        .target(
            name: "VisionNativeTestSupport",
            dependencies: ["VisionNativeCore"],
            path: "Tests/VisionNativeTestSupport",
            swiftSettings: safetySettings
        ),
        .testTarget(
            name: "VisionNativeCoreTests",
            dependencies: ["VisionNativeCore", "VisionNativeTestSupport"],
            // The Vision 1.0.2 backup fixture (packaging/electron/backup/fixtures), byte for byte,
            // and the per-schema JSON samples of the OpenAPI models (maintained with the models, ADR-280).
            resources: [.copy("Fixtures/vision-1.0.2-sanitized.visionbak.enc"), .copy("Fixtures/api")],
            swiftSettings: safetySettings
        ),
        // The in-process Swift backend (ADR-270): the system SQLite and no other dependency.
        // It answers the generated client's requests, so it shares VisionNativeCore's types.
        .target(name: "VisionBackend", dependencies: ["VisionNativeCore"], swiftSettings: safetySettings),
        .testTarget(
            name: "VisionBackendTests",
            dependencies: ["VisionBackend", "VisionNativeTestSupport"],
            swiftSettings: safetySettings
        ),
        .testTarget(
            name: "VisionNativeUITests",
            dependencies: ["VisionNativeUI", "VisionNativeCore", "VisionNativeTestSupport"],
            swiftSettings: [mainActorIsolation] + safetySettings
        ),
    ]
)
