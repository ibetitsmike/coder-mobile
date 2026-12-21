# Coder Mobile

Native iOS and Android clients for Coder Agents and workspace management. The complete
specification is the handoff package in `handoff/`. Read `handoff/README.md`,
then `handoff/AGENTS.md`, before writing code. Every rule in
`handoff/AGENTS.md` applies here. Paths it mentions (`docs/`, `design/`,
`reference/`, `tools/`) are relative to `handoff/`.

Answers to the "decisions needed before coding" are in `DECISIONS.md`. Its
"Overrides of the handoff" section wins over `handoff/` where they disagree.
Colors come from coder/coder `/agents` (O1), never from the handoff purple.

## Pinned web source

The handoff is pinned to coder/coder commit
`5f61a045ab6c50b93603b520fea62f2911ac232a`. Read it from a local coder/coder
checkout that has that commit (the tools take its path from `CODER_REPO`),
through git objects only, for example:

```
git -C "$CODER_REPO" show 5f61a045ab:site/src/api/api.ts
git -C "$CODER_REPO" ls-tree -r --name-only 5f61a045ab site/src/pages/AgentsPage
```

Never check out, branch, fetch, or write anything in that repository.

## Repository layout

- `ios/CoderApp/`: the Xcode project and app target. Use folder-synchronized
  groups (Xcode 16+ `PBXFileSystemSynchronizedRootGroup`) so adding a Swift
  file never requires a `project.pbxproj` edit.
- `ios/Packages/`: local Swift packages following the module layout in
  `handoff/docs/02-architecture.md`. Core packages that do not import UIKit
  or SwiftUI also build and test on macOS with `swift test`, which is the
  fast inner loop.
- `android/`: the native Android client. See `android/README.md` for Gradle commands.
- `shared/`: wire fixtures, rendering resources and test data used by both apps.
- `tools/`: shared generators. Platform-specific tools live under `ios/tools/`.

## iOS build and test (from `ios/`)

- Toolchain: Xcode 27.2, Swift 6 language mode with strict concurrency.
- App build: `xcodebuild -project CoderApp/CoderApp.xcodeproj -scheme CoderApp -destination 'platform=iOS Simulator,id=<your udid>' -derivedDataPath build/DerivedData build`.
- Unit tests: `swift test` inside each core package, plus the app's test
  scheme on the simulator (see `ios/README.md`).
- A change is done only when the app builds with zero warnings in your code
  and every test passes.

## Design screen harness

Debug builds accept the launch argument `-CoderScreen <id>`, where `<id>` is
an `id` from `handoff/design/screens.json` (for example `Agents-Chats` or
`DuoOpen-Panel`). It renders that screen with bundled fixture data that matches
the design's sample content, with no network access. Launch it with
`xcrun simctl launch <udid> com.coder.ios -CoderScreen <id>` and compare a
screenshot against `handoff/design/screens/*.png`, so every implemented screen
must be reachable this way. Release builds compile the harness out. The
comparison checks layout, type and spacing; colors are checked against O1 in
`DECISIONS.md`, not against the screens.

## Simulators

Never boot, erase, or drive a simulator you did not create. Create your own
with `xcrun simctl create <name> "<device type>"`.

## Commits

Commit after each coherent step with a conventional commit message
(`feat(models): ...`, `test(api): ...`).

## Writing

Do not use em dashes, en dashes, or spaced double hyphens as punctuation in
code comments, strings you author, or notes.
