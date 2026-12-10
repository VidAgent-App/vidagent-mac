// swift-tools-version: 6.2
// VideoAgentCore: on-device video analysis, timeline engine, and Core Image / Metal renderer.
import PackageDescription

let package = Package(
  name: "VideoAgentCore",
  platforms: [.macCatalyst(.v26), .macOS(.v26)],   // the Mac app (Mac Catalyst) and the command-line tools
  products: [.library(name: "VideoAgentCore", targets: ["VideoAgentCore"])],
  targets: [
    .target(
      name: "VideoAgentCore",
      resources: [
        .copy("Resources/SchibstedGrotesk.ttf"),
        .copy("Resources/SchibstedGrotesk-OFL.txt"),
        .copy("Resources/Fonts"),
        .copy("Resources/VoiceEnhance"),
      ]
    ),
    .executableTarget(name: "va-analyze", dependencies: ["VideoAgentCore"]),
    .executableTarget(name: "va-render", dependencies: ["VideoAgentCore"]),
    .executableTarget(name: "va-timeline", dependencies: ["VideoAgentCore"]),
    .testTarget(name: "VideoAgentCoreTests", dependencies: ["VideoAgentCore"]),
  ],
  swiftLanguageModes: [.v5]
)
