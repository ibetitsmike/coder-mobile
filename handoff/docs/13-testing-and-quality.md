# 13. Testing and quality

The promise of this app is "it does what the web does". Tests exist to keep
that promise as both sides change.

## Test layers

| Layer | What it proves | How |
|---|---|---|
| Model decoding | Swift models decode real server payloads | One fixture per wire type, captured from a deployment at the pinned version. Unknown enum values and extra fields must decode. |
| Request building | The app sends what the web sends | For each endpoint in documents 03, 04 and 08: assert method, path, query, headers and JSON body against a golden request. |
| Query cache behaviour | Same invalidations and optimistic updates as the web | For each mutation: given a cache state, assert the optimistic write, the keys invalidated on success, and the rollback on failure. |
| Stream reducer | Stream events build the same message state | Replay recorded event sequences (document 05) through the reducer and compare with the expected message list. Include reconnect and duplicate cases. |
| OAuth2 flow | Discovery, registration, PKCE, exchange, refresh, revoke | Against a stub server implementing document 03, plus one end to end run against a real deployment. |
| View snapshots | Layout at each form factor and text size | Snapshot each screen in `design/screens.json` for iPhone, Duo closed, Duo opened where designed, at default and the largest accessibility size. |
| UI flows | The critical paths work end to end | XCUITest against a seeded development deployment: sign in, open chat, send, answer a question, comment on a diff, stop and start a workspace. |
| Accessibility | VoiceOver, Dynamic Type, contrast | Xcode accessibility audit in UI tests on every screen. |

## Fixtures

Capture fixtures from a development deployment (`./scripts/develop.sh` in
coder/coder) running the pinned commit, with the dashboard open and the
browser's network panel recording:

- Save each JSON response under `Fixtures/<endpoint-id>/<case>.json`.
- Save WebSocket frames for one complete agent turn, one turn with a tool
  error, one with `ask_user_question`, one with a sub-agent, one interrupted
  turn, and one reconnect.
- Scrub tokens, emails and repository contents before committing.

When the pinned commit moves (document 14), re-capture and let the decoding
tests show what changed.

## Trace parity check

Before each release, for the flows below, record the web dashboard's requests
and the app's requests against the same deployment and diff them. Differences
must be on the list of accepted deviations in document 12.

1. Open the Agents list cold.
2. Open a chat that is idle; open a chat that is working.
3. Send a message while idle; send while working (both modes); interrupt.
4. Answer a question; approve a plan.
5. Rename, pin, mark unread, move to project, archive.
6. Open the Git panel, open a diff, add a line comment, press Commit.
7. Create a chat in a project with an attached workspace.
8. Workspaces: list with a filter, start, stop, restart, cancel a build.

## Definition of done for any feature

- Behaviour matches the cited web source. The pull request names the web
  files it mirrors.
- Request, cache and reducer tests exist for new endpoints and events.
- Works in compact and regular layouts, including fold and unfold mid-flow.
- Loading, empty, error and permission-denied states are implemented with
  the web's copy where the web has copy.
- VoiceOver labels, Dynamic Type and keyboard access checked.
- No new custom chrome. Any custom view is listed in document 09.
- Strings are in the string catalog, copied verbatim from the web.

## Continuous integration

- Build and unit tests on every pull request.
- Snapshot tests on a fixed simulator runtime.
- A nightly job runs the UI flows against a deployment built from coder/coder
  `main`, so server changes that break the app are found before a release,
  not after.
- A weekly job runs the contract drift check in document 14.

## Release checklist

1. Minimum supported server version stated in the release notes and enforced
   by the capability check during onboarding.
2. Trace parity check passed.
3. Tested against the oldest supported server version and current `main`.
4. Font licences confirmed (document 12).
5. Privacy manifest lists only what the app uses (no tracking, no analytics
   unless the product owner decided otherwise).
