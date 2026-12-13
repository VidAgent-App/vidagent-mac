// va-render: renders an edit document with the app's renderer, from the command line.
// Full asset-backed builds (with sounds, video effects, transitions, and LUTs) live in Packages/VideoAgentAssets.
import VideoAgentCore

try await VARenderCLI.run()
