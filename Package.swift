// swift-tools-version:6.2
import PackageDescription

// Hark is built with xcodebuild (see scripts/build-app.sh), not `swift build`,
// because MLX needs its Metal shaders compiled into a metallib, which only the
// Xcode build system does.
let package = Package(
    name: "Hark",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "Hark", targets: ["Hark"]),
    ],
    dependencies: [
        // Phonon-2 speech recognition on the Apple Neural Engine (Core ML runner).
        .package(url: "https://github.com/fermionresearch/phonon-coreml", from: "1.1.2"),
        // Other Core ML speech models on the Neural Engine (Parakeet TDT v2/v3, ...).
        // Speech recognition only: no traits turns off FluidAudio's text-to-speech
        // (whose bundled pronunciation data derives from GPL espeak-ng output),
        // speaker diarization and its prebuilt Rust text normalizer, none of which
        // Hark uses. Needs tools 6.2 (FluidAudio's Package@swift-6.2.swift).
        .package(url: "https://github.com/FluidInference/FluidAudio.git", from: "0.18.3", traits: []),
        // Local LLM cleanup on the GPU via MLX.
        .package(url: "https://github.com/ml-explore/mlx-swift-lm", .upToNextMajor(from: "3.31.3")),
        // Direct dependency only for Memory.cacheLimit / Memory.clearCache().
        .package(url: "https://github.com/ml-explore/mlx-swift", from: "0.29.1"),
        .package(url: "https://github.com/huggingface/swift-huggingface", from: "0.9.0"),
        .package(url: "https://github.com/huggingface/swift-transformers", from: "1.3.0"),
        // In-app updates from the appcast (see docs/distribution.md).
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.10.1"),
    ],
    targets: [
        // Pure Foundation logic (rules, prompts, settings, history). No Apple-only
        // frameworks, so it builds and tests anywhere Swift runs.
        .target(
            name: "HarkCore",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "Hark",
            dependencies: [
                "HarkCore",
                .product(name: "PhononCoreML", package: "phonon-coreml"),
                .product(name: "FluidAudio", package: "FluidAudio"),
                .product(name: "MLX", package: "mlx-swift"),
                .product(name: "MLXLLM", package: "mlx-swift-lm"),
                .product(name: "MLXLMCommon", package: "mlx-swift-lm"),
                .product(name: "MLXHuggingFace", package: "mlx-swift-lm"),
                .product(name: "HuggingFace", package: "swift-huggingface"),
                .product(name: "Tokenizers", package: "swift-transformers"),
                .product(name: "Sparkle", package: "Sparkle"),
            ],
            // Plus Jakarta Sans (interface) and Fraunces (headings, transcripts),
            // registered at launch by `HarkFonts.register()`; the licence texts
            // shown on the Acknowledgements page (`Licenses`, see that page).
            resources: [.copy("Resources/Fonts"), .copy("Resources/Licenses")],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "HarkCoreTests",
            dependencies: ["HarkCore"]
        ),
    ]
)
