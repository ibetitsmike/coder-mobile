# 10. Screen specifications

One section per designed screen. Each gives the picture, the native structure,
what every element is, the states to build, and where the data and behaviour
are specified. Layout and visuals are decided here. Data and behaviour are
decided by the web frontend and specified in documents 03 to 08; this document
only points to them.

Conventions used below:

- **Design** names the files under `design/`. PNG: `screens/NN-<Id>.png`.
  HTML: `html/<Id>.html`.
- **Behaviour** points to a document and section, for example "06 section 5"
  is section 5 of `06-behavior-list-projects-settings.md`.
- **Native structure** names the SwiftUI building blocks. Component mapping
  for every design class is in document 09.
- "Device-only" marks something with no web equivalent (it exists because
  this is a phone app). "Proposal" marks something that needs server or
  dashboard work that does not exist; all proposals are collected in
  document 12.
- All names, numbers and text content in the pictures are sample data unless
  quoted here as a label.

Screens marked with the same data source must share one view model, not
re-fetch.

---

## Onboarding

Flow: Welcome, Deployment URL, Deployment found (or Can't connect), Sign in
and authorize, Notifications and lock, then the Agents tab. The whole flow is
device-only; its network contract is document 03.

### 01 Welcome

Design: `01-Onboarding-Welcome`.

Purpose: say what the app is and that it needs an existing deployment.

Native structure: plain `VStack` in a `NavigationStack` root. No tab bar.

| Element | Notes |
|---|---|
| Coder wordmark, label "AGENTS FOR iOS" | Logo asset from `design/assets/logos/Logo-white.svg` |
| Headline "Your Agents, Wherever You Are" | `display` style |
| Body copy | As drawn |
| Three sample rows | Static illustration of the three states a user cares about (Working, Error, Pull request open). Not live data. Decorative for VoiceOver except as one summary label. |
| Footnote with lock icon | "This app is a client. Your code, agents, and credentials stay on your deployment." |
| "Connect to a Deployment" | Primary. Pushes screen 02. |
| "What Is Coder?" | Secondary. Opens coder.com/docs in the system browser. |

States: only one. If at least one deployment is already saved, skip this
screen and go to the account switcher or straight into the app.

### 02 Deployment URL

Design: `02-Onboarding-URL`, Duo closed variant `24-DuoClosed-URL`.

Purpose: get a deployment base URL.

Native structure: `Form`-like stack; `TextField` with `.keyboardType(.URL)`,
`.textContentType(.URL)`, autocapitalization and autocorrection off.

| Element | Notes |
|---|---|
| Step label "STEP 1 OF 3" | |
| Title "Where Is Your Deployment?" | |
| URL field with fixed `https://` prefix | The user types a host. Accept a pasted full URL and strip scheme, path, query and trailing slash. Allow `http://` only when the user typed it explicitly, and then show a warning row that the connection is not encrypted. |
| QR button inside the field | Proposal: scans a code shown by the dashboard that contains the deployment URL. Hide until the dashboard can show one. |
| Helper text | As drawn |
| "Recent" list | Device-only: deployments previously signed in on this device, most recent first, with relative last-used text. Tapping one fills the field and continues. Hidden when empty. Swipe to remove. |
| "Continue" | Disabled until the field parses as a host. Runs the capability check (03, discovery and bootstrap) and shows progress inline in the button. |
| "Where do I find this?" | Opens a short help sheet: the address in the browser when using Coder; ask your administrator. |

States: empty, typing, checking (button shows progress, field disabled),
invalid input (inline message under the field), and failure (screen 04).

### 03 Deployment found

Design: `03-Onboarding-Found`. Opened Duo combines 02 and 03:
`28-DuoOpen-Onboarding`.

Purpose: let the user confirm they reached the right deployment before
credentials are involved, and show that sign-in is possible.

| Element | Data |
|---|---|
| Deployment tile: host, "CODER v<version>", "TLS VERIFIED" | Version from build info (03, bootstrap requests). |
| "Deployment is reachable" with round-trip time | Measured on the build info request. |
| "Version supports this app" | Compare with the app's minimum supported version. |
| "OAuth2 sign-in is enabled" with "PKCE" | True when build info reports the OAuth2 provider and the authorization server metadata loads (03 sections 1 and 2.1). The app also needs dynamic client registration: if no client is stored for this deployment, register one now (03 section 2.2). A 403 "Dynamic client registration is disabled on this deployment" is a failed check with its own message. |
| Explanation paragraph | As drawn |
| "Sign In With Coder" | Starts the authorization session (03, authorization request). |
| "Use a Different Deployment" | Back to 02. |

States: each check row can be pending (spinner), passed, or failed. If any
check fails, the primary button is replaced by the matching failure state from
screen 04 and sign-in is not offered.

### 04 Can't connect

Design: `04-Onboarding-Error`.

Purpose: turn a failure into something the user can act on. This is the same
screen as 02 with an error state.

Three failure classes, each with its own message under the field and its own
first row in "What to check":

| Failure | Message | Leading advice |
|---|---|---|
| Network: DNS failure, timeout, TLS error | "Can't reach <host>. <system reason>." | "Connect to your VPN" |
| Reached a server that is not Coder, or build info fails to parse | "<host> does not look like a Coder deployment." | "Check the address" |
| Coder reached, OAuth2 provider off (metadata returns 404) | "<host> does not have OAuth2 sign-in enabled." | "Ask your administrator" naming `CODER_OAUTH2_PROVIDER_ENABLE` (03 section 1) |
| OAuth2 on, client registration refused with 403 | "<host> does not allow apps to register themselves." | "Ask your administrator" naming the dynamic client registration setting (03 section 2.2) |
| Version below minimum | "<host> runs Coder <v>. This app needs <min> or later." | "Ask your administrator" |

The mono line at the bottom shows the last request and its result. "Copy"
copies the diagnostics block described in 02, Observability. "Try Again"
re-runs the check.

### 05 Sign in and authorize

Design: `05-Onboarding-Authorize`.

Purpose: show what the user will see. **The app does not draw this screen.**
It is the system authentication sheet (`ASWebAuthenticationSession`) showing
pages served by the deployment: its login page if the browser session is not
signed in, then the consent page (`site/static/oauth2allow.html`, copy in
`reference/snapshots`).

App responsibilities (03):

- Build the authorization URL with PKCE and state, present the session with
  an ephemeral browser session preference decided by the product owner
  (document 12), and handle the redirect.
- Handle cancel (return to 03 silently), denial ("Cancel" on the consent page
  returns an error parameter: show "Sign-in was cancelled on the deployment"),
  and every error in 03's error table.
- The permission names shown in the picture are placeholders. Because no
  narrower scope reaches chats, the app requests `coder:all` (document 12,
  G3), and the real consent page then shows its full-access sentence instead
  of a list (03 sections 2.4 and 4). The onboarding copy on screen 03 must
  not promise limited access.

### 06 Notifications and lock

Design: `06-Onboarding-Ready`.

Purpose: confirm identity, then ask for the two device permissions with
context.

| Element | Notes |
|---|---|
| Identity row | Avatar, "Signed in as <name>", username and host. From the current user request (03, bootstrap). |
| "Notify me when" toggles | Device-only preferences: "An agent asks a question", "An agent finishes a turn", "A workspace build fails". Blocked on push delivery (document 12). Until that exists, hide this section and show only Security. |
| "Require Face ID to open" | Device-only. Uses the device's biometric name (Face ID, Touch ID, Optic ID). |
| "Continue" | Requests system notification permission if any toggle is on, then enters the app. |
| "Not Now" | Enters the app with everything off. |

After this screen the app runs the permission check for Agents (03,
bootstrap). If the user may not use Agents, the Agents tab shows an empty
state with the web's explanation (06 section 1) and the app opens on
Workspaces.

---

## Coder Agents

### 07 Chats (Agents tab root)

Design: `07-Agents-Chats`, Duo closed `25-DuoClosed-Chats`, Duo opened leading
pane in `29-DuoOpen-Chats`.

Behaviour: 06 sections 2, 3 and 4. Endpoints: 04 "Chats", stream 05
"`/api/v2/chats/watch`".

Native structure: `NavigationStack` root with large title "Agents";
`List(.insetGrouped)`; `.refreshable`; tab bar with the detached New chat
button.

| Element | Notes |
|---|---|
| Account pill (avatar and host) | Opens the account and deployment switcher (screen 17's top group as a sheet). |
| Search button | Opens the search experience described in 06 section 4 ("Search chats...", with the note "Message content is indexed periodically"). Use `.searchable` presented from the button. |
| Filter button | Presents the web's "Filter agents" options as a sheet with a `Form`: "PR status", "Chat status", "Source", "Unread", "Active" or "Archived", "Reset filters". Show a badge on the button when any filter is set. |
| Segmented control: All, Unread, Open PR, Working | Device-only shortcut to three filter settings the web has ("Unread", "PR status" Open, "Chat status" Working). Each maps onto the same filter state as the sheet; it is not a second filter system. |
| Section "Pinned" | Pinned chats in the stored pin order. Reordering uses the list's edit mode drag handles and writes the same order the web writes (06 section 5). |
| Section "Projects" with "See all" | Horizontal row of project chips (letter tile, name, chat count). The web shows collapsible project folders in the sidebar; on a phone the folder opens as the project page (screen 16). "See all" pushes screen 15. |
| Section "Shared with you" | Not in the picture; same row style. The default list request is `q=archived:false source:created_by_me`, so this section stays empty until the "Source" filter includes "Shared with me" (06 sections 2.1 and 2.4). Do not fetch shared chats separately. |
| Date sections ("Today", "Yesterday", "Past 7 days", "Older") or status sections | Per the "Grouped by" preference (06 section 2). The grouping choice lives in the filter sheet. |
| Row | See below. |
| New chat button | Presents screen 09. |

Row anatomy, leading to trailing (06 section 3 is the rule set):

1. Leading glyph: always the chat status (06 section 3.2). A pull request
   never replaces it.
2. Line 1: title, one line, truncating.
3. Line 2: the pull request state icon when the chat has pull requests (one
   icon by state when there is exactly one, a count and a generic icon when
   there are several), then the subtitle, one line. Subtitle precedence is
   error reason, "<model> streaming…", last turn summary, model name (06
   section 3.4, including the stale-summary rule). Error subtitles use
   `warning`.
4. Trailing column: relative time in the web's short format ("now", "5m",
   "3h", "2d"), replaced by the unread dot when `has_unread` is true (06
   section 3.5). Under it, the diff stat (`+N` in `positive`, `-N` in
   `warning`), shown only when the chat has exactly one pull request entry
   with a URL and non-zero counts (06 section 3.3). The web draws the diff
   stat on line 2; the design moves it to the trailing column. A people icon
   marks a shared chat (06 section 3.6).
5. Sub-agents: a disclosure chevron on parent rows; children indent one level
   (06 section 2.6).

Interactions: tap opens the conversation; long press opens the context menu
(screen 08); swipe actions (screen 08).

States: loading (redacted placeholder rows), empty ("No chats yet" with a New
chat button; "No archived chats" in the archived view), filtered empty with
"Reset filters", error with retry, offline banner when the watch stream is
disconnected.

### 08 Chat actions

Design: `08-Agents-ChatActions`.

Behaviour: 06 section 5 (every action, its enablement, confirmation, request
and optimistic update) and section 6 (sharing).

Native structure: `.contextMenu` with a preview of the row; `.swipeActions`.

Context menu, in order, with the web's labels:

| Item | Notes |
|---|---|
| "Mark as unread" or "Mark as read" | |
| "Pin agent" or "Unpin agent" | |
| "Rename chat" | Presents an alert or small sheet with a text field and the generate-title button the web has. |
| "Move to project" or "Remove from project" | Presents a project picker sheet. |
| "Share chat" | Presents the sharing sheet (06 section 6): members and groups with roles, "Add member", "Copy link". On the web this is a top bar button; here it is also in the menu because the top bar has less room. |
| "PR #N" | One per linked pull request. Opens in the system browser. |
| "Copy branch", "Copy ID" | The web groups these under "Copy". Use a submenu when both are present. |
| "Archive agent" or "Unarchive agent" | Disabled while the agent is busy, with the web's hint "Interrupt or wait for the agent to finish first." |
| "Archive & delete workspace" | Destructive role. Confirmation dialog with the web's copy. |

Swipe actions (device-only affordance for the same requests): trailing swipe
shows Archive (full swipe commits) and Pin. Leading swipe shows Mark as
unread or read.

The same menu is the conversation's "Open agent actions" toolbar menu.

### 09 New chat

Design: `09-Agents-NewChat`.

Behaviour: 06 section 8 (what the page loads, selectors, defaults, the create
request) and 07 section 3 (composer rules).

Native structure: full-screen cover with its own `NavigationStack`, title
"New chat", close button.

| Element | Notes |
|---|---|
| "Runs in" group | Rows for Project and Workspace, each a `Picker` or a pushed picker. An Organization row appears above them only when the user belongs to more than one organization. |
| Project row | Options from the projects list; "No project" allowed. The web deliberately does not remember the last project (06 section 8.3). |
| Workspace row | Default "None attached": attaching is optional and the agent creates a workspace itself when it needs one. The row opens the web's "Attach workspace" picker (06 section 8.4): the user's own workspaces, search placeholder "Search workspaces...", empty text "No workspaces found", workspaces from another organization disabled with "Chat and workspace must be in the same organization", selecting the selected one again clears it. The last selection is remembered (`agents.selected-workspace-id`). On the web this lives in the composer's plus menu. Project templates have no UI in the web at the pin, so nothing here derives from a project. |
| Prompt | Multi-line `TextEditor`, placeholder "Ask Coder to build, fix bugs, or explore your project...". Focused on appear. |
| Attachment chips | One per attached file with a remove button. |
| "Plan first" | Toggle chip. Sends what the web sends (07 section 3). |
| Model menu | Sources, grouping and default resolution per 06 section 8.5 and 07 section 3.9. The chosen model is not persisted between chats; only the reasoning effort per model is. |
| "MCP" menu | Server checklist with the web's defaults and a link "Manage MCP connections" (07 section 3.8). Connecting a server that needs OAuth2 cannot be done in the app yet (document 12). |
| Attach button | System pickers: Photos, Files, Camera. Limits and types per 07 section 3. |
| "/" button | Opens the skills menu (Personal, Project, Workspace, Organization). Typing "/" at the start of a line does the same. |
| Voice input | Deferred: the system keyboard's dictation covers it. Hide the button in version 1. |
| Send | Enabled when the prompt is not empty. Creates the chat and replaces the cover with the conversation. |

States: loading selectors, no models available (web's message), create failed
(keep the draft, show the error envelope's message), spend limit reached if
the web shows one (07 section 3).

### 10 Conversation

Design: `10-Agents-Conversation`, Duo closed `26-DuoClosed-Conversation`, Duo
opened detail pane in `29-DuoOpen-Chats`.

Behaviour: 07 sections 1 (load), 2 (stream state machine), 3 (composer), 4
(messages), 5 (tools), 6 (top bar), 9.4 (read marking: the server marks the
chat read when the stream connects and disconnects, so open the stream only
while the conversation is on screen). Wire: 04 "Messages",
"Turn control", "Queue"; 05 chat stream.

Native structure: pushed view; principal toolbar item with title and status
subtitle; `ScrollView` with `LazyVStack` anchored to the bottom; composer in
`safeAreaInset(edge: .bottom)`.

| Element | Notes |
|---|---|
| Title | Chat title, one line, followed by the shared icon when the chat is shared. Rename is the "Rename chat" dialog from the actions menu; there is no inline title editing (07 section 6.1). |
| Subtitle | Status label in its status color, then the attached workspace's name. On the web the workspace is a pill in the composer's badge row, not in the top bar (07 section 6.2); the design moves it to the subtitle because the phone composer has no room. The pill's states, labels and menu are in 07 section 6.2. Tapping the subtitle opens that menu. |
| Panel button | Opens the right panel (screen 12). Shows selected state on regular width when the panel is open. |
| Actions button | The chat actions menu (screen 08). |
| User message | Trailing bubble. Long press: "Copy message", "Edit message" (07 section 4). |
| Assistant text | Full width, no bubble, Markdown rendered. |
| "Thinking" row | Collapsed disclosure with duration; expands to the reasoning text. Default per the "Thinking display" setting. |
| Step group | When "Collapse assistant steps" is on, consecutive tool steps collapse into one row ("14 steps · 6 files changed" in screen 11). |
| Tool card | One per tool call: icon, monospaced primary input, trailing status (badge, diff stat, or chevron), expandable body. Per-tool content in 07 section 5. Unknown tools use the generic card: tool name, raw JSON input and output. |
| File edit card | Tapping opens the diff for that file (screen 13). |
| Working row | Spinner and the current activity, at the end of the thread while the status is Working. |
| Reconnect callout | "Reconnecting in…" and "Retrying in…" rows per 07 section 2. |
| Scroll to bottom | Floating icon button, accessible name "Scroll to bottom", shown when scrolled up (07 section 1.6). |

Composer:

| Element | Notes |
|---|---|
| Queued messages | Rows above the text field in the web's two groups, "Next step" (steer) then "After turn" (queue). Row actions in the web's order: "Edit", "Send now" (After turn rows only), "Remove from queue". Badges "Editing" and "Waiting", the pending-row state and the permission rules are in 07 section 3.3. On touch the actions are a swipe and a context menu on the row. |
| Pending line comments | Chips above the text field after commenting in the diff (screen 13). |
| Text field | Placeholder "Type a message...". Grows to about six lines, then scrolls. |
| More options (+) | Menu: "Attach file", "Plan first", "Attach workspace", MCP servers. |
| Model menu | As screen 09. |
| Context usage | "CTX N%" in `meta` style; tapping shows the web's tooltip text ("Context usage", "Estimated context usage") and the compaction information (07 section 3). |
| Send or Stop | Idle: send arrow. Busy with an empty field: stop square, label "Stop"; after tapping it shows "Interrupting…" (07 section 3.4). Busy with text typed: a tap is "Send during turn", which sends with no `busy_behavior` (the server default is steer). A long press opens the web's two-item menu, "Send during turn" and "Send after turn"; the second sends `busy_behavior: "queue"` (07 section 3.3). |
| Return key | On the software keyboard Return always inserts a newline: the web never sends on Enter with a touch pointer (07 section 3.2). With a hardware keyboard, follow the user's `agent_chat_send_shortcut` preference, and Return on an empty composer promotes the head of the queue as the web does. |

States: loading history, empty chat, paginating older messages, stream
disconnected, error status (banner with the error reason and the web's retry
affordance), archived chat (composer replaced by "Unarchive agent").

### 11 Agent asks a question

Design: `11-Agents-NeedsInput`.

Behaviour: 07 section 5.7 (`ask_user_question`) and 5.8 (`propose_plan`).

This is the conversation when the agent's last step was a question. It is the
screen a notification would open.

Important: a question does not put the chat in the `requires_action` status.
The turn ends normally, the chat is Idle (`waiting`) and unread, and the
answer is an ordinary message. `requires_action` belongs to a different
feature (client-executed dynamic tools) for which the web has no interface
(07 section 2.9); the app only displays that status label.

| Element | Notes |
|---|---|
| Subtitle | The real chat status, normally "IDLE". |
| Plan card (`PLAN.md`) | For `propose_plan`: collapsed card that opens the plan as a sheet with "Implement plan" and "Copy plan" (07 section 5.8). |
| Question card | Accent-outlined card. Line "Asking: {question}". Options as a single-select list with the first option preselected. An "Other" option with the description "Share a different answer." is always appended and reveals a text field (placeholder "Describe another answer") that must not be blank. Button "Submit", then "Submitting..." while pending. |
| Several questions | A wizard, one question at a time: "Question {i} of {n}", "Back", "Next", and "Submit" on the last step. |
| Composer | Unchanged ("Type a message..."). Typing a normal message instead also counts as the answer. |

Rules, all from 07 section 5.7:

- There is no multiple selection.
- The form is interactive only when the tool call is complete, nothing is
  streaming, it is the latest question with no user message after it, and a
  send is possible. Otherwise the options are shown disabled.
- "Submit" sends `POST /api/v2/chats/{chat}/messages` with one text part. The
  text is the chosen option's label, or `Other: {text}`; for several
  questions, one line per question in the form `{i}. {header}: {answer}`.
- After the answer is stored the card reads "Asked: {question}" with no
  options, and the answer appears as the next user bubble.
- Failure shows the error message or "Failed to submit your answer." under
  the form.
- Fallback copy for missing fields and the running, empty and error states
  are listed in 07 section 5.7.

The design draws a "QUESTION" label above the question line. Keep it as a
visual label only; the accessible text starts with "Asking:".

### 12 Panel: Git

Design: `12-Agents-PanelGit`, Duo opened `30-DuoOpen-Panel`.

Behaviour: 07 section 7. Wire: 05 "`/api/v2/chats/{id}/stream/git`", 04
"Diff".

Native structure: compact, `.sheet` with `[.large, .medium]` detents and its
own `NavigationStack`; regular, the trailing pane of the conversation. First
row is a segmented `Picker`: "Summary", "Git", "Terminal". The "+" button is
the "Add panel" menu (screen 14).

| Element | Notes |
|---|---|
| Branch header | Branch name in `code` style, repository and ahead count in `meta`. "Refresh" button sends the web's refresh. When several repositories are present, this is a repository picker. |
| View switcher | Segmented: "Working", "Branch", "PR #N" (the web's three views). Counts are the number of changed files. The pull request segment is absent when there is none. |
| Pull request row | State label ("Draft pull request", "Pull request open", "Pull request merged", "Pull request closed") and "View PR", which opens the system browser. |
| File list | Section header with total `+` and `-`. Rows: change badge (A, M, D, R), file name in `code`, directory in `meta`, per-file diff stat, chevron. Tapping opens screen 13. |
| "Commit" | Per repository. It calls no endpoint and does not run git. It inserts the web's fixed prompt (full string in 07 section 7.4) into the composer, dismisses the sheet on compact, and focuses the composer. The explanatory footer under the button is device-only copy. |
| "Unified diff" or "Split diff" | In the diff screen's options menu. Split is offered only on regular width. |

States: no workspace attached yet (the web's empty copy), git stream
connecting, no changes, stream error with retry.

"Summary" tab: specified in 07 section 7. No visual design exists; build it
as an inset grouped list of the fields the web shows, in the web's order.

### 13 Diff and line comments

Design: `13-Agents-Diff`; inline version in `30-DuoOpen-Panel`.

Behaviour: 07 section 7, inline diff comments.

Native structure: pushed inside the panel's stack on compact; inline in the
panel on regular. `DiffKit` view.

| Element | Notes |
|---|---|
| Title | File name in `code`, directory and diff stat as subtitle. |
| Next file button | Moves through the changed files in list order. |
| Options menu | "Unified diff", "Split diff" (regular width only), wrap lines. |
| Hunk header | `infoText` on a tinted band. |
| Lines | New line number, sign column, content. Added and removed lines tinted. Horizontal scroll when wrap is off. |
| Line selection | Tap a line to start a comment on it. Drag across the line number gutter, or tap a second line, to select a range if the web supports ranges (07 section 7). The selected lines get an accent leading rule. |
| Comment editor | Appears under the selection: label "COMMENT ON LINE N", text area with placeholder "Add a comment...", "Cancel", "Add to Message". |
| Pending bar | "N comment(s) will go in your next message" with "Review", which returns to the conversation with the comments shown as chips above the composer. |

Rule: "Add to Message" does not call the server. It inserts into the chat
input what the web inserts: a structured `file-reference` part plus plain
text (07 section 7.4 has the exact shape). The user sends when ready and
may add their own words. Removing a chip removes that inserted text.

### 14 Panel: Terminal and more

Design: `14-Agents-PanelTerminal`.

Behaviour: 07 section 7 (Terminal, Add panel) and 08 (terminal connection).

| Element | Notes |
|---|---|
| Terminal tabs | Capsule buttons, one per terminal, plus "New terminal tab". |
| Terminal view | `TerminalKit`. Connects with the PTY protocol in 08. Resizes on rotation, fold and detent change. |
| Extra keys row | Device-only: esc, tab, ctrl (sticky modifier), arrows, and a keyboard show or hide button. Shown above the software keyboard as an input accessory and at the bottom of the panel when the keyboard is hidden. |
| "Add panel" menu | "Browser", "Desktop", then one item per forwarded port. Version 1: Browser and ports open the system browser at the URL the web would load (08, apps and ports); "Desktop" is hidden unless implemented, and in any case only when the deployment has the `chat-virtual-desktop` experiment; "Debug" is omitted. |

States: workspace not running (offer "Start workspace", linking to the
workspace action in 08), connecting, disconnected with reconnect.

### 15 Projects

Design: `15-Agents-Projects`; Duo opened leading pane in
`31-DuoOpen-Project`.

Behaviour: 06 section 7. Endpoints: 04 "Projects".

Native structure: pushed `List(.insetGrouped)`, large title "Projects",
toolbar "+" for "New project".

| Element | Notes |
|---|---|
| Intro line | Device-only copy explaining projects. |
| Sections | One per organization the user has projects in; then "Shared with you". |
| Row | Letter tile (first letter of the name, color derived from the project ID; the web's project icon is an emoji, which the design replaces with a tile: see document 12), name, description, chat count, and a status badge when chats in the project are working or require action. |
| "New Project" | Presents the create form: every field and validation rule from 06 section 7 ("Create project"). |

States: empty ("Create project" call to action), loading, error.

### 16 Project

Design: `16-Agents-Project`; Duo opened `31-DuoOpen-Project`.

Behaviour: 06 section 7.5 (page), 7.6 (instructions), 7.7 (skills), 7.8
(delete), 7.9 (members), 7.10 (creating a chat in a project).

The web page is one scrolling column with no tabs: header, an inline
composer, then the chats and a "Details" block.

| Element | Notes |
|---|---|
| Header | Tile, name, description. The actions button ("Project actions") holds "Edit project" and "Delete project", each shown by permission. The design shows "Edit project" as a toolbar button; make it a menu when both actions are available. |
| "New Chat in Project" | The web has an inline composer here. On a phone it is a button that opens screen 09 with the project preselected; on regular width, use the inline composer as the web does. The request is the same (06 section 7.10). |
| Chats | Query: `GET /api/v2/chats` with `project_id`, `limit=50`, `q=archived:false`. Sections "Pinned" (the viewer's own pinned chats) and "Chats". The web's project rows show status icon, title, pull request icon, an optional cost badge and the owner's avatar, with no subtitle, time or unread dot. The design draws them like the main list rows; follow the web's content and add the owner avatar. Empty text: "No chats yet. Every chat will leverage the same settings and history." |
| Setup: "Instructions" | Pushes the instructions editor (06 section 7.6). |
| Setup: "Project skills" | The web's "Skills" row: "None", "1 skill" or "{n} skills", with ", {k} disabled" when some are disabled. Opens the project skills list (06 section 7.7). |
| Setup: "Manage access" | Members and groups (06 section 7.9). There is no client-side experiment check: hide the row when the project ACL request returns 403, as the web does. |
| Details (not drawn) | Add rows "Project owner", "Created" and, when the deployment shows organizations, "Organization", with the web's value rules (06 section 7.5). |

Project templates and project memories have server routes and types but no
interface in the web at the pin. Do not build them.

On regular width, Chats and Setup sit side by side, as on the web.

### 17 Settings (tab root)

Design: `17-Agents-Settings`.

Behaviour: 06 section 9 for the "Agents" group; the rest is device-only.

Native structure: `List(.insetGrouped)`, large title "Settings".

| Group | Rows |
|---|---|
| Account | Identity row (avatar, name, username and host, "Connected" badge that reflects the watch stream). "Switch deployment" (saved deployments, add another: returns to screen 02). "Sign out and revoke token" (destructive, confirmation, then 03 revocation). |
| "Agents · synced with your deployment" | One row per user-level section the web has, with the web's names: "General", "Agents", "Skills", "MCP connections", "Compaction", "Secrets (API keys)". Sections the deployment does not offer are hidden (06 section 9 explains which are feature dependent). "Manage agents" (the admin link) opens the dashboard and is shown only to users who see it on the web. |
| "This iPhone" | "Notifications" (the toggles from screen 06), "Require Face ID", app version, "Copy diagnostics", acknowledgements. |

### 18 Settings: General

Design: `18-Agents-SettingsGeneral`.

Behaviour: 06 section 9, "General".

This screen is the pattern for every settings section: a `Form` whose
controls map one to one onto the web's controls for that section, saved with
the web's endpoint, using `Toggle`, `Picker(.menu)`, and pushed text editors.

| Control | Web setting (06 section 9.1) |
|---|---|
| Personal instructions | "Personal instructions", help "Applied to all your conversations. Only visible to you.", placeholder "Additional behavior, style, and tone preferences". `GET` and `PUT /api/v2/chats/config/user-prompt`. Buttons "Clear" and "Save" appear when the text differs from the saved value. |
| "Thinking display" | "Auto" (default), "Preview", "Always expanded", "Always collapsed". User preference `thinking_display_mode`. |
| "Shell output display" | "Auto" (default), "Always expanded", "Always collapsed". User preference `shell_tool_display_mode`. |
| "Code diff display" | "Auto" (default), "Always expanded", "Always collapsed". User preference `code_diff_display_mode`. |
| "Collapse assistant steps" | Switch, default off. User preference `collapse_assistant_steps`. |
| "Require Command-Return to send" | The web's "Require Cmd/Ctrl+Enter to send messages" (user preference `agent_chat_send_shortcut`, `enter` or `modifier_enter`). It affects hardware keyboards only: on the software keyboard Return never sends. |
| Not shown: "Chat layout" (full-width) | Browser-only (`localStorage`). Omit. |
| Not shown: "Record debug logs for my chats" | Developer setting, hidden on the web unless allowed. Omit. |

The user preferences are read with `GET /api/v2/users/me/preferences` and each
control writes only its own field with `PUT /api/v2/users/me/preferences`,
then refetches. Use the web's help texts under each control and its failure
messages.

The completion sound and web push toggles that the web keeps on the new-chat
page header (07 sections 9.1 and 9.2) belong under "This iPhone" in screen 17
when their iOS equivalents exist.

Everything drawn on this screen is stored on the server, so the footer text
"These settings live on your deployment" is accurate for all of it.

---

## Workspaces

Behaviour and wire contract for every screen in this group: document 08.

### 19 Workspaces (tab root)

Design: `19-Workspaces-List`, Duo closed `27-DuoClosed-Workspaces`, Duo opened
leading pane in `32-DuoOpen-Workspaces`.

Native structure: `NavigationStack` root, large title "Workspaces",
`List(.insetGrouped)`, `.refreshable`, `.searchable`.

| Element | Notes |
|---|---|
| Query label ("owner:me") | Shows the active filter in the web's query syntax (08, list). Tapping opens the filter sheet. |
| Search | Free text is added to the query the way the web's filter box does. |
| Segmented control: All, Running, Stopped, Failed with counts | Device-only shortcut for the status filter. Counts come from the loaded result. |
| Row | Template tile (first letter of the template name, or the template icon when it is an image URL), workspace name, "<template> · used <relative time>", trailing status badge, and under it a secondary line: "Outdated", dormancy text, or "N agent chat(s)" (from the by-workspace chat lookup in 04). |
| Swipe actions | The primary actions for the row's status from the actions matrix in 08 section 3: for example Stop and Restart when running, Start when stopped, Cancel when building, Retry when failed. |
| Context menu | Screen 21. |

Keeping statuses fresh: the web list has no stream. It polls, every 5
seconds while any workspace is in a transitional state and every 30 seconds
otherwise (08 section 1). Do the same while the list is on screen.

States: loading, empty for the filter ("Reset filter"), no workspaces at all
(explain that workspaces are created from the dashboard, with a link),
error.

There is no "New workspace" button in version 1 (document 01, scope).

### 20 Filter

Design: `20-Workspaces-Filter`.

Native structure: `.sheet` with a `Form`; "Reset", title "Filter", "Done".

Controls map onto the web's filter fields (08, list): Owner ("Me" or
"Everyone", plus the web's user picker for administrators), "Include shared
workspaces", Status (multi-select list with status glyphs), Template,
Organization (hidden with a single organization), and the attributes
"Outdated" and "Dormant".

The footer shows the resulting query string exactly as the web would put it in
its filter box, and a button "Show N Workspaces". Applying sets the list's
query; the sheet does not keep its own state.

### 21 Workspace actions

Design: `21-Workspaces-Actions`.

Native structure: `.contextMenu` with row preview. The same items form the
detail screen's actions menu.

The menu's contents depend on status. Use the actions matrix in 08; the
picture shows a stopped, outdated workspace and a summary for three other
statuses. Labels are the web's: "Start workspace", "Update and start
workspace", "Stop workspace", "Restart workspace", "Update and restart
workspace", "Cancel build", "Retry build", "Download logs…", "Open terminal".

Device-only items: "Attach to a new chat" (opens screen 09 with this workspace
attached) and "Open in dashboard" (system browser, for "Settings", "Change
version…", "Duplicate…", "Delete…").

Updates that need new build parameters cannot be completed in the app. Detect
the condition as the web does (08, actions) and offer "Open in dashboard"
with an explanation instead of failing.

Confirmations use `.confirmationDialog` with the web's copy (08 section 3).

Restart and update are not single requests. The web orchestrates them in the
client: stop, poll until stopped, then start (08 section 3). The app must do
the same and must survive being suspended in the middle: request background
time for the sequence, and on return to the foreground check whether a
restart it began is waiting for its start step. A failure after the stop
leaves the workspace stopped; say so in the error.

### 22 Workspace

Design: `22-Workspaces-Detail`; Duo opened detail pane in
`32-DuoOpen-Workspaces`.

| Element | Notes |
|---|---|
| Title and status badge | Name in `heading`; badge per the status model in 08; template and organization in `meta`. Derived badges (Outdated, Dormant, Unhealthy) appear beside the status. |
| Favorite | Toggles favorite (08, actions). |
| Action buttons | The primary actions for the current status, same matrix as the menu. "Terminal" opens the terminal (08, terminal) full screen and is enabled only when an agent is connected. |
| Schedule row | "Stops at <time>" and remaining time when an autostop deadline exists; "+1 hour" extends it (08, schedule). Hidden when there is no deadline. |
| Agent section | One section per workspace agent, titled with its name and connection state. The metadata tiles are whatever metadata items the template defines (08, agent metadata): the picture's CPU, Memory and Disk are examples, not a fixed set. Render each item as label and value; draw a bar only when the value parses as a percentage or a ratio. |
| "Open" | The agent's apps and listening ports (08). Version 1 opens each in the system browser using the URL rules in 08. |
| "Agent chats here" | Chats bound to this workspace (04, by-workspace lookup). Rows as in screen 07. |

The screen stays live using the web's mechanism (08, single workspace live
data).

### 23 Starting, build log

Design: `23-Workspaces-Build`.

Shown as the detail screen's content while a build is running, and reachable
later from "Build log".

| Element | Notes |
|---|---|
| Status badge with elapsed time | Elapsed since the build's creation. |
| Stage list | The stage names in the picture are illustrative. Real stages come from the build log lines' stage field and the build timings (08, build progress). Show each stage with done, active or pending state and its duration. |
| Build log | Streamed lines (08, build log streaming), monospaced, with time and level. "Follow" keeps the view pinned to the newest line and turns off when the user scrolls up. |
| "Cancel Build" | Destructive style. Enabled when the web allows cancelling (08, actions). |

On success the screen returns to the normal detail. On failure the status
becomes Failed, the log stays visible, and "Retry build" and "Download
logs…" are offered.

---

## iPhone Duo

Every Duo screen is an existing screen in a different layout. Document 11
holds the layout rules; only differences are listed here.

| # | Design | Same as | Differences |
|---|---|---|---|
| 24 | `24-DuoClosed-URL` | 02 | Buttons side by side; shorter. |
| 25 | `25-DuoClosed-Chats` | 07 | Inline title; project chips above Pinned; trailing metadata on one line. |
| 26 | `26-DuoClosed-Conversation` | 10 | Single-row composer. |
| 27 | `27-DuoClosed-Workspaces` | 19 | Inline title; an inline primary action button on each row in addition to swipe. |
| 28 | `28-DuoOpen-Onboarding` | 01, 02, 03 | Two panes; URL entry and capability check merged. |
| 29 | `29-DuoOpen-Chats` | 07 and 10 | Chat list and conversation side by side; top tab bar; share button in the conversation header. |
| 30 | `30-DuoOpen-Panel` | 10, 12, 13 | Conversation and right panel side by side; list hidden; unread count beside the list toggle; diff inline; pending comment chip in the composer. |
| 31 | `31-DuoOpen-Project` | 15 and 16 | Project list and project page; Chats and Setup in two columns. |
| 32 | `32-DuoOpen-Workspaces` | 19 and 22 | Workspace list and detail; actions in the detail header. |

---

## Screens not drawn

These exist in the product or are implied by the flows and have no picture.
Build them from the native patterns already used.

| Screen | Pattern to follow | Specification |
|---|---|---|
| Filter agents sheet | Screen 20 | 06 section 4 |
| Search chats | `.searchable` with results list | 06 section 4 |
| Share chat sheet | Inset grouped list with a member picker | 06 section 6 |
| Rename chat | Alert with text field and generate button | 06 section 5 |
| Move to project picker | Selection list | 06 section 5 |
| Create and edit project | `Form` | 06 section 7 |
| Project instructions, skills, access | Screen 18 pattern | 06 sections 7.6 to 7.9 |
| Settings: Agents, Skills, MCP connections, Compaction, Secrets | Screen 18 pattern | 06 section 9 |
| Model picker | `Menu` on compact, popover on regular | 07 section 3 |
| Skills menu | `Menu` grouped by source | 07 section 3 |
| Plan sheet | Markdown view with two buttons | 07 section 5 |
| Sub-agent conversation | Screen 10, pushed from "View agent" | 07 section 8 |
| Panel: Summary | Inset grouped list | 07 section 7 |
| Account and deployment switcher | Sheet with list | Device-only |
| Full-screen terminal from a workspace | Screen 14 without the panel chrome | 08 |
| Agents not available (no permission) | Empty state | 06 section 1 |
| Session expired | Blocking sheet: "Sign in again" | 03 |
