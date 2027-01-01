---
name: verify-ios
description: Exercise Coder Mobile changes in iPhone and iPad simulators, inspect screenshots and verify the resulting state before handoff.
---

# Verify Coder Mobile on iOS

Start with the test commands in `ios/README.md`. Review delegated diffs and run
checks against the integrated tree, not the delegate's checkout. Use local
agents for independent fixture and regression work when available. Keep a
single owner for each simulator and DerivedData directory.

## Launch and check the build

From `ios/`, choose an installed device and runtime with `xcrun simctl list`.
Create your own device. Record its UDID and use that exact ID for every
command. Repeat on an iPad for regular width. Never target `booted`.

```sh
out=$(mktemp -d "${TMPDIR:-/tmp}/coder-ios.XXXXXX")
udid=$(xcrun simctl create CoderCheck 'iPhone 17')
xcrun simctl bootstatus "$udid" -b
xcodebuild -project CoderApp/CoderApp.xcodeproj -scheme CoderApp \
  -destination "platform=iOS Simulator,id=$udid" -derivedDataPath "$out/dd" build
xcrun simctl install "$udid" "$out/dd/Build/Products/Debug-iphonesimulator/Coder.app"
xcrun simctl get_app_container "$udid" com.coder.ios app
xcrun simctl launch --terminate-running-process "$udid" com.coder.ios -CoderScreen Debug-NewChatOrganizations
```

Stop on failure. If a hosted test reinstalled the app, install the verified
build again. Find other offline routes in `CoderApp/CoderApp/Harness/ScreenHarness.swift`.

## Drive and inspect

Wait for real controls, not just a launch PID. Use Simulator or XCUITest.
For New Chat, keep the keyboard open and tap **Organization: Coder**. Inspect both icons, the fallback
letter and the selected checkmark. Choose **Data Science**, cancel, and check
that the project and attachment remain. Repeat and continue. Verify the new
icon, **No project**, no attachment, the original draft and an enabled
**Send** button. Open the menu again and pick **Research** to check both
responsiveness and the letter fallback.

Use `Debug-NewChatControls` on the closed Duo display (`--display=1` for
screenshots) and on iPad. The sole organization should open a checked menu
before **No project**. With the keyboard open, verify **Add MCPs** stays
beside the model, then enable GitHub and check **1 MCP**. Mic and Send
should stay together on the right, below the chips only when needed.
`Agents-NewChat` adds Plan first and `NewChat-Workspace` adds a workspace.

Also enter **Try a demo** on the start page without `-CoderScreen` to test
the production navigation path. If a chat opens, return to **All chats**
on iPhone. Tap the visible **New chat** button, not the hidden keyboard
shortcut with the same label. The demo has only one organization.

Capture the control, open menu and resulting state separately, changing the
filename for each. Inspect the images at readable scale for clipping, focus,
selection and keyboard overlap. Compare with the design and `DECISIONS.md`.

```sh
xcrun simctl io "$udid" screenshot "$out/menu.png"
```

Check the resulting request or persisted state in tests. Report what was
actually exercised, skips and any uncovered live behavior. Keep logs and
images outside Git. Share only sanitized fixture evidence.

## Cleanup

```sh
xcrun simctl shutdown "$udid"
xcrun simctl delete "$udid"
```

Keep evidence in `$out` until handoff. Remove only your build outputs.
