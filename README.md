# VidAgent Open for Mac

VidAgent Open is a video editor for macOS with a multi-track timeline, on-device analysis and rendering, and a side
panel that lets the AI command-line tools you already use edit the timeline with you. Everything runs on your Mac,
with no account and no telemetry.

## Download

- **VidAgent Open for Mac (free, open source):** Signed, Apple-notarized releases are hosted at
  [vidagent.app/open/download](https://vidagent.app/open/download) (and on
  [GitHub Releases](https://github.com/VidAgent-App/vidagent-mac/releases)). VidAgent Open sits cleanly alongside the
  full VidAgent app using its own app name and folders.
- **VidAgent for Mac, iPhone & iPad (official full edition):** Download the Mac edition at
  [vidagent.app/download](https://vidagent.app/download) and the iPhone & iPad app on the
  [App Store](https://apps.apple.com/us/app/vidagent-ai-video-editor/id6826945616). The official edition adds the
  3,000+ creative library (transitions, effects, looks, motion graphics, caption styles and templates), iPhone and iPad
  editing, cross-device cloud sync, and optional hosted AI.

## What it does

- **Timeline editing.** A main track, overlay tracks, text, stickers and audio lanes. Trim, split, ripple, link and
  group clips; speed, speed curves and velocity ramps; freeze frames, reverse, crop, transform, masks, chroma key,
  blend modes, opacity, motion blur, stabilisation and auto reframe; keyframes with easing curves.
- **Color.** Adjust sliders, HSL, tone curves and color wheels, scopes, adjustment layers, your own saved looks, and
  `.cube` LUT import.
- **Transitions.** Dissolve, Fade to black, Dip to white, Slide, Push and Wipe.
- **Text and captions.** Titles with styles and animations, shapes, and drawing. Captions from speech recognized on
  the Mac, from a script you paste, or from an `.srt` file; export to `.srt`; and transcript editing, where deleting
  words cuts the video.
- **Audio.** Voiceover recording with a teleprompter, audio extraction, noise reduction and voice enhancement
  (DeepFilterNet3), voice filters, ducking, loudness normalisation, beat markers, and text to speech with a voice
  that runs on the Mac.
- **Background removal.** Automatic tracked cut-outs with refined edges (EdgeTAM + EdgeMatte), and a brush with object
  tracking for custom selections.
- **Export.** Up to 4K, with HDR, plus GIF, audio only, cover images, and a range of the timeline.
- **Projects.** A library with folders and a 30-day Trash, your own templates, and `.vaproj` archives for moving a
  project between Macs.
- **AI editing, on your terms.**
  - **AI Edit** runs the Claude, ChatGPT, Gemini or Grok command-line tool installed on your Mac, signed in with your
    own account, and gives it tools to inspect and edit the open timeline. Every change is one Undo away.
  - **Use from other apps** adds VidAgent Open as an MCP server to the desktop AI apps you pick.
  - **Automation Server** is an MCP endpoint on `127.0.0.1`, protected by a token kept in the Keychain. It is off until
    you turn it on in Settings.

## What isn't in this repository

- **Asset packs.** The video effect, filter, text effect, sticker and sound effect libraries, extra transitions and
  preview media are not included. The lists for them in `Packages/VideoAgentCore` are empty, and the app hides a
  panel whose library is empty. You can import your own media, audio and LUTs.
- **The motion runtime.** Styled word-by-word caption templates and motion graphics are drawn by a runtime that is
  not part of this repository (the app looks for a `MotionRuntime` folder in its bundle). Without it, Auto captions
  makes plain captions, drawn the same way as typed ones.
- **The Google Fonts catalog.** Open-licensed fonts are bundled (a 98-family web-font library and about 75 more title
  and caption families); the larger downloadable catalog is not.
- **Background removal models.** The compiled Core ML weights for object tracking (`EdgeTAM`) and edge matting
  (`EdgeMatte`) are downloaded on first use rather than committed to git (`App/EdgeTAMModels.swift` and
  `App/EdgeMatteModels.swift` pin every file by size and SHA-256). `scripts/convert-edge-matte.py` reproduces
  `EdgeMatte.mlmodelc` from Matting Anything 2's published files.
- **The iPhone and iPad app.** This repository builds the Mac app only.
- **Anything that needed an account or cloud backend**: sign-in, cloud rendering and storage, AI image, video and
  voice generation, and publishing.

If you want the 3,000+ asset library, styled motion-graphics captions, iPhone & iPad app, cross-device sync, or hosted
AI, get the official [VidAgent for Mac](https://vidagent.app/download) or
[VidAgent on the App Store](https://apps.apple.com/us/app/vidagent-ai-video-editor/id6826945616).

## Where your files go

| What | Where |
| --- | --- |
| Projects (media, the edit, renders) and the Trash | `~/Movies/VidAgent Open` |
| Exported videos, GIFs, audio and covers | `~/Downloads/VidAgent Open` |
| Downloaded models, your fonts and looks, AI Edit chats | `~/Library/Application Support/com.vidagent.open` |
| Caches (waveforms, thumbnails, preview copies) | `~/Library/Caches/com.vidagent.open` |

## Network use

VidAgent Open has no account and sends no analytics or telemetry. It uses the network only for these:

- **Updates.** Signed releases use [Sparkle](https://sparkle-project.org/) to check
  `https://vidagent.app/open/appcast.xml` for new versions and download updates from `https://vidagent.app/open/download/`.
  Every update is verified against the EdDSA public key in `Info.plist`. You can turn automatic update checks off in
  **Settings › General & Performance › Updates**. Debug builds do not load the updater.
- **Models downloaded once.**
  - The text-to-speech voice downloads from Hugging Face after you agree to the download.
  - The object-tracking model (`EdgeTAM`) and background-removal edge model (`EdgeMatte`) download once from
    `https://vidagent.app/smart-matting/…` the first time you use background removal or Smart tracking; every file's
    size and SHA-256 are verified before use.
  - macOS may fetch Apple's own models (speech recognition for a language, photo upscaling) the first time they are used.
- **The AI tools you connect.** Once you have accepted AI Edit's notice, the app looks up which models each
  provider offers when the editor opens and when you open the model picker: through the provider's own tool, or the
  provider's API if your shell has its API key set. What a connected tool sends to its provider is between the tool
  and the provider; the app shows what a tool can see (the timeline's layout, transcripts and the frames it looks at)
  and asks before the first use.
- **Things an edit links to.** A sticker saved with an `https` address is downloaded once, and an HTML graphic that
  references something on the web is fetched by WebKit when it is drawn.
- **Building.** Swift Package Manager downloads the dependencies (MLX, Sparkle and the packages they need) on the
  first build.

The Automation Server and the bridge the AI tools talk to listen on `127.0.0.1` only.

## Requirements

- macOS 26 or later (the on-device voice needs Apple silicon)
- Xcode 26 or later
- [XcodeGen](https://github.com/yonaskolb/XcodeGen)

## Building

```bash
./scripts/build-mac.sh
```

The script generates `VidAgent.xcodeproj` from `project.yml` and builds an ad-hoc signed `VidAgent Open.app` into
`build/DerivedData`. Or run `xcodegen generate`, open `VidAgent.xcodeproj`, pick the **VidAgent** scheme with
**My Mac (Mac Catalyst)** as the destination, and press **⌘R**.

This edition is the Mac app only. It is built with Mac Catalyst, and the iPhone and iPad interface is not in this
repository.

The core package builds and tests on its own:

```bash
cd Packages/VideoAgentCore
swift build
swift test
```

It also builds three command-line tools: `va-analyze` (reads a clip: speech, pauses, faces), `va-render` (renders an
edit document to a video) and `va-timeline` (applies timeline operations to an edit document).

## Layout

| Path | What it is |
| --- | --- |
| `App/` | The SwiftUI app (Mac Catalyst): the library, the timeline editor, the inspector, export, and the tools an AI calls. |
| `App/LocalAI/` | AI Edit, the local connector and the tool definitions. |
| `LocalAI/` | A native macOS plug-in that runs the AI command-line tools (`VidAgentLocalAI.bundle`) and a small stdio MCP bridge (`vidagent-mcp-bridge`). |
| `Updater/` | A native macOS plug-in that hosts Sparkle (`VidAgentUpdater.bundle`). |
| `Shared/` | The protocol the app and the plug-in share. |
| `Packages/VideoAgentCore/` | The edit document, the timeline's editing rules, clip analysis, and the Core Image / Metal renderer, with their tests. |

## Contributing & Support

- See [CONTRIBUTING.md](CONTRIBUTING.md) for building, testing, and the contribution license terms.
- See [SUPPORT.md](SUPPORT.md) for bug reports and support boundaries.

## License & Trademarks

VidAgent Open is free software, released under the [GNU General Public License, version 3](LICENSE) (`GPL-3.0-only`).

Copyright (C) 2026 VidAgent

You may use, study, change and share it under that license. If you distribute it, a changed version of it, or another
application derived from it (on macOS or any other platform), you must provide the complete corresponding source code
under the same license.

Third-party components keep their own licenses; see **Settings › Help › Credits** in the app and the notices under
`App/Resources/`.

"VidAgent", "VidAgent Open", and the VidAgent icon are trademarks of their owner and are not licensed with the code;
see [TRADEMARK.md](TRADEMARK.md).
