# Contributing to VidAgent Open

Thanks for taking a look. This page says how to build the app, where things are, and what a change needs before it
is ready to merge.

## Building

1. Install Xcode 26 or later and [XcodeGen](https://github.com/yonaskolb/XcodeGen).
2. Run `./scripts/build-mac.sh`, or run `xcodegen generate` and open `VidAgent.xcodeproj` (scheme **VidAgent**,
   destination **My Mac (Mac Catalyst)**).

`VidAgent.xcodeproj` is generated from `project.yml` and is not in git. Run `xcodegen generate` again after adding or
removing a file.

## Tests

The editing rules, the analysis and the renderer live in `Packages/VideoAgentCore`, and so do their tests:

```bash
cd Packages/VideoAgentCore
swift test
```

A change to that package comes with a test. The app target has no test target of its own yet; say in the pull request
how you checked a change to the app.

## Trying the app without touching your projects

Debug builds take two launch arguments that point the library somewhere else:

- `-projectsRoot <folder>` uses that folder instead of `~/Movies/VidAgent Open`.
- `-uiTestLibrary <uuid>` uses a throwaway library in the temporary directory.

## Forks and updates

Signed releases check `https://vidagent.app/open/appcast.xml` for updates (configured by `SUFeedURL` and
`SUPublicEDKey` in `project.yml`). If you distribute a fork of VidAgent Open, change `SUFeedURL` and `SUPublicEDKey`
to your own feed and signing key (or remove the `VidAgentUpdater` target) so copies of your fork do not update from
`vidagent.app`.

## This edition is the Mac app only

There is one layout, the desktop editor (Browser, Player, Inspector, timeline), and one platform, the Mac. A change
keeps it that way:

- no check for which device or screen size the app is on, and no second layout for a narrow or touch screen;
- a tool's panel shows in the Inspector, as a sheet, or in the Browser; the pointer, the keyboard and the menu bar
  are how a person reaches it;
- the core package builds for macOS and Mac Catalyst only;
- the Xcode project builds for **My Mac (Mac Catalyst)** only: `project.yml` makes every iPad and iPhone, device or
  Simulator, ineligible as a destination, and `App/VidAgentApp.swift` stops any other build with an error that says
  why.

## Where things are

- `Packages/VideoAgentCore/Sources/VideoAgentCore/EditDocument.swift` is the edit a project saves (`edit.json`).
  `TimelineCut*.swift` are the editing operations on it, and `Renderer*.swift` draw it.
- `App/UI/TimelineEditor.swift` holds the editor's screen and its model; the `Timeline*.swift` files beside it are
  its panels, and the `MacDesktop*.swift` files are the Mac's layout.
- `App/LocalAI/Tools/` defines the tools an AI can call. A new group of tools is one file there and one line in each
  list in `LocalToolGroups.swift`.
- `App/Offered.swift` says which libraries and features a build has. The lists of effects, filters, text effects and
  sounds in the core package are empty in this repository; fill one and its panel appears.

## License of contributions

VidAgent Open is licensed under the GNU General Public License, version 3 (see [LICENSE](LICENSE)). By opening a pull
request you confirm that:

- the contribution is yours to give: you wrote it, or you have the right to submit it;
- it is licensed under the GNU General Public License, version 3, like the rest of the code;
- you also give VidAgent's copyright holder a perpetual, worldwide, non-exclusive, royalty-free, irrevocable license to
  use, change, sublicense and distribute your contribution under other terms as well, including in editions of
  VidAgent that are not open source.

## Guidelines

- Keep a pull request to one change, and say what you tested.
- Three things draw an edit and must agree: the editor's preview, the renderer, and an AI tool's `render_preview`. A
  change to how something is drawn usually touches the core package, not only the screen.
- Don't commit secrets, signing identities, or media, fonts and models whose license doesn't allow redistribution or
  can't be combined with the GNU GPL version 3. A bundled third-party file comes with its notice (see
  `App/Resources/*/…-NOTICE.txt` and the Credits screen).
- The app uses the network only for what README › Network use lists. A change that adds a request says so in its
  description and adds it to that list.
