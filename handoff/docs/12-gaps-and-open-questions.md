# 12. Gaps, deviations and open questions

Everything that is not settled. Read this before estimating or starting.

Sections:

1. Server-side prerequisites and gaps
2. Accepted deviations from the web
3. Design proposals that are not product behaviour today
4. Sample or placeholder content in the designs
5. Decisions needed before coding
6. Decisions that can wait

## 1. Server-side prerequisites and gaps

These come from the source reading in documents 03 to 08. Each row names the
section that has the citations. "Blocks" means the app cannot ship the
feature until it is resolved on the server or by a product decision.

### Sign-in

| # | Fact | Consequence for the app | Source |
|---|---|---|---|
| G1 | The OAuth2 provider is off by default (`CODER_OAUTH2_PROVIDER_ENABLE`). When off, every `/oauth2` and discovery route returns 404. Build info reports `oauth2_provider`. | Blocks sign-in on a default deployment. Onboarding must detect it and tell the user what to ask their administrator. | 03 sections 1 and 7 |
| G2 | Dynamic client registration is off by default. A public client with no secret can only be created through it. Without it, the only clients are administrator-created ones that require a `client_secret`. | Blocks sign-in unless administrators also enable registration. A secret cannot be shipped in an app. Decide whether the product asks for registration to be enabled, or for a server change that lets an administrator pre-create a public client. | 03 sections 2.2 and 7 |
| G3 | No requestable scope covers chats. The Agents permission check is `chat` `create`, and a token narrower than `coder:all` is expected to fail it (inferred from scope enforcement, not tested). | The app must request `coder:all`, and the consent page then says the app gets full access to the account. Test this first. A dedicated chat scope would be a server change. | 03 sections 4 and 7 |
| G4 | One token per client and user. A second sign-in with the same client ID deletes the first token. | Register one client per app install. Never share a client ID across devices. | 03 sections 2.6 and 7 |
| G5 | Refresh tokens rotate on every use and the previous access token stops working at once. | Single-flight refresh, and persist the new pair before using it. A crash in between loses the session. | 03 section 2.7 |
| G6 | OAuth2 access tokens are ignored in the URL query string. | Every WebSocket, including the terminal, sends the token in a header. The web's query parameter fallback cannot be copied. | 03 section 3.2, 05 section 8 |
| G7 | Consent always requires the browser page and a tap on "Allow". Some authorization failures never redirect back. | Treat a dismissed browser session with no callback as "sign-in did not complete" and offer retry. | 03 sections 2.5 and 7 |
| G8 | A redirect URI of the bare form `scheme:path` is rejected. | Use `scheme://host/path`. | 03 section 7 |
| G9 | Sending `resource` binds the token to an audience checked against the access URL. | Omit `resource` or send exactly the issuer value. | 03 section 3.3 |
| G10 | No device authorization grant, no userinfo or introspection endpoint. | Identity comes from `GET /api/v2/users/me`. | 03 section 7 |
| G11 | The minimum server version that contains all of this could not be determined from the checkout used. | Determine it from release tags before setting the app's minimum. | 03 section 1 |

### Streams and chat behaviour

| # | Fact | Consequence for the app | Source |
|---|---|---|---|
| G12 | Opening the chat stream marks the chat read for its owner, on connect and again on disconnect. The client sends no read request. | Open a chat's stream only while its conversation is on screen. Never prefetch streams from the list, a widget or a background task. | 05 section 8, 07 section 9.4 |
| G13 | The chat stream resumes with `snapshot_version` taken from the newest messages page, not with a message cursor. A wrong version is rejected with 400 before the upgrade. | On that 400, reload the newest messages page and reopen. Dedupe is upsert by message ID. | 05 sections 2 and 6 |
| G14 | The chat list watch has no replay. `deleted` means archived, and `created` also fires on unarchive. | Refetch the list after every reconnect and on return to the foreground. Apply the per-event merge rules in 06 section 2.3. | 05 section 3, 06 section 2.3 |
| G15 | The WebSocket library's Origin check could not be read (external dependency). | Do not send an `Origin` header from the app. Verify against a real deployment in M1. | 05 section 8 |
| G16 | The server pings; a client that does not answer within 15 seconds is disconnected. There is no application heartbeat. | Rely on the system WebSocket's pong handling and add read-idle detection. | 05 section 8 |
| G17 | The `requires_action` status and the tool results route exist for client-executed dynamic tools. The web ignores the stream event and never calls the route. | Show the status label only. Do not build a dynamic tool executor. | 07 section 2.9, 04 section 17 |
| G18 | Chat file URLs rely on the session cookie in the web. | Load attachments with the auth header. | 05 section 8 |
| G19 | Retry countdowns use absolute server times compared with the local clock. | Device clock skew changes the countdown. Accept it, as the web does. | 05 section 8 |

### Features with no native path today

| # | Fact | Consequence for the app | Source |
|---|---|---|---|
| G20 | Connecting an MCP server that needs OAuth2 uses a popup window, HttpOnly cookies and `postMessage`. | Blocks "Connect" in MCP connections. The app can list servers and toggle already-connected ones. Show "Connect in the dashboard" for the rest. | 04 section 13, 05 section 8, 06 section 9.4 |
| G21 | The deployment's notifications for chats are web push, subscribed from a browser. Nothing delivers to Apple Push Notification service. | Blocks notifications while the app is not running (proposal P2). Needs a server-side delivery path and a product decision on who operates the push credentials for self-hosted deployments. | 07 section 9.2 |
| G22 | Workspace apps on subdomains authenticate with browser cookies. No native flow was found. | Open apps and ports in the system browser, where the user's dashboard session applies. | 03 section 7, 08 section 4 |
| G23 | Project templates and project memories have routes and types but no web interface. | Out of scope until the web has them. The design's earlier "Templates" row was removed. | 06 section 7, 04 section 17 |

### Workspaces

| # | Fact | Consequence for the app | Source |
|---|---|---|---|
| G24 | Restart and update are orchestrated by the client: stop, poll until stopped, start. | The app runs the same sequence and must survive suspension part way through. A failure after the stop leaves the workspace stopped. | 08 section 3 |
| G25 | The workspace list has no stream. The web polls every 5 seconds during transitions and every 30 seconds otherwise. | Poll only while the list is on screen. | 08 section 1 |
| G26 | Which scope each workspace endpoint needs is not mapped. | Same as G3: anything narrower than `coder:all` is unverified. | 03 section 7 |

### Experimental routes

Routes under `/api/experimental/` can change without notice. At the pin the
app depends on these: projects and their instructions, skills and access (04
section 11), personal and organization skills (04 section 15), the desktop
stream (05 section 5, deferred), debug runs (04 section 16, omitted). Isolate
each behind one function in `CoderAPI`.

### First thing to do

Before any other work, run this against a development deployment with the
OAuth2 provider and client registration enabled: register a client, sign in
requesting `coder:all`, call `POST /api/v2/authcheck` for `createChat`, list
chats, and open the watch WebSocket with the token in a header. This proves or
disproves G1 to G6 and G15 in an afternoon and decides whether the server
needs changes before the app is worth starting.

## 2. Accepted deviations from the web

The rule is to mimic the web. These are the places the app differs on
purpose. Anything not on this list that differs is a bug.

| # | Area | Web | App | Why |
|---|---|---|---|---|
| D1 | Authentication transport | Session cookie set by the dashboard login | OAuth2 access token sent as a header (document 03) | A native app has no dashboard session and must not borrow one. |
| D2 | Client-only state | `localStorage` | `UserDefaults`, namespaced by deployment and user, same key names | No browser storage on iOS. |
| D3 | Refetch on focus | Window focus | App returning to the foreground | Same intent. |
| D4 | Streams in the background | Stay open while the tab is open | Closed when the app is suspended, resumed with the resume parameters | iOS suspends apps. |
| D5 | Diff stat position in a chat row | On the subtitle line | Trailing column under the time | Keeps the subtitle readable at phone width. Same visibility rule. |
| D6 | Project icon | Emoji chosen by the user | Letter tile | The brand guideline forbids emoji in product UI and the design follows it. See open decision Q9: this hides a user-chosen value. |
| D7 | Projects in the list | Collapsible folders in the sidebar | A chip row that opens the project page | Phone width. Same data. |
| D8 | Quick filters | Only the filter popover | A segmented control for the most used filter states, plus the full filter sheet | Fewer taps for the main job. Same filter state underneath. |
| D9 | Swipe actions on rows | None | Archive, pin, read or unread on chats; primary actions on workspaces | Platform convention. Same requests as the menu items. |
| D10 | Share chat entry point | Top bar button | Also in the actions menu | Less toolbar room. |
| D11 | Right panel container | Resizable side panel | Sheet on compact width, sidebar on regular width | Phone width. |
| D12 | Diff comment entry | Hover and click on a line | Tap a line; drag for a range | No hover on touch. The inserted text is identical. |
| D13 | Split diff | Always available | Regular width only | Unreadable on a phone. |
| D14 | Voice input | Composer button | System keyboard dictation | Avoids a second speech path in version 1. |
| D15 | Browser, Desktop, port preview panels | In the panel | Open in the system browser; Desktop hidden | Deferred (document 01). |
| D16 | Debug panel, full-width chat, debug logging settings | Present | Omitted | Developer or desktop-only settings. |
| D17 | Send key | "Require Cmd/Ctrl+Enter to send messages"; on touch pointers Enter never sends | Labelled "Require Command-Return to send" and applied to hardware keyboards only; the software keyboard's Return always inserts a newline | Same stored preference and the same touch rule, with Apple key names. |
| D18 | Workspace create, settings, change version, duplicate, delete | In the dashboard | "Open in dashboard" | Out of scope (document 01). |
| D19 | Updates that need new parameters | Parameter dialog | Explanation and "Open in dashboard" | No parameter forms in version 1. |
| D20 | Terminal extra keys | Physical keyboard | An on-screen row: esc, tab, ctrl, arrows | No such keys on the software keyboard. |
| D21 | Completion sound and web push toggles | On the new-chat page header (07 sections 9.1 and 9.2) | Under Settings, "This iPhone"; push needs G21 | Platform conventions. The web makes no title or favicon changes to mirror. |
| D22 | Attached workspace indicator | A pill in the composer's badge row | Workspace name in the conversation's subtitle; the pill's menu opens from there | The phone composer has no room. |
| D23 | Starting a chat on the project page | Inline composer | A "New Chat in Project" button on compact width; inline composer on regular width | Phone height. Same request. |
| D24 | Project chat rows | Status, title, pull request icon, cost badge, owner avatar | Drawn like main list rows in the design; implement the web's content | The design predates the source reading. The web's content wins. |
| D25 | Send menu while busy | Right-click, or a 500 ms long press on touch | Long press | Same two items. |

## 3. Design proposals that are not product behaviour today

Each needs a product decision and, where noted, server or dashboard work. The
app must work without any of them.

| # | Proposal | Needs | If not done |
|---|---|---|---|
| P1 | QR code scan to fill the deployment URL (screen 02) | The dashboard to display a QR code | Hide the button. |
| P2 | Notification preferences (screens 06 and 17) | Push delivery from the deployment (G21) | Hide the toggles. |
| P3 | Deep link from a web chat to the app | Universal link association served by the deployment | Custom URL scheme only. |
| P4 | "N agent chat(s)" on workspace rows and "Agent chats here" | Nothing new if the by-workspace lookup is cheap enough to call per list (verify cost in 04) | Show it only on the detail screen. |
| P5 | "Attach to a new chat" from a workspace | Nothing new: it preselects the web's "Attach workspace" | none |
| P6 | Capability check screen before sign-in | Nothing new | none |
| P7 | "requires action" count beside the list toggle on the opened Duo | Nothing new: derived from the watched list | none |

## 4. Sample or placeholder content in the designs

Do not implement these literally.

| Where | What is placeholder |
|---|---|
| Consent page (screen 05) | The permission names. The real scope names and what the consent page lists are in document 03. |
| Everywhere | "Jordan Lee", `coder.example.com`, "Example Corp", version "v2.34.0", chat titles, file names, code, counts, times. |
| Model names ("Sonnet 5.5") | The model list comes from the deployment. |
| Workspace detail (screen 22) | CPU, Memory, Disk tiles: agent metadata is template defined. |
| Build screen (screen 23) | Stage names. |
| Terminal and port names (screen 14) | Sample ports and labels. |
| Onboarding step 3 (screen 06) | The three notification categories are a proposal (P2). |

## 5. Decisions needed before coding

| # | Question | Default if nobody answers |
|---|---|---|
| Q1 | Where does the app's code live: its own repository or a directory in coder/coder? | Its own repository, with the contract pin file from document 14. |
| Q2 | Bundle identifier, team, and the redirect URI scheme registered for OAuth2 | `com.coder.ios` and `coder-ios://oauth2/callback`, subject to the redirect URI rules in document 03. |
| Q3 | Minimum iOS version | iOS 26 (document 02). |
| Q4 | Which scopes does the app request? | `coder:all`, because no narrower scope reaches chats (G3). Is a full-access consent acceptable to the product and to customers' security teams, or should a chat scope be added to the server first? |
| Q5 | Should the authorization session share the system browser's cookies (single sign-on with Safari) or be ephemeral? | Shared, so users signed in to the dashboard in Safari are not asked again. Ephemeral is safer on shared devices. |
| Q6 | Minimum supported Coder server version | The first release that contains everything at the pinned commit. |
| Q7 | The app needs both the OAuth2 provider and dynamic client registration enabled, and both are off by default (G1, G2). Is that acceptable, or should the server change (for example a built-in public client for the official app)? | Proceed, with the "Ask your administrator" path in onboarding naming both settings. |
| Q8 | Font licences: may Lay Grotesk and FT System Mono be embedded in an iOS app? | If not confirmed by M0, use Geist for display text and Geist Mono for labels. The type styles in document 09 make this a one-file change. |
| Q9 | Project icons: letter tile (design) or the user's emoji (web)? | Letter tile, per the brand guideline. Revisit if users rely on the emoji to tell projects apart. |

## 6. Decisions that can wait

| # | Question |
|---|---|
| L1 | UI font: Geist (design) or SF Pro (more native, free Dynamic Type metrics). |
| L2 | Light appearance. |
| L3 | Crash reporting and analytics, given air-gapped deployments. |
| L4 | iPad and Mac Catalyst. |
| L5 | In-app Browser, Desktop and port preview panels. |
| L6 | Widgets and Live Activities for a working agent. |
| L7 | Creating workspaces from templates that need no parameters. |
| L8 | Localization. The web is English only at the pin. |
