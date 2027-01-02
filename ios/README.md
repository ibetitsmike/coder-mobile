# Coder for iOS

A native iOS client for [Coder](https://github.com/coder/coder) Agents and
workspaces. Chat with agents, review their changes and manage workspaces
from an iPhone or iPad.

To explore without an account, run the app and choose **Try a demo** on
the start page. The demo uses sample data and runs in the app without a server.
Choose **Exit Demo** in Settings to leave. The next demo starts with a
fresh copy of the sample chats and workspaces.

## Without a connection

The chats you open are saved encrypted on the device, so they open at once and
stay readable when the connection drops. The app also saves the first page of
your chats and your own workspaces. For workspaces it saves only what it shows,
never environment variables, scripts or metadata. It keeps up to 100 chats and
50 MB for each account, and deletes a copy 30 days after the server last
confirmed it. The demo saves nothing.

**Keep chats on this iPhone** in Settings is on by default for each account.
Turning it off or signing out deletes the copies at once.

Offline, the app says how old the saved content is. A chat that was running says
**Was working**. You can write a draft, but sending it is off, and so are the
actions that need the server. Search, filters, archived chats and older messages
need a connection. Nothing is queued to run later.

## The lists

In Agents, a blue dot is a chat with something new and a check mark one that is done. The
line below the title has the project, the pull request with its changed lines, and the last
message. **Needs you** in orange is a chat that waits for your answer.

In Workspaces, the button with two bubbles opens the agent chat of a workspace. Swipe a row
or hold it to start or stop the workspace.

## Large windows and external keyboards

In a wide window, drag the handles between panes to resize them. Double-click
or double-tap a handle to reset its width. Hold a chat or workspace row, or
secondary-click it, to open it in another window where supported.

- **Command-K** searches across chats and workspaces. **Command-F** searches the current list.
- **Command-1** to **Command-4** open the places in the order of the bar: Agents, Projects, Automations and Workspaces. Where a deployment has no automations, 3 does nothing and 4 stays Workspaces. **Command-Comma** opens Settings.
- **Control-Command-S** toggles the sidebar. **Option-Command-I** toggles the inspector.
- **Command-N** starts a chat. On a hardware keyboard, Return sends and Shift-Return adds a line. Swap them in Settings > General. On the onscreen keyboard, Return always adds a line.
- **Command-Period** stops the agent. With the transcript focused, Space and Shift-Space page down and up. Command-Down and Command-Up jump to the latest message and the top.

In Terminal, Escape, Control-C and the arrow keys go to the shell.
Command-C copies the terminal selection and Command-V pastes into the terminal.
Other app shortcuts that use Command remain available.

## Requirements

- Xcode 27.2 or later (Swift 6 language mode, strict concurrency)
- iOS 26 or later, on a device or the simulator
- For live use, a Coder deployment with Coder Agents. The app follows
  [this revision of coder/coder](https://github.com/coder/coder/tree/5f61a045ab6c50b93603b520fea62f2911ac232a).

## Build and run

Open `CoderApp/CoderApp.xcodeproj` in Xcode, select the `CoderApp` scheme
and an installed iOS simulator, then choose **Product > Run**.

To build from the command line, run this from `ios/`. Replace
`iPhone 17` with an installed simulator name if needed.

```sh
xcodebuild -project CoderApp/CoderApp.xcodeproj -scheme CoderApp \
  -destination 'platform=iOS Simulator,name=iPhone 17' \
  -derivedDataPath build/DerivedData build
```

### Device builds and TestFlight

- [install.sh](tools/device/install.sh) installs a development build
  (`com.coder.ios`) on an iPhone. See the [local signing example](tools/device/Local.xcconfig.example).
  The script refuses a dirty working tree unless you pass `--dirty`.
- [testflight.sh](tools/device/testflight.sh) archives and uploads the
  TestFlight app (`com.coder.agents`, displayed as Coder.com). It uploads only
  a clean tree at a commit of `origin/main`.
- [feedback.swift](tools/device/feedback.swift) downloads tester feedback.

Set `CODER_BUILD_NUMBER` to a positive integer before running the TestFlight
script. Reserve a number higher than all previously uploaded and pending
builds for the app. Use one sequence across machines and release branches.
The script does not derive a build number from Git or query App Store Connect.

To sign and export to `build/TestFlight/Export/` without uploading, run
`tools/device/testflight.sh --export` from `ios/` with that variable set.

Before a submission to the App Store, decide about "Send feedback" in the account
panel. The app shows it where purchases run in the sandbox and there is no
provisioning profile, which is also true for Apple's reviewers, so they would see it.

The install and TestFlight scripts stamp builds with the short commit SHA.
Settings shows the SHA beside the version, with `-dirty` for a local build with
uncommitted changes. Ordinary Xcode builds omit the SHA.

Builds without the commercial brand fonts fall back to Geist and Geist Mono.
See [Third-party notices](../THIRD-PARTY-NOTICES.md) before distributing files.

### Screen harness

Debug builds render any design screen with bundled sample data and no
network when launched with `-CoderScreen <id>`, where `<id>` comes from
[the screen index](../handoff/design/screens.json). With the Debug app installed
and one simulator booted, run:

```sh
xcrun simctl launch --terminate-running-process booted com.coder.ios -CoderScreen Agents-Chats
```

Release builds compile the harness out.

## Tests

Run these commands from `ios/`. The simulator tests need a
runtime compatible with the selected Xcode version.

```sh
# Core packages, on macOS
swift test --package-path Packages/CoderCore

# UI and feature packages, on a simulator
(cd Packages/CoderUI && xcodebuild -scheme CoderUI-Package \
  -destination 'platform=iOS Simulator,name=iPhone 17' test)
(cd Packages/CoderFeatures && xcodebuild -scheme CoderFeatures-Package \
  -destination 'platform=iOS Simulator,name=iPhone 17' test)

# The app target, hosted in the app on a simulator
xcodebuild -project CoderApp/CoderApp.xcodeproj -scheme CoderApp \
  -destination 'platform=iOS Simulator,name=iPhone 17' test
```

### Check demo behavior

When a feature changes a screen, request, or stream event, try it through
**Try a demo** on the start page. Update the in-process server and sample data in
`Packages/CoderCore/Sources/CoderDemo` alongside the feature. If an action
needs a real deployment, hide it or explain the limitation before submission.

For a new demo action, test the result through the app's client or models:
check that the live view agrees with a fresh read, earlier data is preserved
where expected, and a new demo session starts from the fixtures. Run
`swift test --filter CoderDemoTests` in `Packages/CoderCore` and the hosted
`DemoModeTests` in the app scheme.

## Repository layout

| Path | Contents |
| --- | --- |
| `CoderApp/` | The Xcode project and app target |
| `Packages/CoderCore/` | Models, API client, auth, realtime streams, query cache, notifications, voice, the demo's in-process deployment |
| `Packages/CoderUI/` | Design system and rendering: markdown, diagrams, diffs, syntax highlighting, terminal, skills |
| `Packages/CoderFeatures/` | Feature screens: onboarding, agents, conversation, panels, projects, workspaces, settings |
| `../shared/fixtures/` | Anonymized wire fixtures for tests |
| `../handoff/` | The product and design specification |
| `tools/` | Build scripts for bundled assets and device builds |

The Files page of a workspace is in `WorkspacesFeature/Files`. It talks to the
scripts in `../shared/files`, whose README describes the protocol. The debug
screens `Debug-Files*` show it with sample data.

Saved chats use `CoderAuth/SavedCopies`, `App/CopyAccess.swift`, and `ConversationFeature/Model/ChatCopy.swift`.

The specification starts at `../handoff/README.md`; the behavior and design
documents are in `../handoff/docs/`. `../DECISIONS.md` records the product
decisions made on top of it.

## License

GNU Affero General Public License v3.0, the same as coder/coder. See
`../LICENSE` and `../THIRD-PARTY-NOTICES.md`.
