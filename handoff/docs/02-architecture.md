# 02. Architecture

This document is a recommendation, not a reading of existing code: no iOS code
exists yet. Where a choice is open it says so. Wire behaviour is specified in
documents 03 to 08 and is not negotiable; structure is.

## Platform targets

| Decision | Value | Notes |
|---|---|---|
| Language | Swift 6, strict concurrency | |
| UI | SwiftUI, UIKit only where SwiftUI has no equivalent | Terminal view and the diff text view are the likely UIKit islands. |
| Minimum OS | iOS 26 | Required for the system Liquid Glass tab bar, toolbar and sheet materials the design relies on. Lowering it means losing the native look, which rule 3 of the brief forbids replacing with custom chrome. |
| Devices | iPhone, iPhone Duo (closed and opened) | Layout is driven by size class and window width, never by device model. See document 11. |
| Dependencies | Swift Package Manager only | Keep the list short. Candidates are named below and each is an open decision. |

Verify every SwiftUI API named in this package against the current SDK before
use. Names here are pointers, not a contract.

## Module layout

One Xcode app target and local Swift packages. Feature packages depend on core
packages, never on each other.

```
CoderApp (app target: composition root, scenes, deep links)
  Features/
    OnboardingFeature     deployment URL, capability check, sign-in, opt-ins
    AgentsFeature         list, filters, search, chat actions, sharing
    ConversationFeature   history, stream state, rendering, composer
    PanelFeature          Git, diff viewer and comments, terminal host
    ProjectsFeature       list, page, create and edit, access
    WorkspacesFeature     list, filter, actions, detail, build log
    SettingsFeature       account, deployment, agents settings, device
  Core/
    CoderAPI              typed REST client, request builders, error envelope
    CoderModels           Codable models mirroring codersdk types
    CoderRealtime         WebSocket and one-way event stream clients, backoff
    CoderAuth             discovery, client registration, PKCE, token store
    QueryCache            keyed cache with invalidation (see below)
    DesignKit             tokens, fonts, status components, text styles
    MarkdownKit           assistant message rendering
    DiffKit               unified and split diff model and view
    TerminalKit           PTY session client and terminal emulator view
    Preferences           typed UserDefaults mirror of web client-only state
```

## Mirroring the web data layer

The web frontend is built on react-query. Its query keys, invalidations and
optimistic updates are the behavioural contract (documents 04, 06, 07). The app
needs the same three things, so build a small `QueryCache` rather than ad hoc
view-model state:

- **Keys.** One Swift enum whose cases correspond one to one with the query
  keys in `site/src/api/queries/chats.ts` and the workspace query files. Keep
  the same names so a maintainer can grep both codebases.
- **Invalidation.** A mutation declares the keys it invalidates. Copy the list
  from the matching web mutation. Do not invent broader or narrower refetches.
- **Optimistic updates.** Where the web applies an optimistic cache write and
  rolls back on error, do the same write and the same rollback.

Stream events (document 05) write into the same cache, exactly as the web's
stream handlers write into react-query's cache.

State containers are `@Observable` classes isolated to the main actor.
Networking and decoding run off the main actor.

## Networking

- `URLSession` with async and await. One session per signed-in deployment,
  configured with the auth header from document 03. No cookies: set
  `httpShouldSetCookies = false` and an empty cookie storage so behaviour never
  depends on a browser-style session.
- `URLSessionWebSocketTask` for every WebSocket route, with the token in a
  request header. The server ignores OAuth2 access tokens in the query
  string, so the web's query parameter fallback cannot be copied. Document 05
  lists each stream, its direction and its resume rule. Set the maximum
  message size to at least 4 MiB and answer pings.
- Every request carries a user agent of the form `CoderIOS/<version> (<os>)`.
- TLS: system trust only. Deployments with private certificate authorities are
  handled by the user installing the profile on the device. No pinning, no
  "trust anyway" switch.
- Errors decode the codersdk response envelope (document 04, Conventions) into
  one `APIError` type with `message`, `detail`, `validations` and the HTTP
  status. Views show `message` and offer `detail` on demand, as the web does.

## Models and forward compatibility

`reference/types/*.ts` holds the exact wire types at the pinned commit. Swift
models mirror them field for field with these rules:

- Every enum decodes unknown raw values into an `unknown(String)` case. The
  server adds chat statuses, tool names, message part types and stream event
  types over time; an old app must not crash or drop the whole payload.
- Optional and nullable follow the TypeScript declaration exactly.
- Dates are RFC 3339. IDs are UUID strings unless the type says otherwise.
- Each model has a decoding test against a JSON fixture captured from a real
  deployment at the pinned version (see document 13).
- Hand-written models are acceptable for version 1. A generator from the Go
  SDK types is a good later investment and should replace them without
  changing the public shape.

## Authentication and secrets

Specified in document 03. Structurally:

- `CoderAuth` owns discovery, dynamic client registration, the authorization
  session (`ASWebAuthenticationSession`), token exchange, refresh and
  revocation.
- Per deployment the Keychain holds: client registration (client ID and any
  registration token), access token, refresh token, expiry. Items use
  `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly` and are never synced.
- Token refresh is single-flight: concurrent 401s wait on one refresh. The
  server rotates the refresh token on every use and invalidates the previous
  access token at once, so persist the new pair before using it.
- The app registers its own OAuth2 client per install (dynamic client
  registration) because the server keeps one token per client and user.
- "Require Face ID" gates the UI with `LocalAuthentication`. It does not
  change where the token is stored.
- Sign out revokes the token on the server, then deletes local items.

## Client-only state

The web keeps some state in `localStorage` (collapsed sections, last used
model, panel state, drafts). Documents 06 and 07 list every key. `Preferences`
exposes each as a typed property backed by `UserDefaults`, namespaced by
deployment and user ID so two accounts on one device never share state. Use
the web key names as the suffix so the mapping stays obvious.

## Rendering islands that need a decision

| Need | Options | Recommendation |
|---|---|---|
| Markdown in assistant messages | Apple's `swift-markdown` plus a custom SwiftUI renderer; `AttributedString(markdown:)` | `swift-markdown` with a custom renderer. The built-in initializer does not cover tables or fenced code blocks well enough. |
| Code highlighting | A tree-sitter based highlighter; none | Ship without highlighting first, add later behind `MarkdownKit`. |
| Diff view | Custom `UICollectionView` list of lines; SwiftUI `LazyVStack` | `UICollectionView` for large diffs, wrapped for SwiftUI. Line selection and the inline comment editor are specified in document 07. |
| Terminal | SwiftTerm (open source VT emulator); a web view running xterm.js like the dashboard | SwiftTerm, driven by the PTY protocol in document 08. A web view would reuse the dashboard's emulator but brings cookie-based auth problems. |
| Desktop (VNC), Browser | Deferred | See the brief. |

## Navigation

- Root: `TabView` with three tabs (Agents, Workspaces, Settings). On compact
  width the system bar sits at the bottom with New chat as the detached
  accessory. On regular width (opened Duo) the same `TabView` uses the sidebar
  adaptable style so the bar floats at the top. Document 11.
- Each tab owns a `NavigationStack` on compact width and a two-column
  `NavigationSplitView` on regular width.
- Deep links: `coder-ios://chat/<id>`, `coder-ios://workspace/<id>`, and
  universal links for the deployment's own `/agents/<id>` URLs if the
  deployment opts in. Deep links are how a notification opens a chat.
- The OAuth2 redirect uses a private-use URI scheme. Document 03 states what
  the server accepts.

## Background behaviour

iOS suspends the app shortly after it leaves the foreground, and with it every
WebSocket. On return to the foreground:

1. Refresh the token if needed.
2. Refetch the visible queries (the web does this on window focus).
3. Reconnect streams with the resume parameters from document 05.

Do not attempt to keep sockets alive in the background. Notifications while
suspended need server push, which does not exist yet (document 12).

## Observability

- `OSLog` with one subsystem and a category per module. Never log tokens,
  message content or file contents.
- A "Copy diagnostics" action (shown on connection errors and in Settings)
  produces deployment URL, app version, server version, last request path and
  status, and the error envelope.
- Crash and analytics collection is an open decision for the product owner.
  The default is none, because deployments are often air-gapped.

## What lives where when something changes

| Change on the server or web | Touch in the app |
|---|---|
| New field on an existing type | `CoderModels`, fixture, optional UI |
| New enum value (status, tool, part, event) | Falls into `unknown`; add a case and a renderer when designed |
| New endpoint used by the web | `CoderAPI` request builder, `QueryCache` key, feature view model |
| Changed invalidation or optimistic update | The mutation's declaration in the feature package |
| New user-facing string | Localizable strings, copied verbatim |
| New settings section | `SettingsFeature`, following the form pattern in document 10 |

Document 14 describes how to detect these changes.
