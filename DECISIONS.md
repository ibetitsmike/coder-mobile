# Decisions

Answers to `handoff/docs/12-gaps-and-open-questions.md` section 5. "Assumed"
means the documented default was taken because nobody has answered yet; the
product owner can overturn it.

| # | Decision | Status |
|---|---|---|
| Q1 | The native clients share this repository. `ios/` and `android/` build independently with resources from `shared/`. | Decided |
| Q2 | Bundle identifier `com.coder.ios`, redirect URI `coder-ios://oauth2/callback`. No signing team: simulator builds only. | Assumed |
| Q3 | Minimum iOS 26. Built with Xcode 27.2 against the iOS 27.2 SDK. | Assumed |
| Q4 | Request `coder:all`. | Assumed |
| Q5 | Authorization session shares the system browser cookies (not ephemeral). | Assumed |
| Q6 | Minimum server version: the first release containing the pinned commit. | Assumed |
| Q7 | Browser sign-in requires the OAuth2 provider and dynamic client registration; onboarding names both settings in the "Ask your administrator" path. Rechecked 2026-12-10: both are still off by default upstream (P28). A pasted session token is the backup and needs neither (O18). | Decided |
| Q8 | Lay Grotesk and FT System Mono are commercial fonts and are not redistributed: the public source has no copy. A build that has them embeds them; otherwise each face falls back to Geist (display) or Geist Mono (labels), resolved per face at launch from what the DesignKit bundle contains. | Decided |
| Q9 | Project icons draw the project's `icon` as the web does: a path such as `/emojis/1f916.png` resolves against the deployment and a full http or https URL is used as it is. The letter tile from the design is the fallback for an empty icon, one that fails to load, and SVG icons, which the app does not draw yet. | Decided |

## Overrides of the handoff

Product owner calls that replace parts of the handoff docs. They win over
`handoff/docs` and `handoff/design` wherever the two disagree.

### O1 Colors follow coder/coder `/agents`, not the handoff palette (2026-11-20)

Drop every purple from `handoff/docs/09-design-system.md` and the design
screens (`accent`, `accentBright`, `accentText`, `avatar`,
`selectedRowBackground`, the purple question card outline, the purple filled
"Submit" button, purple links, tab tint and checkmarks). The app uses the dark
theme tokens of the Coder web app as the `/agents` pages use them. Source:
`site/src/index.css` (`.dark`) and `site/src/pages/AgentsPage` in coder/coder
`main`; re-check them when the web app changes. The screens keep their layout;
only the color changes.

| Web token (dark) | Hex | Use in the app |
|---|---|---|
| `surface-primary` | `#09090B` | Screen background |
| `surface-secondary` | `#18181B` | Cards, composer, sheets, user bubble |
| `surface-tertiary` | `#27272A` | Raised controls, chips, pressed rows |
| `surface-quaternary` | `#3F3F46` | Selected row (web uses it at 50% for the current chat) |
| `border` (`border-default`) | `#27272A` | Card and row borders, separators |
| `border-secondary` | `#3F3F46` | Stronger borders |
| `border-control` | `#71717A` | Radio, checkbox and field outlines |
| `content-primary` | `#FFFFFF` | Primary text, selected radio dot, checkmarks |
| `content-secondary` | `#A1A1AA` | Secondary text, labels such as "QUESTION" |
| `content-disabled` | `#3F3F46` | Disabled text |
| `content-link` | `#61A6FA` | Links and focus rings; the only accent hue for chrome |
| `content-success` | `#21C45D` | Success, open pull requests |
| `content-warning` | `#FDBA72` | Warnings |
| `content-destructive` | `#F87272` | Errors, destructive actions |
| `surface-invert-primary` | `#E4E4E7` | Primary filled button (with `content-invert` `#09090B` text), switch on-state |

Rules taken from the web components:

- Buttons inside cards (question, plan, approvals) are the web `outline`
  variant: transparent fill, `border` outline, `content-primary` text. The
  one primary action on a screen may use the filled `surface-invert-primary`
  button. No colored filled buttons.
- Question options are radio rows: `border-control` ring, a
  `surface-invert-primary` dot when selected. No colored checkmarks or card
  outlines.
- Switches, segmented controls and the tab bar tint are neutral
  (`surface-invert-primary` or `content-primary`), not a hue.
- Chat status follows the web sidebar (`ChatsSidebar/tree/statusConfig.ts`):
  working `content-link`, idle `content-secondary`, requires action,
  interrupting and paused `content-warning`, error `content-destructive`.
  Pull requests: open `git-added-bright` `#21C45D`, closed
  `git-deleted-bright` `#F87272`, draft `content-secondary`, merged
  `git-merged-bright` `#BF83FC`. That merged state is the only purple left,
  because `/agents` uses it too.

### O2 Voice is in scope (2026-11-20)

Voice input is no longer deferred. This replaces docs/01 "Voice input",
docs/10 screen 09 "Hide the button in version 1" and docs/12 D14. The plan was
on-device dictation that matches the web
(docs/07 section 3.10), then a hands-free voice mode, then Siri and
Shortcuts. It is scheduled after M10 (version 1 complete). Audio never leaves the
device.

### O4 Settings root rows show trailing values (2026-11-20)

The Settings root follows the design (screen 15) where the web shows no
values: each row that has a value in the design shows it trailing, for
example the default model, the skill count and the MCP sign-ins (connected
out of total). Values come from data the settings screens already load. A
row shows no value, and no placeholder, while its value is loading or after
it failed.

### O5 Duo opened: the status bar is inline at the top, like Safari (2026-11-20)

P134 replaces this for the signed-in wide layout. The start page and the closed Duo keep it.

Do not give the status bar its own trailing column, which is the system
default (Apple's Settings app does it). As Safari does on the opened Duo, the
regular layout's top bar (screen 29: sidebar toggle, avatar, centered Agents,
Workspaces and Settings, search and compose) spans the full window width, the
status bar sits at the trailing end of that row, and the trailing buttons
stop short of it. The panes below use the full width. Lay this out from the
reported safe area and size class, never from the device model.

### O6 iPad is in scope; Mac Catalyst is not (2026-11-20)

This replaces docs/01 "iPad and Mac Catalyst" for iPad and docs/12 L4. The
app target is universal (iPhone and iPad) with all four iPad orientations.
iPad follows docs/11 by size class and width: the regular layout at full
screen and in wide windows, compact in Slide Over and narrow Split View or
Stage Manager windows. Resizing between the two keeps the selection, the
open chat and the draft.

### O7 The Agents list leads with chats; projects sit in the filter control (2026-12-01)

O19 replaces this and O8.

Superseded by O8: the project choice moved from the filter sheet to the
title. The chat tags below still hold.

This replaces docs/12 D7 (the row of project chips) and the chip row on
screen 07 and its compact, Duo and regular variants. The `Agents-Chats`,
`DuoClosed-Chats` and `DuoOpen-Chats` screens knowingly differ from their
design PNGs there.

- Web: the sidebar files a user's unpinned chats into collapsible project
  folders above the Chats sections, and the filters apply inside the folders
  (`ChatsPanel.tsx:413-447`). The project page lists its chats with no
  filters or grouping (`ProjectChatsList.tsx:23`).
- iOS: the list never files chats away. A chat in a project stays in its
  date or status section, under All and under every filter, and its row
  carries a project tag (a folder icon and the project name) once the
  project list has loaded. At accessibility text sizes the tag takes its own
  line. There is no project row in the list.
- The filter sheet starts with a Project section: "All chats", the projects
  in server order, and "See all projects", which opens the Projects list.
  Picking a project scopes the list to it. The scoped list is the same
  list with the same quick filters, filter sheet and group-by. It requests
  the web's project chats query (`GET /api/v2/chats` with `project_id`) with
  the filter `q`, under the project list cache key. Its Source filter
  defaults to both sources, because the web's project query sends no source
  term. Its rows carry no tag.
- While a project is picked, a chip under the quick filters shows it.
  Tapping its name opens the project page, and its x shows every chat again.
  The filter button's badge counts the project as one more filter. Reset
  filters keeps the project.
- The project page is unchanged and keeps the web's unfiltered chat list.
  A project's chats get filters and group-by in the scoped Agents list,
  which the page does not link to yet.
- New strings: "Project", "All chats", "See all projects", "Show all chats"
  (the chip's x for VoiceOver), "Opens the project." (the chip name's
  VoiceOver hint) and "Project: %@" (the tag for VoiceOver).

### O8 The list's title picks the project scope (2026-12-01)

O19 replaces this: the list shows all chats, and Projects is a place of the bar.

This replaces O7's Project section in the filter sheet, its project chip
under the quick filters and its badge count. It still replaces docs/12 D7
(the row of project chips), and chats in a project keep their project tag in
the unscoped list as O7 describes.

- Web: the sidebar files chats into project folders in server order
  (`ProjectFolders.tsx:157`), labelled "{name} ({organization})" when another
  organization uses the name, with the organization's display name or name
  (`ProjectFolders.tsx:211-213`, `projectGrouping.ts:118-149`). It loads
  projects only when the user has an organization (`ChatsSidebar.tsx:108-121`).
  An open folder runs the sidebar's own chat query with `project_id`
  (`ProjectFolderChats.tsx:31-44`, `chats.ts:1376-1397`) and merges it with
  the chats already loaded, newest `updated_at` first, then by id
  (`projectGrouping.ts:55-86`). A new chat in a project locks the form to the
  project's organization (`AgentCreateForm.tsx:300-310`, `340`).
- iOS: the list's title is the scope, "All chats" or the project's label,
  with a chevron that opens the system menu: "All chats", the projects, "All
  {n} projects" when they do not all fit, then "New project" and "Manage
  projects". "All {n} projects" opens a searchable sheet grouped by
  organization (a popover on regular width). The title row scrolls with the
  list; when it scrolls away, and on screens that start inline (docs/11), the
  same menu is the inline title in the bar, and there it also carries
  "Project settings". A scoped large title instead ends with a gear that opens
  the project's settings, and the project's description, when it has one, is
  the line under it. The header names no organization; the menu's "{name}
  ({organization})" labels and the sheet's groups do. Where the deployment has
  no organization or no projects route, the title is a plain "Agents".
- The scoped list is O7's scoped list with the web folder's query: the same
  `q` as the unscoped list, so its Source filter defaults to "Created by me"
  again (B3 had used both sources, from the project page query). It shows the
  project's chats already loaded unscoped at once, then merges the scoped
  pages as the web does. Quick filters, the filter sheet and group-by keep
  their state across scope changes.
- Search within a scope sends `project_id` with the search `q`, which the
  server applies together (`coderd/exp_chats.go:529-536`,
  `coderd/database/queries/chats.sql:657`). The web's
  search has no project scope. The system search scopes are the project's
  label (the default) and "All chats".
- New chat while scoped preselects the project and locks the organization.
  "New project" opens the existing form and scopes the list to the new
  project.
- Project rows carry one activity mark from the loaded chats only: working
  (a running chat) wins over unread. The title shows a dot when an unread
  chat is outside the scope. The menu's "All chats" and "All {n} projects"
  rows show a dot for unread chats they cover. There are no counts: the API
  has none.
- Menu capacity is measured, not tabled. In the iOS 26 simulator the menu's
  rows are 42 pt, its two dividers and padding 56 pt, and it is at most 518
  pt tall and ends at least 65 pt above the window's bottom edge (measured on
  iPhone 17e portrait and landscape, iPhone SE landscape and the iPhone Duo
  closed and opened). The project section gets the rows left after "All
  chats", "New project", "Manage projects" and, when shown, "Project
  settings", with "All {n} projects" taking its last row when the projects do
  not all fit. That gives 8 rows on the iPhone and on the Duo closed portrait
  and opened (518 pt fits all three), 4 or 5 on the Duo closed landscape and
  2 or 3 on a 390 pt iPhone landscape. Accessibility sizes take two rows off
  and may scroll. Never fewer than two rows. The Duo closed landscape figure
  is computed, not measured: the simulator does not rotate the Duo's closed
  display.
- The menu keeps the current project, then recently chosen ones, then server
  order, and shows the chosen set in server order. The scope and up to 8
  recent project IDs are stored on the device per deployment and user. A
  project that disappears returns the list to "All chats" with "{label} is no
  longer available."
- Known differences from the design: the system menu opens over the title,
  so the chevron has no open state (SwiftUI reports no menu close, and the
  content's disappear event does not fire). A menu row takes one image, so
  the project tile is drawn as an image with its mark as a badge.

Confirmed by the product owner on 2026-12-01:

1. The scope is restored on relaunch.
2. A capped menu favours recently chosen projects.
3. Project rows show the device-derived activity marks.
4. The unscoped title reads "All chats".

Amended for project summaries and pins (2026-12-09):

- Web: `GET /api/experimental/chats/projects/summaries` gives each project
  the user's pin (`pinned`, `pin_order`, lowest first) and counts of the
  user's own chats (`own_unread_count`, `own_running`, `own_needs_attention`
  for requires action, failed or paused). Pins are per user: `PUT` and
  `DELETE .../organizations/{org}/chats/projects/{id}/pin`, and `PUT
  .../chats/projects/pins/order` (`api.ts:3413-3445`). The summaries refetch
  on window focus, on chat open and read, on watch reconnect and, at most
  once a second, on watch events that change a project's counts
  (`AgentsPageLayout.tsx:131-210`). Pin waits for the server; unpin and
  reorder update at once and roll back on failure (`chatProjects.ts:39-239`).
  A chat moved into an unpinned project offers "Pin project" in a toast
  (`MoveToProjectMenuItems.tsx:44-104`).
- iOS: one `ProjectPins` per account session serves the title menu, the
  "All projects" sheet, the move toast, Manage projects and the project
  page. The menu shows pinned projects first in pin order, then the server
  order; a capped menu keeps the pinned ones first, then the current
  project, then recent ones. The sheet and Manage projects lead with a
  "Pinned" section in pin order across organizations, and those projects
  leave their other sections. iOS also pins at once, last in the order, as
  the server places it.
- Marks come from the summaries when the server has them: needs attention
  (an amber "!"), then working, then unread. They cover chats no page has
  loaded. Without the summaries route (404) the marks are the loaded chats'
  as above, with no error. The title dot and "All chats" also count loaded
  chats in no project, which the summaries leave out.
- Pin and Unpin are in the project page's actions (the ellipsis on compact,
  a long press on Edit project on regular), in Manage projects (context
  menu and leading swipe) and in the "All projects" sheet's context menu.
  Move up and Move down, on pinned rows in Manage projects only, reorder.
  The move toast reads "Chat moved to {project}." with "Pinned projects
  come first in the project menu." in place of the web's sidebar wording.
  A 404 from a pin route rolls back, shows no toast and hides the pin
  controls for the session.

Amended for the Projects list tabs and activity (2026-12-09):

- Web: the Projects page (`ProjectsPage.tsx`, `ProjectsPageView.tsx`,
  `ProjectCard.tsx`) has the tabs "Your projects" and "Shared with you",
  split by `owner_id`, and no organization grouping. Pinned projects come
  first by `pin_order`, then the rest by `last_activity_at`, newest first,
  then by name (`compareSummaries`). A card shows one activity part ("Needs
  attention", "Thinking", "{n} unread", "{n} read" or "No chats"), the
  members ("Only you" for an owner without other members or groups, else
  `formatProjectMembers`: "Everyone", the members with the owner, then the
  other groups) and the short time of the last activity. A summaries or
  projects error with nothing to show is an error with Retry. Pin, Edit and
  Delete are in the card's menu; Move up and Move down, and drag, are only
  in the sidebar.
- iOS: Manage projects follows the page: a segmented control for the two
  tabs, kept for the session, a "Pinned" section and then a section without
  a header, per tab. The organization sections are gone. Each row has the
  web card's activity, members and time, and the card's VoiceOver
  description. The context menu has Pin or Unpin, Move up and Move down on
  pinned rows, Edit and Delete; the leading swipe pins and the trailing swipe
  offers Delete and Edit. Delete uses the project page's confirmation and
  invalidations. Move up and Move down swap with the neighbour within the
  tab. The project page's members heading uses the same members text.
- Differences from the web: no drag to reorder, because `onMove` competes
  with the long press that opens the context menu; Move up and Move down
  stay (product owner, 2026-12-09). A project the summaries leave out still
  shows, as "No chats", where the web drops it. Without the summaries route
  (404) the activity comes from the loaded chats with the same precedence,
  the rows sort by name and show no time.

New chat shows the organization before the project even with only one
permitted organization (product owner, 2026-12-21). Unlike the web's
`showOrgSelector`, it always identifies the destination. Permissions still
limit the choices.

### O9 The account button is on every tab root; one top-bar control size (2026-12-10)

The picture opens a panel instead of the switcher (O19).

The handoff puts the avatar on the Agents screens only (screens 15 and 29).
The account and deployment switcher is now on the root of every tab,
Agents, Workspaces and Settings, on every layout, and opens the shell's one
switcher sheet. It is one DesignKit view, `AccountButton`, which reads who
is signed in and how to open the sheet from the environment the shell sets.
It shows the avatar, the account's badge ("Demo") and, on Settings and where the
points below say so, the deployment's host. Pushed screens keep their
back buttons.

- Compact (iPhone, Duo closed, narrow iPad windows): the leading toolbar
  item, in the system's glass. On the chat list it is the avatar alone, with
  the account's badge (product owner, 2026-12-30). The deployment's host is gone
  from there, also with several deployments: it took the room and said little.
  A tap still opens the switcher, and screen readers still say the host. The
  usage rings stand beside it (P1). Workspaces shows the avatar and badge before
  the query, Settings shows the host, both as before. On the closed Duo, where
  the status bar shares the bar's row, Search and Filter stay out of the
  overflow menu.
- Regular (Duo opened, iPad): the top bar's trailing corner on every tab, after
  search and the bell, with the list shown or hidden. The usage rings stand
  before it on every tab (P1), and with the list hidden the unread count is on the
  sidebar button. A tap opens the switcher at once. Only while there is usage to
  show and no rings, as offline, it opens a menu with "Switch account" and the
  usage.

Every control in a top bar is `CoderMetrics.topBarControl` (44 pt) tall, and
44 pt across when round: the sidebar toggle, the account button, each usage
ring (its progress on the circle's edge), the unread count, the tab capsule
and its menu, search, compose and filter. That is the iOS 26 toolbar's own
glass button. Where the system draws the toolbar the app uses its glass and
puts a 36 pt avatar (`topBarAvatar`, 4 pt in) inside it. On the closed Duo
the system's buttons are about 48 pt, and the avatar sits in the same
system glass. The regular bar draws the same glass itself (`topBarGlass`).
The size does not grow with Dynamic Type, as the system bar's does not; the
controls show the large content viewer instead, and a crowded regular bar
drops the tab titles before any control shrinks.

### O10 Android can check for notifications in the background (2026-12-21)

[Issue #1](https://github.com/ibetitsmike/coder-mobile/issues/1) makes a
narrow exception to handoff rule 8 and docs/12 G21 and G25. For each saved
account that opts in, Android may use WorkManager to read recent chats and
workspace builds over the existing authenticated APIs, even when the app is
closed. The user chooses 15, 30, 60 or 120 minutes. Android may delay or
skip checks, so an alert can be late or missing (P87).
Since P93 new accounts start with 15 minutes and opt out instead.

The first check establishes a quiet baseline. Checks stop on opt-out or
sign-out. This does not extend foreground list polling beyond the visible
screen or allow a persistent background connection.

### O11 Android's new chat keeps its scope in view (2026-12-21)

New chat on Android shows organization and project pills above the message
field and an MCP servers pill in its toolbar (P48). The organization pill stays
when there is only one organization, where the web hides its selector, so people
can always see where a chat will run. The MCP pill shows even when no server
is available and opens **Manage** from there. The plus menu keeps its MCP
entry and no longer lists the project.

### O12 Android tool rows follow the iOS work summary (2026-12-21)

Inside an expanded work summary on Android every tool shows its icon. Icons,
labels, times and chevrons line up, and thin rules separate the rows, as in
the collapsed summary. **Copy** appears on a row once it is open, where the
web shows it on hover. Commands use the boxed terminal icon that iOS uses.
Rows are 44 dp tall and span the full width of the card.

### O13 Both apps can delete one workspace (2026-12-22)

Mike asked for a single workspace delete on Android and iOS. This overrides
"delete workspace" in the out of scope list of `handoff/docs/01-product-brief.md`.
Deleting several workspaces at once on Android can come later.

- Delete follows the web's `WorkspaceDeleteDialog`: type the exact name, and
  "Orphan resources" only for a template admin after a failed or canceled
  build. It is offered in every state where the web's `canAcceptJobs` is true
  and no build is active.
- The page follows the delete build and closes when the workspace leaves the
  list. The web keeps a deleted workspace's page and shows a banner.

### O14 iOS pinned chats reorder in a mode (2026-12-22)

"Change order" in a pinned chat's context menu shows the system drag handles on
the pinned rows, with a Done check that stays at the top (product owner,
2026-12-22). It replaces Move up, Move down and the long press drag, which
competed with the context menu. VoiceOver keeps the Move up and Move down
actions. A move in a project's list is placed among all of the owner's pins,
because `pin_order` counts every pinned chat. The web drags rows directly and
sends the position in the list it shows. Android and pinned projects are
unchanged.

### O15 iOS always collapses assistant steps and previews the newest (2026-12-22)

The app folds the agent's work between a prompt and its reply into a working
block, on every server, and has no setting or other rendering for it (product
owner, 2026-12-22). It ignores `collapse_assistant_steps` from older servers;
the web dropped the setting in coder/coder#33939.

While the agent works, a closed block lists its newest three steps, finished
or running, as in coder/coder#32550. A reply, a question or a plan hides them,
and the finished block keeps the iOS summary. Consecutive reads share a row.
Both web changes are newer than the pinned commit.

A question, a plan, a preview or a tool that waits for the user stays outside
the block, and the thinking and calls in the same message still fold (product
owner, 2026-12-23). The web leaves that whole message unfolded.

### O16 The iPhone chat header names the status quietly (2026-12-22)

Under the title, a chat that is working, stopped or failed shows its status
glyph and label in sentence case and the body font, then the workspace
(product owner, 2026-12-22, over an icon alone or the current step). "Working"
is gray; the other statuses keep their color. The handoff drew the label in
monospaced capitals. The iPad header keeps its glyph beside the title.

### O17 Both apps show the server's `bash` tool as a command (2026-12-25)

Mike's server runs every agent step as a `bash` call (ibetitsmike/coder#832).
The tool is newer than the pinned web source and not in coder/coder. The apps
follow `ForkBashTool.tsx` and `forkBashRenderData.ts` in ibetitsmike/coder:

- The card, its receipt line and voice mode name the call by its
  `description`, with "(in the background)" when it is. While the description
  is empty, the labels of `execute` apply. The rest is the `execute` card.
- A result without a numeric `exit_code` comes from a server tool that the
  command ran, and shows formatted as the output. Its `message` is an error
  only if the call failed; the web always shows it as one. An image keeps the
  command's result in its text. The server's `note` shows below the output.
- A client tool can also be named `bash`. Without a `command` string, or
  without a `description` once it ended, it keeps the generic card.
- While the chat waits for a client (`requires_action`), a running call says
  "Waiting for a connected client." below it.

#### Cards of the other tools that a `bash` command ran (2027-01-01)

An opened `bash` card shows these calls below its output, each with the card that
it has as a direct call, such as the diff of `edit_files`. The apps follow
`forkNestedTools.ts` and `ForkNestedCalls.tsx` in ibetitsmike/coder (issue #367).
`shared/fixtures/chat-nested-calls/cards.json` has a case for each card.

- **When the apps read the journal:** when the card of a `bash` call that ended is
  open, never because a chat opens. The cards are closed at first (P39), unless
  the user's setting for commands opens them. One read covers the message, with
  all pages, and its `bash` calls share it for the visit. It is read again when a
  card opens whose call ended after the read, or had a call that still ran.
- **While a command runs,** its open card follows the calls live, through the
  server's watch of the chat (`nested-calls/watch`). The same holds after the
  command ended, as long as one of its calls runs in the background.
  - One watch serves all open cards of a chat. Without such a card there is none,
    unlike on the web, because the server reads its database once a second for
    each watch.
  - It starts at the cursor of the oldest read of these cards, and after a lost
    connection at the last event, so nothing is lost. The copy of a call with the
    highest `seq` counts. The screen changes at most four times a second.
  - It stays 5 seconds after the last reason, as on the web. If the connection is
    lost then, or was lost before, the calls are read once more instead.
  - It ends with the visit: when the user leaves the chat, the account or the app.
  - When the server refuses the cursor, the calls are read again, once. When it
    refuses the watch in another way, the card shows the calls of its first read
    and the rest after the command ended. Neither is a message on screen.
- **While it loads** the card has a quiet line, only after 0.4 seconds, because
  most commands run no tool. While the command runs there is no such line. A 403
  or 404 says nothing and is not asked again in this visit. Another error, also
  without a connection, is a quiet line with "Try again".
- **The group** says "4 tool calls, 1 failed". The web names failures only above
  20. Up to 20 calls it is open, above that closed. Calls that run, and the
  newest 20 that failed, show also in a closed group. An open group shows 100
  calls and then "Show more". Reads next to each other share a row.
- **Questions and plans** stay outside of the card, as described below. One that
  failed or was denied is in the group.
- **A tool of an MCP server** has its name as `<server>__<tool>`, so it never gets
  the card of a builtin with the same name.
- **When a policy changed the input,** `write_file` and `edit_files` show only the
  original paths, never the content or the diff. The same holds while they run,
  because the input can still change. Other tools show the original input.
- **A quiet line below the card** says "Denied", "Canceled" or "Outcome unknown"
  with the reason, "Details are no longer stored.", "The input was too large to
  store." or what the policy changed, and the server's notices.
- **A result that the journal dropped** comes from the `bash` call for the tools
  that a command can run only alone (`WHOLE_CALL_TOOLS`).
- **Saved copies** do not have these calls.

#### When an agent asks to use an existing workspace (2027-01-01)

An agent in a chat without a workspace can ask for one with `request_workspace`.
The apps follow `ForkWorkspaceRequestDock.tsx` and `ForkRequestWorkspaceTool.tsx`
in ibetitsmike/coder (issue #367). Both apps have it.

- **The card above the composer** names the workspace, its owner, template and
  status, and says when it belongs to someone else. "Approve" and "Decline" go to
  `/api/v2/chats/fork/{chat}/workspace-request/answer`. The server writes the
  answer into the chat and attaches the workspace. Neither is a chat message.
- **The buttons come after the text.** When the card has too little room, as with
  large text or in landscape with the keyboard up, they scroll with it, so nobody
  can approve before the line about the owner was on the screen.
- **The message field comes first while the user types in it** with the keyboard
  up. When a card above it (this one or a question) and one line of text with its
  controls do not both fit, the card leaves until the keyboard does. Its state is
  kept. Android's chat header leaves in the same way, because in landscape the
  header, the controls and the keyboard alone hid the text (2027-01-01).
  So do the buttons at the top of the project and project skill forms, which hid
  half of the line being typed.
- **When the apps read the request:** in the user's own chat that waits and has no
  parent, when the turn after the last user message has such a call with the
  outcome `waiting`. The web asks for every chat that waits. A call through `bash`
  comes from the journal, as for a question. A 403 or 404 says nothing. Another
  error is tried again every 5 seconds.
- **After an answer that the server refused,** its message shows at the composer
  and the request is read again, because it can be gone.
- **The buttons are off** without a connection, while something is being sent and
  during an edit of an earlier message, which would delete the answer.
- **The call in the chat** says "Asked to use owner/name", or "Now uses
  owner/name" when the server attached it without a question.
  It stays outside of folded steps, like a question.
- **Alerts** say that the agent asks for a workspace. They have no answer buttons.

#### Questions and plans that an agent sends through `bash` (2026-12-30)

The server keeps a journal of the calls that a `bash` command made. The apps
follow `forkNestedTools.ts` and `askUserQuestionState.ts` in ibetitsmike/coder
(issue #367). `shared/fixtures/chat-nested-calls` has the cases.

- **When the apps read it:** for a `bash` call that ended without an error and
  whose command names `ask_user_question` or `propose_plan`. The server runs
  these two only as the one command of a call, and the journal has the outcome
  before the call has its result. So there is no stream, and a chat without such
  a call sends no request. A 403 or 404 means that the server has no journal,
  and then nothing changes and nothing is said.
- **What counts:** the journal decides, not the command. The call has the same
  message and the same call ID as the `bash` call, its tool is the server's own,
  and it completed. The copy with the highest `seq` wins. The `bash` call has
  the same result, so a result that the journal dropped comes from there. When a
  policy changed the input and the original is gone, nothing shows.
- **Then it is a question or a plan like any other:** card, "Needs you", alerts,
  answers from an alert and voice mode.
- **Async questions:** the server marks a question that does not stop the agent
  with `async`. It can be answered while the agent works. The answer starts with
  the line `Answer to ask_user_question call <id>:`, with the ID of the inner
  call, and the chat does not show that line. Another message leaves the question
  open; a newer question or clearing the context closes it, a compaction does
  not. An answer in the queue hides the question, and it is open again if the
  queue drops the answer. This also applies to questions that did not come
  through `bash`.
- **An alert for an async question** comes once. It comes while the agent still
  works, when `fork_activity.waits_for_answer` turns true for a running chat or
  the chat first appears with it. The app then reads the chat once, and once
  more after 5 seconds, because the flag can come before the journal. While the
  flag stays true, later events of the chat can mean another question. They
  lead to one more such check at most every 30 seconds, because a chat with
  many subagents gets many events. On Android this check reads the chat only
  once. Without the flag, or when no such question is found, it comes at the end
  of the first turn in which the question is open and was not announced yet. The
  server also starts turns by itself, so that is not always the turn that asked.
- **When that turn ends** and the question is still open, its alert stays without
  a sound and no finished alert takes its place, or the user would see only that
  the agent finished. If the user removed the alert, the finished alert comes. In
  the running app the alert also stays through later turns while its question is
  open, unless a finished alert takes its place. A turn that ends with an error
  gives its error alert. Whether an alert is still there is what the system says,
  also for one that the app posted before its process ended.
- **When the flag turns false** while the agent works, the question alert goes as
  soon as the running app learns it, on iOS also in the next background check. A
  missing `fork_activity` changes nothing: the server leaves it out when it could
  not read it.
- **Checks in the background** read running chats with the flag only after the
  chats that finished, inside the same limit of reads for each check.
- **Secret questions:** with `secret` set, or with `[REDACTED]` in its place, the
  apps show the question and say to answer it on the web. They send no answer
  from the card, an alert or voice mode, because it would be a chat message.
  Voice mode refuses spoken words only in the turn that asked. An async one can
  stay open for long, and the user must be able to go on.
  On iOS voice mode also keeps the words until the chat has every message that it
  missed. After the return to the front an open connection is no proof of that,
  because one that was lost during the sleep is noticed late. So the app asks the
  server for a sign of life, reconnects when none comes within 3 seconds, and
  otherwise waits until no message has come for 0.1 seconds, at most 3 seconds.
  On Android the return opens a new stream, so no old connection is trusted. The
  stream sends a status after the missed messages. Until then voice mode keeps the
  words, for at most 5 seconds, also when it already shows a question. After that
  it says that the chat is still loading, and the words can be sent again.
  If another question took the place of the shown one, voice mode drops the words
  and reads the new question. If the question was closed and none is open, nothing
  is sent, and the user can still send the words as a message.
- **`fork_activity.waits_for_answer`** on an idle chat means "Needs you", without
  reading its messages: in the row of the list in both apps (product owner,
  2026-12-30), in the widget and in the launcher. Widget and launcher look only
  at the newest idle chats, 50 on Android and 12 on the iPhone, as they did
  before. The header of the open chat has the same status as the row
  and says "Needs you", like the badge.
- **A running chat with the flag** stays "Working" in the list, in its group and
  its place, and gets the question card's icon in the quiet color of the row
  (product owner, 2026-12-30). Screen readers say "Working, has a question for
  you". The server also sets the flag when the agent asks to use a workspace, and
  the icon is right there too. Widget, launcher and Siri do not change.
- **A saved copy** of a chat also has the journal's entries for its
  questions and plans, as the server sent them, in `nested_calls` beside
  `messages`. The key is missing when there are none. An entry counts toward the
  size limit with its message and leaves the copy with it. An entry from the copy
  is not asked for again, because only completed calls are saved. The text of a
  plan is a file, so as with any other plan its card needs a connection (P82).

### O18 A pasted session token is the backup sign-in (2026-12-29)

Both apps can also sign in with the token that `coder login` uses, also when
the deployment offers OAuth2 (product owner, 2026-12-29). This replaces P28 and
rule 1 of `handoff/docs/01`. Browser sign-in stays the first choice.

- "Use a Session Token" is below the browser sign-in. It also shows when the
  OAuth2 check or the browser sign-in fails, once the deployment answered as a
  supported Coder.
- "Open Token Page" opens `/cli-auth`, which creates a session key and has a
  button that copies it. Any other valid token works too.
- The app asks for the token's user before it stores anything, so a rejected
  token leaves a session that is signed in alone.
- The token has the user's full access. OAuth2 asks for `coder:all` too (Q4).
- There is no refresh. The server extends a session key while it is used, but
  not a token from `coder tokens create`. The first 401 ends the session.
- After a sign-in with a pasted token, Android clears the clipboard if it still
  holds that token.
- Signing out revokes the token with `POST /api/v2/users/logout`, as
  `coder logout` does. A token that is also used elsewhere stops working there,
  and the page says that signing out revokes it.

### O19 One bar with four places, one header and a panel behind the profile picture (2026-12-31)

The product owner chose this after trying it on his phone, and then the same for
wide windows on Android. "The bar" below is the one of a narrow window, below 600 dp.
What differs in a wide window is at the end.

**The bar** is the platform's own since 2027-01-02 (product owner): the glass bar of
iOS and the navigation bar of Material 3 on Android. Before, it floated and had a
figure at its left end. It has Agents, Projects, Automations and Workspaces.

- Automations is there only when the deployment has automations. What it said last
  time counts until it has answered, so the bar does not change at every start.
- Settings has no tab. The panel opens it. Its row "Automations" leads to that tab.
- A second tap on a tab goes to the top of its list. On Android, Back from any other
  tab goes to Agents.
- A tab opens its page, also when a chat is still open below it. A link to the chats
  opens the tab Agents.
- The bar is gone in an open chat, a new chat and a project's page.
- The icon of Agents is the figure of the old bar, lying, as an outline.
  The others are Lucide's folder, calendar-clock and monitor, also in the rail.
- **The button that creates** has an icon for its page and no text, for those who may
  create one. On iOS it is a filled circle at the end of the bar. iOS has a place for
  it there (`TabRole.prominent` from iOS 27, the search tab's before), so a tap runs
  the action and never selects it. Material has none, so on Android it stands above
  the bar at the right. Screen readers say "New chat", "New project", "New automation"
  or "New workspace".

**Needs you** is the red number on Agents, in the bar and in the rail of wide windows.
It stands beside the figure's eyes.

- A chat needs the user when it is unread and waits for an answer or an approval, or
  ended with an error. Agents that work or have finished change nothing.
- The number does not depend on the search and the filters of the list. It comes from
  what the widget and the launcher have loaded and from the rows of the list. They
  load once more only when a subagent starts or stops to wait for the user. With the
  app lock on and in the demo only the rows count.
- Only the user's own chats count, as in the widget. A subagent that needs the user
  counts for its chat, once. Opening a chat, "Mark as read" and "Mark as unread"
  change the number at once, also for a chat that the list does not show.
- Screen readers say it with the tab, as in "Agents, 1 needs you".

**The header** is the same on the four pages since 2027-01-02 (product owner): the short
logo, which is the C and the block of the wordmark, the title, then search and filter in one
pill and the profile picture in a round button. Without room the logo goes first, then the
title gets smaller, then it is cut. In the demo the badge takes the logo's place. A page has search and filter only where the app can do it, so
Projects has the picture alone.

**The lists** have no cards since 2027-01-02 (product owner). Rows lie flat on the page,
without lines, in groups with a label in capitals. A pressed or chosen row gets a soft fill.
The search sheet, the start page of wide windows and the other cards of a project's page stay.
The cards of chats on the start page have the row in them.

- A chat has its symbol, the title, and one line: the project, the pull request with its
  lines, then the last message, which is cut first. An error is red. Nothing stands at the
  end of a row. Screen readers still say the time.
- The blue dot of an unread chat takes the place of the check mark. A chat that works, has
  failed or is paused keeps its symbol and gets the dot at its corner.
- A chat that needs the user has the dot too, and once read its own symbol in orange. Its
  line starts with "Needs you" unless the text already is the question ("Asked: ...").
- A workspace has a tile with its template's icon or the first two letters of the template's
  name, and one line with the status, the last use while it does not run, and "Outdated" or
  "Dormant". In a narrow list only the sign of "Outdated" stays. The template's name and the
  error of a build are on its page and in what screen readers say.
- A button with two bubbles at the end opens the agent chat of a workspace. The start and
  stop button that the closed Duo had there is gone. Swipes and the row's menu have both.
- A project has its tile, and one line with what needs the user or works, the unread and all
  chats, and a sign when it is shared. Description, members and last activity are on its page
  and in what screen readers say.
- An automation has a check for an accepted run, a red warning for a failed one, a pause, an
  orange warning when it gets no more events, or else a clock. Its line has the schedule and the last run. The time zone is there only when it is
  not the device's. The rest is on its page and in what screen readers say.
- The chats on a project's page are the rows of Agents. Their cost is in the chat, and
  screen readers say it with the row.
- Times are short: "59m", "5hr", days up to "30d", then the date. At the largest text sizes
  the lines wrap, and a message stops after eight lines.

On Android the filters of the list also apply to a search. The address of a pull
request in the field finds its chats (`diff_url` of the web), without a filter of
its own as on iOS. The server compares whole addresses, so the app leaves out what
follows the number.

- An orange "!" on the picture says that AI spend or the workspace quota is near
  or over its limit, by the levels of the rings (P1). The rings, the bell and the
  choice of a project are not in the header.
- Chats shows all chats. The quick filters are in the filter sheet.
- Workspaces has the groups Running, Failed and Stopped, Projects has My projects
  and Shared with me, Automations has Active and Paused. A status from the filter
  sheet of Workspaces brings the chips back.
- "Mine" and the organization of Automations are in a filter sheet.

From the product owner's demo (2027-01-02):

- The end of the chat list has "View archived chats", and the archived list has "Back to
  active chats". The filter sheet keeps the same choice.
- The panel has "Help & support" with the support links of the deployment, also those for
  the web's navbar, because the app has none. Only the first link of each name and only web
  addresses show. Without any it opens the deployment's docs, else coder.com/docs. One link
  opens at once, more open a menu, on Android below the row. The demo opens coder.com/docs.
- On iOS the owner in the filter of Workspaces has a search over the users, for those who may
  read users (`viewAllUsers`). Everyone else has "Me" and "Everyone".
- On iOS a notice after an action that worked shows only where the page does not show the result:
  a pin set on a project's page, and a workspace that goes with its archived chat.

**The panel** opens from the right with a tap on the picture, no longer the
switcher (O9).

- It has the name, the deployment, AI spend, the workspace quota,
  Notifications with the unread count, Settings, Send feedback and Sign out. The
  deployment's row opens the switcher.
- The picture in Settings opens the switcher as before. It belongs to the card with
  the deployment there, and the panel would only offer Settings again.
- AI spend also shows without a limit, with an empty bar. The numbers there are
  only to read. Another organization is chosen in Settings > Usage (P20).
- A tap beside the panel, a swipe to the right and Back close it. With the
  system's setting for less motion it does not slide. Screen readers say "Account".
- Back from Settings returns to the page where the panel was opened, also after
  Android ended the app in the background.
- In the demo the deployment is plain text, because there is nothing to switch to.

On iOS:

- On a Duo the clock and the signs can stand in the row of the header. The system tells where
  they start, and the buttons end there. The title stands in the row where the longest title of
  the four pages fits beside search and filter, as on the open Duo held upright (product owner,
  2027-01-02). Otherwise, as on the closed Duo, it is the large title below on all four.
  The app keeps where they start for each window width, because the system tells it some
  frames after a start or a fold.
- An iPad window below 700 pt has the same bar at the bottom as an iPhone (product owner,
  2027-01-02), also where the system would put the tabs at the top.
- On the closed Duo the system's bar shrinks while the user scrolls down, to the open tab and
  the button that creates. On other phones it stays whole.
- Search and filter stand together, and the search field opens below the header.
  Selecting workspaces is the button beside that field and in a row's menu.
- In the demo the badge "Demo" stands left of the page's title, and in wide windows
  under the picture. A tap leaves the demo (P18).
- Send feedback is in the panel only in a build from TestFlight, not in the demo. It
  opens the app's page in TestFlight, which has the form, so the app has none of its
  own as Android does (P86, product owner, 2027-01-01). Apple documents no link to
  the form itself.
- Settings lies over the tab where it was opened, with its own back button and the
  swipe from the edge.
- Every tab keeps its own pages, as tabs do on iOS. A project or a chat that is open
  in a tab is still there after another tab.
- The bar is also gone in an open workspace and while workspaces are selected. It
  stays on the page of an automation, where a tap on Automations goes to the list.
- The number of needs you comes from the user's unfiltered chat list, which stays loaded
  under a filter. It takes no other request, so it knows the chats of the loaded pages.
- When a Duo opens or closes, every tab keeps its pages, and Settings and the panel
  stay open.
- Notifications opens the inbox as a sheet, so closing it returns to the page before.

**iPad and the open Duo** have the same places in a rail at the left side since
2027-01-02 (P134), with the same number, header parts and panel.

**Wide windows on Android**, from 600 dp, follow the product owner's design of 2027-01-02, on
an unfolded phone and on a tablet in both directions.

- A rail at the left has a button that closes it and the places. When
  it is closed, a button with three lines stands left of the list's title. It is open at
  first, and the device remembers the choice. Where no list shows, such as beside a
  terminal that has the whole room and in Settings, that button is in the column at the right.
- In a window that is too low the places scroll.
- The place and the right side are apart. A place changes only the list. A row of a list
  replaces what the right side shows: a chat, a new chat, the page of a project, an automation
  or a workspace. A link inside the right side changes only the right side.
- Back leads to what the right side was opened from, such as the project of a chat or the chat
  of a workspace, and else the right side gets empty. Then it shows the start page of the
  place: for Agents New chat and up to two chats that wait for an answer, else the two newest,
  for Workspaces the four used last. From another place Back leads to Agents.
- A terminal, the files of a workspace, a new workspace and the form of an automation take the
  whole room beside the rail when they open. A tap on a place, also on the one that shows,
  puts its list beside them. A row replaces them: a terminal keeps running until another
  workspace is opened, and an unfinished new automation comes back with "New automation".
- The list has its title and a pill with search and filter. "Search or jump to" is a button in
  the open search field, because the design has no place for it. Projects has a search by name.
- The rows are the ones of the phone.
- The column at the right has the picture with the account panel, a pill with the workspace and
  Share when the open chat has them, and at its foot the button that creates what the place
  lists. It is not there for someone who may not create.
- A tap on the place that shows goes to the top of its list. With the list hidden, "Show list"
  or a place brings it back.
- Folding keeps what is open, and Back leads to the list that was beside it. Unfolding shows
  the list that the open page belongs to. Drafts, searches, filters and scroll positions stay
  for each place.
- The open panel is a card beside the chat (2027-01-02). List, chat and panel stand together
  where each gets 360 dp, from a window of 1248 dp, or 1160 with the bar closed. In a smaller
  window, with a fold between the panes or with the list hidden, the panel takes the place of
  the list and the bar. An arrow in the chat's head closes it, and both come back. A place
  closes the panel only where it has to show its list, which full size covers too.
- Without a chosen width the chat gets 45 percent beside its panel, at most 380 dp. Both stay
  above the keyboard. While the user types in the chat below 840 dp, a preview opens the panel
  only beside a chat of at least 360 dp.
- The panel's first tab is called Overview on every screen, also in the sheet of a phone.
- The panel has its tabs as chips and a "+" for terminals, apps and ports. Each section of
  the overview opens as a page in the card. Git has one button for what it shows. One terminal
  has its name, several terminals or previews have pills, and the chosen one has the menu to
  close it.
- Git and the terminal have full size, which leaves only the column at the end and closes the
  keyboard. Back leaves a file or a page first, then full size, then the panel. Full size covers
  the list and the arrow with the unread chats, so "Smaller" has their number, for a preview too.
- A preview has its address in a bar at the foot of the card, with full size and reload. A tap
  on the address opens a menu with the name, auto-refresh and Close. The page ends above the
  bar, because the app cannot know where a page inside the frame ends, so the bar would cover
  its last lines or its own buttons. The bar goes away while the keyboard is open.
- A preview at full size leaves only the column, which then has only "Smaller" and reload, with
  a dot while auto-refresh reconnects or misses folders. Back and Escape leave it too. So does
  an opened chat, also the same one, because it would open behind the page. A sign-in ends full
  size before it starts, so that nobody signs in to a page without its address. Full size also
  ends when its tab goes away, for example with the workspace.
- The page gets Escape first, and only one it does not use leaves full size. A native dialog
  of the page is the exception: the browser closes it and still reports the key as not used, so
  one Escape closes the dialog and leaves full size. Nothing loads again. Only a script in the
  page could tell them apart, and the app puts none into a page that it does not trust.
- Commit and a comment keep the panel open, leave full size and go to the message field. The
  sheet of a phone closes for Commit as before.
- The project in the overview leads to its page, and Back to the chat with its panel. Back
  from a form, New chat or Settings leads to the page that it covered. A chat that is gone
  by then is left out.

## Parity choices

Calls made to match the web where the product owner may want something
else. They stand until the product owner changes them.

### P1 The usage rings show on the chat list on every layout; Settings has Usage everywhere (2026-11-21, compact 2026-12-30)

O19 replaces this: the rings are not there, the panel behind the profile picture has
the numbers.

The web shows the usage rings (`UsageIndicator.tsx`: AI spend and workspace
quota) only in the sidebar footer, which is hidden below the `sm` breakpoint
(`UserSidebarFooter.tsx` `hidden sm:block`). At first Android showed them
only on wide layouts, and iOS had the usage there in the account button's menu.
The product owner wants them on the phone too (2026-12-30), in place of the
deployment's host, and on iOS also in the wide bar.

- They are the same rings with the same numbers and the same menu on every
  layout. Each shows only when it has something to show, so without a limit and
  a quota the avatar stands alone.
- On compact layouts they are in the bar while the list's title row is in view.
  When the title moves into the bar, they give way to it.
- On wide layouts they stay on every tab, with the list shown or hidden, or the
  iOS tabs beside them would move with each switch.
- When the bar has no room, as on the closed Duo or on Android at a large text
  size, the rings give way before Search and Filter: on iOS first the quota, then
  the spend, on Android both together, because they are one button there. The
  closed Duo has room for one; its menu still has both numbers. In the wide iOS
  bar the titles of the tabs give way first, and then both rings fit.
- The demo has no rings in the compact bar.
- The compact bar does not jump when the numbers arrive. The wide iOS bar makes
  room for them once. Nothing is read while the bar with the rings is not visible.
- Offline there are no rings, because old numbers would look current. A short drop
  of the connection changes nothing (P82).
- Settings > Account has the read-only Usage row on every layout, as before.

The Settings row shows only while there is AI spend or a workspace quota to show,
with the AI amount ("$12 / $50"), "Limit exceeded", or without an AI limit the
quota as its trailing value (O4). It opens Usage: the AI spend as the web user
menu shows it (`UserDropdownAISpend.tsx`, with its organization picker as a
select) and the workspace quota as the ring's menu shows it.

### P2 The model pill stops growing at 220 pt (2026-11-21)

The web lets the model selector grow to its full label (`max-w-max`,
`AgentChatInput.tsx:1343`) because its text area sits above the toolbar.
The app's one-row composer (docs/11) puts the text field on the same row, so
the pill stops at 220 pt and a long model name truncates there to leave the
field its room. Its floor follows the web: 8ch of the pill font plus its
padding, scaled with Dynamic Type.

### P3 A Markdown image's Load lasts for the conversation visit (2026-11-21)

The web keeps the reader's consent to load an external Markdown image in
the image's component state (`MarkdownImage.tsx:15`), so it lasts until the
row unmounts. The app's transcript recycles rows as they scroll, which
would ask again almost every time, so the conversation's model keeps the
consent per message and source until the conversation closes. Nothing is
stored across visits, and no external image loads before the reader taps
Load, so the web's privacy goal (Cure53 CDM-02-006) still holds.

The product owner confirmed on 2026-12-29 which images load without **Load**.

### P4 Code highlighting ships 232 of shiki's 242 grammars (2026-11-21)

Markdown code blocks are highlighted by the web's own highlighter, shiki
4.4.3 with its JavaScript regex engine, so the app ships shiki's
grammars. Ten of them stay out, and their blocks render as plain text:

- GPL licensed: `ada`, `ahk2`, `gnuplot`, `nginx`, `org`, `racket`.
  `ahk2` would also fail in the JavaScript engine.
- No license found at the upstream source and commit that tm-grammars 1.32.3
  names (no LICENSE file, no license in the README or package.json, no
  header in the grammar): `dax`, `dream-maker`, `glsl`, `tcl`.

The product owner decided both (2026-11-21). The 29 grammars that tm-grammars lists
without a license or as NOASSERTION were checked the same way, found
permissive at their source, and ship. Each shipped grammar's license text is
in `HighlightKit/Resources/shiki/NOTICE`, next to the bundle's packages.
`tools/shiki/build.mjs` holds the excluded list (`EXCLUDED`), fails when a
shipped grammar has no license text or is GPL, and `tools/shiki/licenses/`
holds the texts tm-grammars does not carry. Changing the set is one edit to
`EXCLUDED`, then a run of `tools/shiki/build.sh`.

### P5 A Mermaid render that never finishes says "Rendering stopped." (2026-11-21)

The web renders Mermaid diagrams in the page and has no timeout state
(`MermaidDiagram.tsx`). The app renders them in an offscreen web view, which
can hang or lose its web content process, so a render that takes more than
10 seconds, or loses its process twice, shows the error box with
"Rendering stopped." over the source. This is app-only copy. Every
other Mermaid string is the web's.

### P6 Debug, Desktop and Browser panels stay deferred for v1 (2026-11-22)

The web's right panel can show three singleton tabs, "Debug", "Browser" and
"Desktop" (docs/07, `AgentChatPageView.tsx:804-887`). Version 1 of the app
shows none of them as panel tabs. The "Add panel" menu has no "Desktop" or
"Debug" item, and its "Browser" item opens the agent's `agent-browser` app in
the system browser, as docs/01 and docs/02 already plan for Browser and
Desktop. Debug is added to that list (2026-11-22). An embedded
browser, a VNC client for Desktop, and the Debug panel are later items.

### P7 ACP harness logos ship as the web's own icon files (2026-11-22)

ACP tool cards show the client's logo, as the web does
(`acpHarnessIcon.ts`, `ACPTool.tsx:107-111`). The app ships the same 20 files
from `site/static/icon` at the pinned commit, for the same use: a 16 point
header icon that names the agent. `ios/tools/acpicons/build.sh` copies them into
`ConversationFeature/Resources/HarnessIcons.xcassets` and changes only the
point size, the template flag on the six monochrome icons, and the swapped
fills of Kilo Code, which together match the web's dark theme
(`externalImages.ts`). `ios/tools/acpicons/NOTICE.md` records where each file
came from. Per-vendor trademark review belongs to the App Store release
checklist, not to v1 parity.

### P8 Plain-text paste is Cmd+Option+Shift+V (2026-11-22)

The web pastes text inline, never as a file, on Cmd or Ctrl+Shift+V
(`ChatMessageInput.tsx:186-234`). On iOS a key command of the app's own for
Cmd+Shift+V fires, but its clipboard read returns nothing, with no prompt.
The system's Paste and Match Style, Cmd+Option+Shift+V and the edit menu
item, reads the clipboard, so the composer gives it the web's plain-text
meaning (2026-11-22).

### P9 The model pill shows the reasoning effort (2026-11-23)

The web's model trigger shows only the model name, and the effort lives in a
slider inside the selector (`ModelSelector.tsx:311-395`). The app's menu
cannot hold a slider and opens as a separate layer, so the current effort
was invisible until the menu opened. The pill shows it after the name,
"Sonnet 5.5 · High". The name truncates first, then gives way, so the effort
stays readable. VoiceOver reads "Model Sonnet 5.5, effort High".

### P10 A new chat shows its prompt while its messages load (2026-11-23)

The web navigates to a created chat and shows only the loading skeleton
until the chat and its messages arrive (`AgentCreatePage.tsx:401-404`,
`AgentChatPage.tsx:804-834`). The app seeds the create response into the
chat cache, so the top bar shows at once, and shows the prompt (text,
chips, attachment previews) as the first row until the server's copy
replaces it. If the page fails to load, the row goes and the web's load
error shows.

### P11 Selects open the system's menus (2026-12-27)

Replaces the popover of 2026-11-23, at the product owner's request (#315).
Rows in settings, filters and sheets are menu pickers. A field of the app's
own (preset, dropdown parameters, a member's role, the Git panel's view) is
the label of a menu. The menu covers its trigger while it is open, which is
accepted. Parameters with several choices use a menu of toggles that stays
open, from eleven options on a list page with a search. Notes that explained
the options stand under the row's title or in the section's footer. The model
picker is not a select: it has a search and the effort (P12). In Settings >
Agents the effort moves into the model picker and the row reads
"Sonnet 5.5 · High" as the pill does (P9); the separate Effort row is gone,
as on the web. Picking a model with efforts keeps the picker open, as the
web does (`ModelSelector.tsx:296-303`).

### P12 The composer and model picker follow the composer brief (2026-11-23)

A design brief redesigns both composers and the model picker: one row of
chips under the text, a model chip with an effort glyph, and a model picker
sheet with a pinned Effort block. Where it leaves a choice open or differs
from the web:

- D89-1 The mic keeps its own slot before Send and Stop at all times.
  Empty and idle shows the mic and a disabled Send, as the web does
  (`AgentChatInput.tsx:952-967`); an empty Send still delivers the queue
  head. The model name gets about 40 pt less on a phone.
- D89-2 "Recent" in the picker lists the last three models this user sent a
  message with on this device, newest first. It has no web
  equivalent. It is stored per user ID only: model config IDs are UUIDs, so
  another deployment's IDs match no option and drop out.
- D89-3 The effort glyph is SF Symbols `cellularbars` filled to
  (index + 1) / count of the value's place in the model's list, empty for
  `none`.
- D89-4 Replaced by P13: there is no effort chip.
- D89-5 Model rows show the name only; search still matches the
  web's search text, context limit included (`ModelSelector.tsx:89-98`).
  The context ring keeps the web's three levels (secondary; warning from 90
  percent of the compaction threshold; destructive from 95 percent,
  `ContextUsageIndicator.tsx:122-136`),
  and VoiceOver says "nearly full" only at the destructive level.
- D89-6 Settings > Agents model rows use the same picker as the composer:
  a sheet on compact width, a popover on regular width, the fixed default
  rows first, no Recent, the effort block when the model has efforts. Other
  Settings selects are menus (P11).

On iPad the editable composer uses a flat secondary surface, icon actions
and the web's usage bar and percentage beside the microphone. The bar's
marker shows the compaction threshold when available
(`ContextUsageIndicator.tsx`, `triggerButton`). The compact layout keeps
its ring. Both composers offer Attach files directly in the plus menu.

Measured, not in the brief: the ring shows its percentage from 466 pt of
composer width, because the Duo cover display measures 466 by 678 pt, not
the 474 by 696 the handoff assumed (`docs/11`), and the brief shows the
percentage there. At accessibility sizes round buttons, the ring and icon
glyphs stop growing at 1.4 times their size so the chips keep room for
text, and the model chip moves under the buttons when even its minimum
does not fit. The product owner set D89-1, D89-2, D89-3, D89-5 and D89-6
(2026-11-23).

### P13 The model chip shows the effort; no effort chip (2026-11-23)

The product owner found the separate effort picker did not work: the
reasoning level belongs in the model chip, and the model picker sheet stays
the place to change it. On the Duo cover with the keyboard up, the effort
chip's popover had no room between the composer and the keyboard. This
deviates from the brief's effort chip and its first of two places to change
the effort:

- Both composers have no effort chip. The model chip reads the name, the
  bars glyph (D89-3) and the effort label, then the chevron: "Opus 5.5
  [bars] Xhigh". The bars separate name and level, so there is no dot,
  which leaves the name about two more characters. A model with no
  efforts, or an effort not in its list, shows the name only.
- Only the name truncates. The name keeps at least 60 pt (about five
  characters) before controls move to another row. New chat keeps MCPs
  on the first row and moves mic and Send together to the bottom right
  when space runs out (product owner, 2026-12-21). On one row the name
  takes at most 185 pt, the brief's 220 pt chip cap less the padding and
  the chevron.
- At accessibility sizes the effort goes under the name inside the chip
  (two lines: the name, then the bars and the level), so neither is hidden.
- Tapping the chip opens the model picker, whose pinned Effort block is
  the one place to change the effort.
- VoiceOver reads the chip as one element: label "Model", value the name,
  then the effort ("Opus 5.5, Xhigh").

### P14 An open chat shows the MCP chip where the row has room (2026-11-23)

When the open chat's row has room, as on the Duo cover with "Opus 5.5
[bars] Xhigh" and an empty stretch before the ring, it should show the MCP
connectors (product owner, 2026-11-23). The web puts the same MCP badge after the model
selector in the open chat (`AgentChatInput.tsx:1351-1366`, servers from
`AgentChatPageView.tsx:752-754`), labeled "Add MCPs", "1 MCP" or "N MCPs"
(`ChatToolBadges.tsx:230-235`) and shown once an enabled server exists
(`AgentChatInput.tsx:1360-1362`).

- The open chat composer shows New chat's MCP chip, with the same menu and
  Manage sheet, after the model chip. The plus menu's MCP row stays.
- What gives way when the row is short, first to last: the ring's
  percentage (the ring stays; its VoiceOver label and popover still give
  the number), then the MCP chip, then the model name, which truncates.
  The percentage yields only to the MCP chip; without it the percentage
  shows from 466 pt as before (P12). On the Duo cover this shows "2 MCPs"
  without the percentage.
- The MCP chip never shrinks and never wraps in the open chat; it leaves
  the row instead. On iPad the open chat keeps inactive MCPs in the plus
  menu only. Both forms of New chat follow P13, including "Add MCPs".
  The web instead moves badges that do not fit into a "+N" popover
  (`ChatToolBadges.tsx:109-197`); iOS has the plus menu's MCP row for
  that.

### P15 A text selection holds a following transcript (iOS only, 2026-11-23)

The web has no selection rule: only a scroll gesture stops following
(`site/src/vendor/message-scroller/components.tsx:213-282`,
`use-message-scroller-controller.ts:763-784`). A DOM selection survives as
the page scrolls, so Cmd+C still works. On iOS, SwiftUI's text selection
takes the touch from the scroll view, so `isTracking` never stops following,
and the edit menu closes as the view moves under it. In trials without the
hold the menu stayed open at 5 s in 0 of 10 long presses; with it, 10 of 10.

- A long press that begins while following holds the view where it is;
  output keeps arriving below. While reading, a long press changes nothing.
- If the press ends with a text selection, the hold lasts until Copy or any
  pasteboard write, the next tap in the transcript, or the selection going
  away (checked on layout passes while held). The view then scrolls to the
  end, animated, and follows again. A press that ends without a selection
  (a bubble's context menu) follows again at once.
- A drag, the jump button, sending, or Show in Chat ends the hold through
  their own scroll, with no jump back.
- When the keyboard leaves as the selection takes first responder, the held
  row stays where the new end leaves it instead of jumping back up.
- When the turn ends under a selection, the persisted answer replaces the
  streaming row that holds it. Removing that row made the collection view
  resign the selection inside SwiftUI's update; the resign asked a
  `_UIHostingView` whether it can become first responder, which updates the
  same AttributeGraph again, and the app spun at 100 percent CPU
  (`AG::Graph::print_cycle`). The transcript now resigns that responder
  first, on the next main queue turn, then applies the newest content. Only
  a responder inside a removed row is resigned; the composer keeps focus.

### P16 The Duo closed lists show a large title (iOS only, 2026-11-23)

docs/11:48 says the Agents and Workspaces lists start with the title
collapsed. On the closed Duo the status bar shares the bar row, and an
inline title overflows it even at 20 pt with no spacer, so the page lost
its name. These two lists show a large title there instead. The other
layouts keep the design's behavior.

### P17 The chat list slides over a conversation laid out once (iOS only, 2026-11-25)

Showing or hiding the chat list beside a long chat animated the
conversation's width, which laid the whole transcript out on every frame
and dropped about half the frames. The conversation now takes its new width
in one layout pass and slides from where it was, and the list moves above
it. With Reduce Motion the list fades and nothing slides. When the right
panel opens or closes in the same change as the list, the width still
animates, because the closing panel keeps its place while it slides out.
The top bar's buttons that come and go with the list fade in place instead
of morphing into their neighbour.

### P18 A built-in demo, with device-only copy (2026-12-05, Android 2026-12-21)

App Review cannot sign in to a deployment someone else hosts, so the app has
a demo anyone can open from Welcome. It runs the app as it is against a
deployment that lives in the app's process (`CoderDemo` on iOS and
`DemoServer` on Android): no account, no network, nothing saved.
The web has no such mode, so its copy has no web
source (handoff rule 2). All of it is device-only copy that follows the
handoff's voice for device-only screens. Approved copy:

| Where | Copy |
|---|---|
| Start page | "Try a demo" (P131) |
| iOS: a badge left of each page's title, in wide windows under the account picture, which leaves the demo at once | "Demo" (spoken "Exit Demo") |
| iOS: the account panel's head, with a picture of a duck | "Demo user", "Signed into Coder demo" |
| Android: a badge left of each page's title, which leaves the demo at once (2027-01-02) | "Demo" (spoken "Exit Demo") |
| Android: the head of the account panel and of Settings, with a picture of a duck | "Demo user"; in the panel also "Signed into Coder demo" |
| The Settings row that stands in for "Sign Out" | "Exit Demo" |
| Where a deployment's host shows (the deployment pill, the Settings account row) | "Coder Demo" (Android: "Coder demo") |
| Android, unavailable deployment link or demo startup failure | "Not available in the demo." |
| The demo account | "Demo User" (`demo`), organization "Demo" |
| The demo's models | "Demo Fast", "Demo Deep", provider "Demo models" |

The demo's content is fiction written for it: the chat titles, summaries and
messages, the projects with their instructions, the personal skill, the
workspaces with their build and agent logs, the templates and the pull
requests in `shared/demo/assets/demo`, and the scripted replies in
`replies.json`, which answer whatever the user sends. `ios/tools/demo/build_fixtures.py`
generates the initial samples. The checked-in fixtures also contain later
additions. The replies read as an agent's ordinary work on that fiction.
The badge, not the reply, says it is a demo.

The demo's deployment is `https://demo.coder.invalid`, a name that cannot
resolve. The app never shows that host as a deployment: `DeploymentID.displayHost`
gives "Coder Demo" for it.

### P19 Check My Agents runs on a locked device with counts only (iOS only, 2026-12-08)

The Check My Agents intent is read-only, so its authentication policy is
`.alwaysAllowed`: a morning automation runs it while the phone is locked.
While the device is locked (`isProtectedDataAvailable` false) it gives
counts only, ending in "Unlock to see which.", and no chat title reaches
the dialog, the Shortcut's result or the snippet. The same holds while the app
lock is on (P105). Other intents keep `.requiresAuthentication`.

### P20 The usage ring's menu switches organizations (2026-12-09)

The web picks the organization whose AI spend it shows in the navbar user
menu (`UserDropdownOrgSelect.tsx`), not in the ring's menu. In the app the
ring's menu is where AI spend shows, so for users in more than one
organization it leads with the same picker, an inline list that keeps the
menu open, and Settings > Usage has it as a select. One choice holds for
the session and both places; a new account session starts from the web's
default (the `organization_id` organization, else the first). While an
organization is picked an unlimited spend keeps an empty, normal ring, so
the picker stays reachable, and the menu reads "$3.00 used · Unlimited".
The sections keep the agents page's copy and add the user menu's "AI
requests are paused until" line. The organization rows show initials, not
the organization icon. The code lives in `UsageKit` in CoderUI, not in a
feature package, because AgentsFeature (the ring) and SettingsFeature
(Usage) both use it and feature packages never depend on each other (as
SkillsKit).

### P21 Startup logs open as their own screen (2026-12-09)

The web shows an agent's startup logs in a "Logs" panel inside the agent
row, opened by default while the agent has trouble (`AgentRow.tsx:179-188`).
The app gives every agent a "Startup logs" row in its section instead, which
pushes a screen in the workspace's stack on a phone and opens a sheet on a
wide screen, as the build log does. Nothing opens on its own: the row's
badge shows the scripts still running while the agent starts and a warning
when it failed or timed out starting or a script failed. The screen keeps
the web's "All logs" and per-source tabs, their order and default tab, and
marks each source's run in "All logs" with the web's colored dot, or a play
glyph for "Startup Script"; it does not fetch source icons. It adds a search
that filters the selected tab's lines. Copy and Share (in place of the web's
per-source download) hand over the lines shown, as plain text without ANSI
codes, in a `{agent}-{suffix}.txt` file named as the web's download. A
stream that ends shows "Unable to watch …" inline with Retry, not a toast.
On Android the stream reconnects by itself, so the notice shows only after 30
seconds without one, as on the web since coder/coder#33452.

### P22 A sub-agent's parent and pull requests in the chat header (2026-12-10, Android 2027-01-01)

The web's chat top bar shows a sub-agent's title as "Parent › Child", with
the parent as a link, and a pull request pill beside it
(`ChatTopBar.tsx:126-131`). On a wide screen the app's header does the
same, and the pill hides while the side panel is open, as the panel shows
the pull requests. A phone's navigation bar has no room for two titles, so
a compact sub-agent chat keeps its own title in the bar and shows a "Parent
chat" strip under it that names the parent and opens it. The strip shows
once the parent has loaded and not when the fetch fails, as the web hides
the link. Opening the parent goes back when the parent chat is open under
this one (on iOS at any depth), so the stack does not grow on a round trip,
and pushes the parent otherwise (from search, a link or the list).

A phone shows no pull request pill. The bar was measured on an iPhone 17e
with a capsule beside the title: the title kept 17 characters with one pull
request at the default text size, 12 at the largest accessibility size, and
10 with three pull requests ("N PRs") at that size, which is below the 12
the title needs to stay readable. The pull requests stay in the chat's …
menu there, each with its state glyph in color.

On Android the pull request button is in the header from 600 dp, while the
panel is closed. Several pull requests share one button with their count, which
opens the same list as the chat's menu. A narrow window has them only in the menu.

### P23 Workspace sharing opens as a sheet with a read-only view (2026-12-10)

The web's "Share" button opens a popover for a user who can share the
workspace (`ShareButton.tsx`). The app opens "Workspace sharing" as a sheet
from the workspace's … menu on a phone and from a share button in the header
on a wide screen. The user-or-group search pushes a list inside the sheet
that leaves out everyone already shared with, and each role menu shows the
role's description under its name, which the web's select shows in its
options. A change posts the web's success message to VoiceOver instead of a
toast, and a failed change shows its error above the list.

The web shows a read-only list to a user who can read the workspace but not
share it, on its settings page. The app offers the same list as "View
access" from the same entry, but only once the organization's sharing
setting has loaded and allows sharing, so a deployment without the
enterprise route, or with sharing off, shows no entry at all. The read-only
list hides the empty state's "Add a member" hint. The restart warning
after a removal clears on any later add, not only when the removed member
is added back. The demo user cannot share and the demo answers that sharing
is disabled, so the demo shows no entry.

Android opens the sheet from a "Share" or "View access" row next to
"Parameters" on the workspace page, on every screen size. TalkBack reads the
success message.

### P24 Ports open as a sheet from the workspace and the chat pill (2026-12-10)

The web opens "Open ports" as a popover from the workspace's port forward
button (`PortForwardButton.tsx`). The app opens the same lists as a "Ports"
sheet from a Ports row in the workspace detail screen's Open section, and
from "Manage sharing" in the chat's workspace pill, which on the web links
to the workspace page. The "Share port" form pushes inside the sheet. Both
entries read one shared ports cache key, so a change in the sheet shows in
the pill. The detail screen keeps its inline port rows. The listening
protocol is kept per workspace under the web's key and applies to the
sheet, the inline rows and the pill.

The web shows the port forward button only with a wildcard host and the
agent's port forwarding app (`canShowPortForwarding`). The app gates the
inline port rows and the Ports row the same way, so a deployment without a
wildcard host, and the demo, show no port rows. The controls need the
update permission on the workspace, which the server checks; without it
the shared ports show read-only. A change runs one at a time and a failed
change shows its error above the lists. A template that does not report
its widest level shares as an unrestricted one, and the shared section
waits for the template to load. Disabled levels stay listed in the level
menu and a footnote under the shared ports explains why, since a menu item
has no tooltip. The form starts at the level the web's quick share uses
(Organization when the template's widest level is Organization, otherwise
Authenticated), where the web's form always starts at Authenticated, so an
organization-only template does not open the form on a disabled level. The
form keeps its values when the change fails.

`PortsFeature` is the one feature package that other feature packages
depend on, because the workspace detail screen (WorkspacesFeature) and the
chat pill (PanelFeature) both present the sheet.

### P25 Build history and build timelines in the workspace detail (2026-12-10)

The web shows a workspace's builds in a sidebar on the workspace page
(`HistorySidebar.tsx`) and a build in its own page
(`WorkspaceBuildPageView.tsx`). The app lists the builds in a "Build
history" screen, opened from a row under the workspace detail's sections
and from the detail's menu. It pushes on a phone and opens in a sheet on a
wide screen, like the startup logs. A row opens "Build #N", which pushes
inside the history. The history reads 25 builds at a time behind "Show
more builds", like the web, and the detail refreshes it when the latest
build changes. A failed later page keeps the loaded rows and shows a retry
under them.

"Build #N" shows the web page's stats, the failed delete and overflowed
log notices and the build log, which reuses the detail's build log
screen. The latest build follows the detail's live copy, so it streams
while it runs. The web shows the build timeline only on the workspace
page (`WorkspaceTimings.tsx`). The app shows it collapsed under the
detail's agents for the latest build, and on every "Build #N". A stage with more than one resource or script opens its rows,
pushed on a phone and in a sheet on a wide screen.

The app reads the timings once the job completed. P75 says when it reads them
again. A screen left before the reads ended reads again when it returns. The web keeps a timeline with no provisioner or no agent
connection timings in its loading state for good, which a stop or delete
build always is. The app hides the timeline once the reads end with
nothing to draw, so a stopped workspace does not show a spinner.

Android opens the history and each "Build #N" in one sheet on every screen
size. "Build #N" also lists the build's parameter values, in the order of
the template version. A value that the version masks or does not describe
reads "Hidden value".

### P26 Workspace notices and read-only parameters (2026-12-10)

The web shows a workspace's notifications as pills in the page's top bar
that open popovers (`WorkspaceNotifications.tsx:48-245`). A phone has no
room for that bar, so the app shows each notification as a card at the
top of the workspace detail: under the header and above the actions on a
phone, under the pinned header on a wide screen. Cards show in build mode
too. Warnings come first, then info, each group in the web's order.

The notices and their web conditions:

- An update is available: the workspace is outdated. The app reads the
  template's active version only while the workspace is outdated
  (`WorkspaceReadyPage.tsx:128-131`) and shows its message as Markdown,
  clamped to about three lines with More and Less.
- Autostart has been disabled: replaces the update notice when an update
  is required (`require_active_version` or automatic updates `always`),
  autostart is set and `resolve-autostart` reports a parameter mismatch.
  The app reads `resolve-autostart` only in that case.
- A startup script has failed, or the agents need attention: the
  workspace runs and is unhealthy. The web's detail text points at the
  agent rows' health tooltip, which a phone does not have, so the app
  says "Open an agent's startup logs to view its health details." Restart
  needs `updateWorkspace` and is not offered for a failed startup script.
  Troubleshooting opens the first agent's troubleshooting URL.
- Workspace is dormant: only with the `advanced_template_scheduling`
  entitlement, with the unused time, the dormant day and the deletion
  time when one is set. Activate runs the page's activate.
- Workspace build is pending: the build is pending with a queue, shown
  five seconds after the build was created. The web checks on a timer;
  the app schedules one check for that moment and hides the notice at
  once when the build leaves the queue.
- The template is deprecated, with its Markdown message.

The notice buttons run the detail's own update, restart and activate, so
their confirmations and ephemeral parameter checks are the same as the
action row's. "Build #N" shows no notices.

"Parameters" opens from a row beside "Build history" and from the
detail's menu, pushed on a phone and in a sheet on a wide screen. It is
read-only: the latest build's values (`WorkspaceParametersPage.tsx:69-77`)
are evaluated against its template version once, and each parameter shows
its label, a red mark when required, the Immutable and Ephemeral badges,
its description and its value. An option shows its name, a masked input
shows dots and VoiceOver says the value is hidden. The badges' tooltip
texts sit under the list, each after its badge's name and only for a
badge some parameter carries. A failed read shows the server's message
and detail, else "Couldn't load the parameters.", with Retry. Editing stays in the dashboard: "Edit in
dashboard" opens `/@owner/workspace/settings/parameters`. Since B51 this read-only
screen is what a user without `updateWorkspace` sees; anyone who may update the
workspace gets the form of P33.

### P27 The project icon picker (2026-12-10)

The web's icon field opens an emoji and icon picker (`IconField/EmojiPicker.tsx`,
frimousse with Emojibase data and Coder's built-in icons). The app's icon
field keeps its text field, shows a 28 pt preview tile and an "Emoji" button
that opens the picker: a popover beside the button on a wide screen, a sheet
at medium and large heights on a phone. Picking fills the field and clears
its error.

- Data: `ios/tools/emoji/build_emoji_data.py` writes `EmojiPickerData.json` from
  `emojibase-data@17.0.0` (checked by SHA-256) and the icon list from
  coder/coder `5f61a045ab` (`theme/icons.json` minus
  `theme/deprecatedIcons.ts`, 147 icons), as the web filters them: no
  components group, emoji the Apple set ships, skin tones only when all five
  ship. A rerun leaves the files unchanged.
- Emoji draw from the system emoji font; icons load from the deployment's
  `/icon/<file>`. A picked emoji is stored as the web stores it,
  `/emojis/<code points>.png` without the presentation selector, skin tone
  and ZWJ sequences kept, and a stored emoji path is drawn locally from that
  value instead of fetched.
- The skin-tone button cycles none, light to dark and back, and is kept
  across launches, as frimousse keeps it. Search ranks label matches over
  tag matches and groups results by category; a category tap clears the
  search and moves to it.
- The grid has the web's nine columns at the default text size and drops
  columns at large Dynamic Type sizes.
- SVG icons, and images with the web's dark-theme modes
  (`theme/externalImages.ts`), are drawn by `SVGRasterizer`: one offscreen
  web view, the icon as a data URL under a `default-src 'none'` policy and a
  block-everything content rule list, so an SVG's scripts never run and its
  links never load. Icons over 512 KB, or that take over 5 s, keep the
  letter tile and are tried again after a minute. Requests for one icon
  share one fetch and one render.
- The demo serves the 147 built-in icons, and its Design system project has
  an SVG icon.

### P28 Sign-in keeps requiring the OAuth2 provider and client registration (2026-12-10)

Replaced by O18 (2026-12-29): the app also takes a pasted session token. The
findings below still hold for browser sign-in.

The app cannot sign in if either OAuth2 requirement is missing. At coder/coder `origin/main`
`ec83899600b`:

- The OAuth2 provider defaults to off: "OAuth2 Provider Enable",
  `CODER_OAUTH2_PROVIDER_ENABLE`, default `"false"`
  (`codersdk/deployment.go:2993`). While it is off, every `/oauth2` and
  discovery route returns 404 (G1).
- Dynamic client registration is a runtime setting stored in the database,
  disabled until an owner turns it on (`coder oauth2-provider dcr enable`,
  `cli/oauth2provider.go:38`; `GET /api/v2/oauth2-provider/settings`,
  `coderd/oauth2.go:290-378`). A setting that was never configured counts as
  disabled (`coderd/oauth2provider/registration_test.go:34-60`) (G2).

So Q7 stands: onboarding detects both and names them in "Ask your
administrator" (`connect.advice.admin.*`). The app adds no session-token
paste or `/cli-auth` copy path, which would break rule 1 of
`handoff/docs/01`: the app signs in only through the deployment's OAuth2
server with the authorization code flow and PKCE.

A server change could remove the registration requirement: a built-in public
client for the app that exists whenever the provider is on.
It would not remove the provider requirement.

### P29 Preview tabs keep the account's preview storage (2026-12-10)

Panel preview tabs (B46) keep B30's storage: one
`WKWebsiteDataStore(forIdentifier:)` per deployment and user. This isolates previews from dashboard cookies:

- No dashboard cookies are shared. The app signs in with OAuth2 bearer
  tokens and has no dashboard session; the store only ever holds what
  preview hosts set.
- It is per user, so a preview session never passes to another account on
  the device.
- It is removed on sign out, account removal, session expiry and demo exit
  (`AppPreviewDataStore.purge`).

The preview sign-in itself is automatic (the preview host asks, the app
signs in once per load), so a non-persistent store would cost a sign-in on
every open and relaunch but protect nothing more. The store mainly keeps the
previewed app's own state: its cookies, local storage and caches, as the
browser keeps them for the web.

Android keeps the same storage in a WebView profile per deployment and user
(`androidx.webkit` `Profile`), never the default one that every web view of the
app shares. A WebView without profiles shows no previews. WebView cannot delete
a profile the running app loaded, so signing out clears it and the next launch
deletes it.

The preview host refuses service worker scripts, and the apps rely on that
(2027-01-01).

### P30 Terminal alerts stack their action on a phone's narrow panel (2026-12-10)

The web shows each terminal alert as one row: icon, text, action, Dismiss
(`WorkspaceTerminalAlerts.tsx:183-225`). The app keeps that row where it
fits, and on a narrow terminal keeps one alert block with the action under
the text instead:

- A message that fits on one line keeps the web's row at any width
  ("Trying to connect..." and the exited alerts on the iPhone 17e).
- A message that wraps keeps the row while its text gets at least 200 pt
  beside the action (the iPad and open Duo panels). Below that, as in the
  390 pt panel sheet, the icon, text and Dismiss stay on the first line and
  the action goes under the text, aligned with it.
- At accessibility sizes the icon goes above the text and the action under
  it.
- The alert takes at most 45% of the terminal screen; a longer message
  scrolls inside the row, its bottom edge faded while more is below, keeping
  the icon, the action and Dismiss on screen. Only the long messages at
  accessibility sizes reach it: uncapped, the starting message took about
  60% of the 17e sheet at AX5. A two-line message (exited at AX5, about
  41%) never scrolls.

In the 390 pt sheet the row would leave the text about 120 pt beside
"Refresh session": the starting message wraps to 7 lines instead of 3, and
the start error to 12 instead of 4, taking rows from the terminal above it
(implementer scratch `b47/e-bothways.jpg`, default size, stacked then one
row for each).

### P31 Tool card headers show the web's label (2026-12-10)

Tool card headers show the web's label (`ToolCall.Header`,
`ExecuteTool.tsx:95-99`), for example "Ran go test for 2.4s". The command or
path used to be the header, in monospace (docs/10 "monospaced primary
input"). The full command and path stay in the expanded card: the terminal
shows `$ command`, and file and diff bodies have a path header. The app
keeps these differences from the web:

- The execute and process output cards keep the `exit N` badge for a
  non-zero exit code. The label says "Ran" or "Failed to run" but not the
  code, and the web shows the code nowhere in the header.
- A command killed by a signal keeps its "Killed (SIGKILL)" or "Terminated
  (SIGTERM)" badge. The web shows an icon with that tooltip, and a phone has
  no hover.
- The write and edit cards keep their `+N −M` stat in the header. The web
  shows it in the diff box only. On a phone the card is often collapsed.
- `read_file` shows the full path above the file's content when expanded.
  The web hides the file viewer's header (`ReadFileTool.tsx`,
  `disableFileHeader`), so the path would show nowhere.
- At accessibility sizes the label takes up to two lines, the execute
  duration goes on the line under it, and the icon and the trailing items
  center on the label's first line. Every other size keeps one line with
  the duration after the label. In both layouts the label truncates and the
  duration never does.

### P32 Running labels shimmer, except under Reduce Motion (2026-12-10)

A running tool's label and the live "Thinking" / "Interrupting" row shimmer
as on the web (`ChatElements/Shimmer.tsx:18-60`, `tools/ToolCall.tsx:288-301`,
`AssistantOutput.tsx:22-24`): a band of `surface-primary` sweeps left to
right across the secondary text every 2 s. The app keeps these differences
from the web:

- Under Reduce Motion the label is plain secondary text, with no band. The
  web keeps the sweep there: Motion's `reducedMotion="user"` turns off only
  transform and layout animations, and the sweep moves the background. The
  app's other motion (the skeleton pulse, `WorkingSpinner`) already stops
  under Reduce Motion.
- The band is a Core Animation move on the media clock (`ShimmerBandView`),
  so every band on screen is in phase and the app does no work a frame. Its
  width is 0.6 of the label's, the web's spread of 2 px a character on each
  side at 13 px. Do not move it back to a SwiftUI `TimelineView`: one that
  recolored each label every frame cost the app 18.0% of a core with eight
  running cards (iPhone 17e simulator), against 0.1% for the Core Animation
  band. The band adds 2.3 points to the render server for eight bands (9.0%
  for the spinners alone, 11.3% with the sweep).
- The thinking row used to pulse its opacity; it now shimmers as on the web.
- The header icons, the row arrow and the thinking glyph grow with the text
  up to 1.5x, not 2x: at 2x the wider icon column broke the AX5 killed badge
  inside a word ("(SIGKILL" / ")"), and at 1.5x every header keeps its B48
  lines.

### P33 The parameters form, values kept in memory only (2026-12-10)

"Parameters" is the web's parameters form (`WorkspaceParametersPage.tsx`,
`WorkspaceParametersPageView.tsx`, `DynamicParameter.tsx`) for a user with
`updateWorkspace`; anyone else keeps the read-only screen of P26. Fields:
`input` (text, number, masked with a show button), `textarea`, `dropdown`,
`radio`, `switch`, `checkbox` and `slider`; immutable and `styling.disabled`
fields take no input and wrap their value. `multi-select` and `tag-select`
stay read-only for now and keep "Edit in dashboard" under the form. On a
wide screen the form opens as a page sheet, not B41's form sheet, so it
shows most of a template's fields at once.

- Evaluation is the POST `dynamic-parameters/evaluate` per change, not the
  web's WebSocket: 500 ms after typing in `input` and `textarea`, at once for
  the rest. The endpoint answers every request with id 0
  (`coderd/parameters.go:125-139`), so each request keeps its own number and
  an answer to an older request than the newest one sent is dropped; a newer
  request also cancels the older one in flight. A name the user changed, or
  that the latest build set, keeps its value whatever an answer says, as
  `useSyncFormParameters` does.
- Submit waits until every value has been evaluated, no diagnostic is an
  error and the web's validations pass (number min and max; Android leaves a
  string's regex to the server, P97).
  Only mutable values are sent, with `reason: dashboard` and the template
  version `resolveTemplateVersionId` picks: the active one for a user held to
  it, else the latest build's.
- Labels are the web's: "Update and start", "Update and restart", "Stopping
  workspace", "Starting workspace", and "Restart your workspace?" before a
  restart. The confirmation is an alert, the web's modal; a popover from the
  button hyphenated the message at AX5.
- A restart stops, waits for the stop, and gives up without a start if the
  stop was canceled (`WorkspaceParametersPage.tsx:218-221`); then it starts
  with the values. Either way the screen closes, as the web navigates back.
  The workspace shows Restarting meanwhile, and the restart goes on if the
  screen is closed; a failure then shows as the workspace's build error.
- The values live in the form's model and the submit's task only. They are
  never logged and never written to disk: the restart does not use the
  persisted restart sequence (`PendingWorkspaceSequence`), because masked
  values can be secrets. If the app is killed between the stop and the start,
  the workspace stays stopped and the detail offers Start, as closing the
  web's tab does. A masked field shows its value only while its button is on,
  and hides it again when the app leaves the foreground, so the app
  switcher's snapshot never holds it.
- On iOS leaving the form asks "Discard your changes?" while a value differs from
  what it was (2027-01-01).

### P34 The parameters form on another template version (2026-12-10)

The dialogs that sent the user to the dashboard's parameters page now open
the form of P33 in the app, on the version the web's link names
(`settings/parameters?templateVersionId=`):

- "Update workspace parameters", when an update's start is refused for
  missing or invalid values (`WorkspaceUpdateDialogs.tsx:152-190`), opens it
  on the version the update was going to; "Error building workspace" opens it
  on the web's `parametersVersionId` (`WorkspaceReadyPage.tsx:98-102`): the
  active version for a user held to it, else the latest build's. From the
  list, the app shows the workspace's detail first and the form opens there,
  so closing it lands on the detail as the web's back does.
- `resolveTemplateVersionId` (`WorkspaceParametersPage.tsx:31-52`) still
  decides: a user held to the active version edits it whatever was asked
  for. The web's warning for a form on another version ("The template for
  this workspace requires automatic updates", `WorkspaceParametersPageView.tsx:69-76`
  and `:160-165`) needs such a user on a version other than the active one,
  which that rule never gives, so the app leaves it out.
- A form on a version other than the latest build's says so on top:
  "Updating to template version v12." The name is one `templateVersion`
  read; when it fails the line is left out. The web shows the raw "Version
  ID" above every form instead (`WorkspaceParametersPageView.tsx:222-228`).
- An immutable parameter with a diagnostic shows the web's "Workspace update
  blocked" card in full (`WorkspaceParametersPageView.tsx:151-197`): the
  user cannot fix it, and submit stays off.
- The demo's docker-node v12 changes v11's parameters, so docs-site's update
  needs new values and data-pipeline's is blocked; a demo start the version
  rejects gets the server's 400 with its validations.

### P35 "Go to workspace parameters" from the ephemeral sheet opens the form (2026-12-10)

The ephemeral parameters sheet's "Go to workspace parameters"
(`EphemeralParametersDialog.tsx:36-41`) opens the form of P33 in the app,
on the latest build's version as the web's link names it
(`WorkspaceReadyPage.tsx:405-438`); `resolveTemplateVersionId` still puts
a user held to the active version on it (P34). A user without
`updateWorkspace` lands on the read-only screen of P26, as the web sends
everyone to the page.

- The sheet hangs off the shell, and on a wide screen the form is a sheet
  of the workspace's detail. So Go closes the sheet first and asks for the
  form only once the sheet is gone (`onDismiss`), on every width; a sheet
  closed any other way asks for nothing.
- Go builds nothing: the form's own submit is the build, with the
  ephemeral values the user set, and runs no ephemeral check, as on the web.
- The form starts an ephemeral parameter from the evaluation's value of the
  latest build's values, as the web's first message does
  (`DynamicParameter.tsx:670-677`). The server never carries an ephemeral
  value into the next build (`coderd/dynamicparameters/resolver.go:89-103`),
  so the evaluation's value is the default unless the latest build was
  started with another one.
- The demo's docker-node v12 has an ephemeral "Clear build cache" switch, so
  a v12 workspace's Start or Restart on its page asks first. storefront-api,
  the workspace App Review sees first, does not.

### P36 List parameters in the form: multi-select and tag-select (2026-12-10)

The form edits `multi-select` and `tag-select` parameters, whose values are
JSON string arrays (`DynamicParameter.tsx:347-416`), so P33's "Edit in
dashboard" under the form is gone for every form type the web has.

- multi-select is the web's `MultiSelectCombobox`: the chosen options as
  chips in the input box, each with "Remove {name}", and the options in
  DesignKit's select popover, now with a multiple selection that checks
  every chosen row and stays open, with its search and "No results found".
  A value that is no option keeps a chip with the value itself. The array
  keeps the order the options were chosen in and is encoded as the web's
  `JSON.stringify`, slashes unescaped.
- tag-select is the web's `TagInput`: chips, then a field where "," adds
  the typed tag, as do Return and leaving the field, with the web's hint.
  The web's Backspace in the empty field, which takes the last tag back to
  edit, works with a hardware keyboard only: SwiftUI hears no Delete key
  from the software keyboard in an empty field.
- Unlike the web, an empty or repeated tag is not added, so "," in an empty
  field adds nothing and removing a chip removes that tag only; the web adds
  `""` and duplicates and removes every copy (`TagInput.tsx`).
- An immutable list field, or one during a submit, shows its chips without
  remove buttons and no tag field, like every other field. The web's
  `TagInput` takes no `disabled` prop, so there an immutable tag-select
  stays editable until the server rejects the change.
- A value that is no JSON array starts empty and the server's diagnostic
  shows (`parseStringArrayValue`). Both types are evaluated at once, as
  only typed fields wait 500 ms (`WorkspaceParametersPageView.tsx:78-100`).
- The demo's docker-node v12 has an IDEs multi-select and a Labels
  tag-select; storefront-api's form is unchanged.

### P37 Open questions are gathered above the composer (2026-12-22)

Mike asked for the agent's questions to be gathered and held above the
composer, with an option to collapse them. The card therefore covers every
`ask_user_question` call since the last user message, where the web keeps only
the newest call interactive (`handoff/docs/07-behavior-conversation.md` section
5.7). Android had this first; iOS follows it since 2026-12-26 (#236).

- The questions page with Back and Next, identical questions show once, and
  one user message answers them all in the web's "1. Header: answer" format.
  A single question still sends just its answer.
- Any user message ends them, as it does for the newest call on the web.
- A question that arrives later keeps the answers already given and opens a
  collapsed card again.
- On iOS voice mode reads all open questions, and a notification has answer
  buttons only when one question is open.
- On iOS the card is hidden while the message field has the focus and there is no
  room for the card and one line of the message with its controls, as in landscape
  with the keyboard up. It is back when the keyboard goes. The card of a workspace
  request does the same. Typing into the question card keeps it. The chat header
  leaves in the same way when the line and its controls do not fit below it.

### P38 The Android terminal uses ConnectBot's termlib (2026-12-22)

iOS uses SwiftTerm, which has no Android version. Android uses
`org.connectbot:termlib` (0.6.0 since 2027-01-01), a Compose terminal around libvterm.

| Option | License | Size | Upkeep and fit |
|---|---|---|---|
| termlib | Apache-2.0, libvterm MIT | About 3.7 MB of native code per ABI | Active, made for ConnectBot's SSH client. Has selection, IME input and TalkBack support |
| xterm.js in a WebView | MIT | Small, uses the system WebView | The web's own emulator, but typing and touch selection go through the WebView |
| Termux terminal-view | Apache-2.0 modules in a GPLv3 repository | Small | Not on Maven Central, tied to a local process |

- An emulator that is closed throws on input, and the keyboard can deliver some late. So
  the app closes it one second after its connection ended and nothing shows it.
- Inline images are off, which is the library's default.
- Its `appcompat` and `material` dependencies are left out, as its code uses
  neither.
- The socket stays in app code with the bearer token, so no cookie is needed.
  The terminal follows the same protocol, backoff, 30 s detach and alerts as
  iOS, and P30 applies.
- Control on the key row also applies to the arrows, so Ctrl+Left and
  Ctrl+Right move by word. On iOS the arrows ignore it.
- The app never writes terminal output to a log or to storage.
- Like iOS, the demo has no terminal. With a workspace proxy chosen, the
  terminal connects through it as on iOS: the proxy gets a signed token, never
  the session's own, and after two failed handshakes the terminal goes to the
  deployment itself until a socket opens.

Pasted text goes in as plain text: the app replaces escape characters in it with
the visible sign for them (2027-01-01), on iOS too.

### P39 Android always collapses the agent's steps (2026-12-22)

The app folds the agent's work into its summaries on every server and has no
setting or other rendering for it (product owner, 2026-12-22). It ignores
`collapse_assistant_steps` from older servers. The web dropped the setting in
coder/coder#33939, which is newer than the pinned commit. The display settings
for thinking, shell output and diffs stay, as they apply inside opened steps.

While the agent works, a closed block lists its newest three steps, finished or
running, as on iOS (O15; product owner, 2026-12-24). Consecutive reads share a
row, and "Thinking" stands for a step that has not started. A reply, a question
or a plan ends the block, which then shows its summary. TalkBack announces a
step when it starts, not when it ends.

### P40 Android voice mode (2026-12-23)

Voice mode on Android follows iOS (O2). These parts differ:

- The microphone is off while an answer is read. Android gives a speech
  recognizer no echo cancellation, so it would hear the answer as the user's
  words. **Stop speaking** interrupts it. iOS stops when the user talks.
- Answers are read only by voices that work offline, as other voices send the
  text to a server. Without one, the answer stays on screen.
- Leaving the app or turning the screen off turns the microphone off until the
  user taps Unmute. The screen stays on while the microphone is on. A call also
  turns the microphone off, and unplugged headphones stop the reading.
- A new voice plays a sample, because Android's voices have no readable names.
- A Bluetooth headset plays the answers. Which microphone listens is up to the
  system's recognizer.
- The Quick Settings tile takes the place of the iOS Control Center control.

Both apps have a speed since 2026-12-26 (#237): 0.75, 1, 1.25, 1.5 and 2 times
the voice's own. Choosing one plays a sample. iOS maps them to measured
`AVSpeechUtterance.rate` values, as that rate is not a multiple. On Android 1 is
the rate of the system's settings.

On iOS the voice settings are one choice for every account on the device, the
speed included, as Appearance is (P59). They fit how the user hears, not a
deployment. This is an exception to the handoff's rule that device preferences
are kept by deployment and user.

### P41 Android keeps the work beside a question folded (2026-12-23)

An agent can ask a question, propose a plan or open a preview in the same
message as other calls. The web then unfolds that whole message, so its thinking
and calls appear loose in the chat. Android leaves only the question, plan,
preview or notice outside the working block, and the rest stays folded, as iOS
does under O15 (product owner, 2026-12-23). The same goes for a call that waits for the user.

### P42 Android assistant functions (2026-12-23)

Android offers the three iOS Shortcuts actions (P19) as App Functions, for
assistants on Android 16 and later (product owner, 2026-12-23). These parts
differ or are easy to undo by mistake:

- Ask Coder only fills the new chat's message. The user sends it in the app, so
  no assistant can start an agent. Text joins a draft that is already there.
- Check my agents gives counts without titles while the phone is locked, while
  app lock is on, and before the user has chosen about app lock.
- Open chat and Ask Coder return a screen for the assistant to open. The app
  looks the chat up after app lock, so the assistant never learns which chats
  exist.
- App Shortcuts, the widget and the tile stay as they are. They need no
  assistant.
- The service is off before Android 16, which has no App Functions.
- A title in the answer is one line of at most 100 characters, without hidden
  characters.

### P43 MCP server icons on iOS (2026-12-23)

An MCP server's `icon_url` shows in Settings, in the composer's server menu and
beside its tool calls (product owner, 2026-12-23), loaded as project icons are
(Q9, P27).

- Tool calls draw the icon in its own colors, as the ACP logos do (P7). The web
  flattens it to one gray (`ToolIcon.tsx`), which turns an icon with a filled
  background into a plain square.
- Without an icon, or until it loads, Settings and the menu show the letter tile
  and tool calls keep their usual glyph.
- A system menu row has room for one image, so "Always on" and "Not connected"
  are text under the name instead of the lock and warning glyphs.

### P44 Android shows profile pictures and server logos (2026-12-23)

Android shows the pictures of users and groups and the logos of MCP servers
wherever the web does (product owner, 2026-12-23). It also shows the account's
picture in Settings and the deployment switcher, and a workspace owner's
picture in its details.

- These images load from any HTTPS host without asking, as on the web and as
  icons do on iOS. The deployment's administrators and its sign-in provider
  choose them, not messages. Images in messages still wait for **Load** (P3).
  The requests carry no session credentials.
- A tool call shows its server's logo in color. The web flattens it to one
  color, which turns a logo with a background into a blank square.
- A tool search lists the tools it found. The web shows their names and
  descriptions, and Android adds the logo of the server each tool is from. A
  description is cut after three lines until the user taps it.

The product owner confirmed on 2026-12-29 which images load without **Load**.

### P45 Android's composer shows server logos and no numbers (2026-12-23)

The product owner found the "2 MCPs" label and the context percentage
unnecessary (2026-12-23). This changes P14 for Android:

- The MCP chip is a pill with the logos of the servers that are on, side by
  side. More than three end in "+N". With none on it still reads "Add MCPs".
  P48 says what gives way in a short row.
- The context meter is the track alone. Its fill takes the warning or error
  color when the context needs attention, and is then never empty. Its popover
  has the percentage and the token counts.
- The model chip shows the effort as four bars, filled as on iOS (D89-3), without
  the word that iOS puts beside them (P13). The model picker names the effort.
- The plus menu's MCP row shows the same logos instead of the count.
- Screen readers still hear the number of servers, the percentage and the effort.

### P46 The open steps card on iOS is one tight list (2026-12-23)

Inside an open steps card, thoughts, calls and the live status are rows that touch
(product owner, 2026-12-23: the old spacing was "extremely huge"). They were 44 pt
with 8 to 12 pt between them.

- The closed card is a window onto the open one (product owner, 2026-12-29). Both
  use one row: a 20 pt icon column, labels at 44 pt and a trailing slot that is
  always reserved, so times end at the same place. Rows stay 32 pt high. The
  tally stays under the open list.
- The closed card shows its steps in the order they ran.
- In both states a failed step has the red triangle in the place of its icon and
  its exit code before the time, and a running one its icon in blue.
- A toggle in the transcript moves: the row unfolds and the rows around it slide.
  The layout itself still lands at once, only layers move, so no text runs over
  other rows. Reduce Motion turns it off.
- A thought looks like a call: a light bulb, gray text, its time and a trailing
  chevron, on the same columns. The web and the handoff draw a leading chevron
  and body text. That stays for thoughts outside the card.
- Text between the steps is 15/22 and starts on the label column, with 14 pt above
  and 16 pt below. No divider touches it. At accessibility sizes it starts at the
  card's padding.
- A tool card outside the steps card keeps its 44 pt header.

### P47 The iOS composer drops its labels: bars, server icons and a context bar (2026-12-23)

The product owner found the effort label, the "2 MCPs" label and the warning
glyph unnecessary (2026-12-23). This changes P9, P12, P13 and P14 for iOS:

- The model chip shows the name and the effort bars, without the level's name.
  The picker and VoiceOver still name it. At accessibility sizes the bars stay
  beside the name.
- The MCP chip is a pill with the icons of the servers that are on, side by
  side as on Android (P45). More than three end in "+N". With none on it reads
  "Add MCPs", which an open chat shows only with room.
- In an open chat the pill always shows while a server is on (product owner,
  2026-12-24): first the model name truncates, to about five characters, then
  the pill shows two icons or one, then it moves to a row under the controls.
- Context usage is the web's bar with its compaction marker at every width, in
  place of the ring and the percentage. The context sheet has the percentage.
- The bar's fill also carries the pinned context's state: the warning color for
  a resource issue, red for an error, and at least a sliver of it when little is
  used. The web shows a glyph beside the bar. VoiceOver still reads the note.

### P48 Android's MCP pill always stays in the composer (2026-12-24)

The product owner wants the model and the MCP pill to always fit in the composer
(2026-12-24). This changes O11 and P14 for Android:

- New chat's MCP pill sits beside the model, as in an open chat, and no longer
  below the composer.
- New chat has no context meter, because nothing is in the context yet. An open
  chat keeps it.
- In a short row the model's name is cut with an ellipsis first. When it is down
  to a few letters the pill shows two logos or one, but it never leaves. With
  Planning on in a very short row, Planning moves under the model.
- New chat's message field starts 120 dp tall instead of 52 dp, at most 40
  percent of the window as before.
- 2027-01-02, for the narrow panes of a wide window and every other short row: with no server
  on, the pill first loses its text "Add MCPs" and keeps its icon. Then the model's name
  shortens. Where less than about four letters would be left, the name goes completely, and
  TalkBack still says it. Where the model and the pill would still lie on each other, the
  context meter leaves the row, as in a window of 600 dp with the open rail. It comes back
  when the rail is closed.

### P49 iOS quick actions, and leaving a locked account (2026-12-24)

- The app icon offers New chat and Workspaces, and "Needs you" with a count while
  chats wait on an answer. It opens the first of them. The chats are those "Check
  My Agents" counts, read when the app leaves the screen, so the count can be old.
- "Needs you" is hidden while the app lock is on, and never shows a chat's title.
  New chat needs access to Agents. Signed out there are no actions.
- The lock screen has Sign Out, with a confirmation. Other accounts that are still
  signed in stay behind the lock, also after signing in to a new one.
- Android's "Switch deployment" on Welcome has no iOS twin, because iOS starts at
  the deployment URL when accounts are saved. There a recent deployment that is
  still signed in now opens without the browser.

### P50 iOS: found tools, build parameters and dashboard links (2026-12-24)

- A `find_tools` result shows each tool with its MCP server's logo, as on Android
  (P44). The server is the one with the longest slug that starts the tool's name.
  A description past three lines opens on a tap.
- Build #N lists the parameter values the build ran with, as on Android (P25). A
  value the template version masks, does not describe, or cannot be asked about
  reads "Value hidden".
- Settings links to the dashboard's account and security pages, and Notifications
  to its notification settings. The demo has none of them.

### P51 iOS shows profile pictures (2026-12-24)

iOS shows the pictures of users and groups where Android does (P44): the account
button, Settings, the deployment switcher and the sharing sheets of chats,
projects and workspaces.

- They load as project and server icons do, from any host without asking. Only
  the current deployment's own host gets the session's credentials.
- Avatars stay round on iOS. A photo fills the circle. A deployment's own icon or
  emoji is drawn inside it, so its corners are not cut.
- Without a picture, or until it loads, a user has initials and a group a glyph.
  In sharing sheets this replaces the person glyph.
- The usage menu draws an organization's icon the same way.
- Screen 06 after sign-in keeps the initials: no icon loader exists before the
  account opens.

### P52 Android opens attachments in the app (2026-12-24)

The product owner wants attachments to look as good as on the web, with quick
previews of pictures, videos, PDFs and text (2026-12-24). Cards, the pill's
stack of thumbnails, the expired state and the workspace file chip follow
`AttachmentBlocks.tsx`, `MessageAttachmentCard.tsx`, `TurnAttachments.tsx` and
`WorkspaceFileChip.tsx`. The app goes further than the web in these points:

- PDFs and videos open in the viewer. The web only downloads them. SVG and
  every other type stay a download, as on the web.
- Cards load a preview without a tap: a PDF's first page and the first 150
  characters of a text. A stored video shows only a play symbol, because a frame
  would need the whole file, which can be 100 MB.
- A single picture keeps its shape, up to 240 by 200 dp. Several in one message
  are 112 dp squares.
- One viewer replaces the dialogs. A swipe goes through the files of the same
  message, answer, draft or overview, like the arrow keys of newer web versions
  (coder/coder #33759). It skips expired files and downloads.
- PDFs are drawn from memory, and videos play from a file that has no name on
  disk. Nothing of an attachment stays on the device unless it is saved, shared
  or copied.
- The viewer also shares a file and copies a picture or a text, as on iOS. Other
  apps read the file from the app's cache, which keeps the last shared and the
  last copied one until the next start or sign-out. From the overview, **Show in
  chat** goes to the message of a file, on an older page too. The files of an
  answer are at the end of its turn (P67), so it goes there.
- A video the user sends goes into the workspace, as before. The server has no
  route to read it back, so it has a preview only before it is sent.

### P53 Android uploads big files and offers to start the workspace (2026-12-24)

The product owner could not upload 200 MB into a chat's workspace, and wants the
composer to offer a start when the attached workspace is stopped (2026-12-24).
iOS follows with the same wording. The web has no such offer.

- A file may take as long as it needs while bytes move. An upload ends after one
  minute without progress, or five minutes without an answer after its last
  byte. Every other request keeps its 15 seconds. The server has no size limit
  for workspace files (`postChatWorkspaceFile`), but a proxy in front of it can
  refuse one with 413, which has its own message.
- The chip shows the percentage. The screen stays on meanwhile. An upload goes on
  through a rotation and in other chats, but not when the system stops or
  freezes the app in the background.
- A file for a workspace that is stopped waits, and a line under the chips offers
  "Start workspace", or "Update and start" where the template requires it. The
  upload begins by itself when the agent connects, whoever started the workspace.
  Send skips the file while the workspace is stopped and waits while it starts.
- New chat works the same for its selected workspace. The file still goes up when
  the chat is created.
- Files over 10 MiB that are not images stay refused in both apps, as in
  coder/coder (product owner, 2026-12-30). Images are made smaller, and a type
  that goes to the workspace, such as a zip, does not have this limit.

### P54 iOS: large files upload to the workspace (2026-12-24)

A file that goes to the chat's workspace has no size cap in the app.

- The app maps a copy of a picked file instead of reading it into memory.
- The chip shows the percent sent and a thin bar.
- The connection may stay silent for 5 minutes, where the system's default is
  60 seconds: the server answers only once the workspace has the whole file.
- A 413 without a server message says that a proxy refused the file, and a
  dropped connection says so. A failed file has a Retry button. In New chat it
  queues the file for the next send.
- A file queued in New chat reads "Waiting to upload...", not "In workspace".
- An upload goes on after the user leaves the app (2026-12-26, #238). The app
  asks for a continued processing task once files have uploaded for two seconds,
  or when the user leaves earlier. iOS shows it with its progress and a way to
  stop it. The text counts the files and names none, because it also shows on
  the Lock Screen.
  - A background `URLSession` was the other choice. It repeats a failed request
    by itself, which could store the file twice, it cannot renew the token, and
    New chat would still have to send its message after the upload.
  - The server is silent until the workspace has the whole file, and iOS ends a
    task that looks stalled. So the last tenth of the progress is that wait, and
    the progress creeps on between known steps.
  - One task covers New chat from the upload to the sent message.
  - When iOS or the user stops the task while the app is away, the file says so.
    A workspace file has its Retry button.
  - Closing the app from the app switcher ends the upload. The chat, or New chat,
    then names the files that did not finish the next time it opens. New chat
    also brings back its prompt. The record belongs to one deployment and user.
  - A file that still waits for its workspace to start does not wait in the
    background.

A stopped workspace also takes files, in a chat and in New chat.

- The chip offers "Start workspace", or "Update and start" when the template
  requires its active version. It starts at once, without the workspace page's
  question about one-time parameters. A start that fails shows why on the chip.
- The upload begins by itself once an agent connects, whoever started the
  workspace. In New chat the file then waits for the chat, as before.
- Send leaves a file out while its workspace is stopped, with the usual notice,
  and waits while the workspace starts.

### P55 iOS: answer a question or retry a build from the notification (2026-12-24)

- A chat's single question shows its choices as buttons, and Reply takes other
  text. The answer is the message the question card sends, with the chat's own
  model and tools. Several questions in one call, or more than nine choices,
  still open the chat.
- A failed automatic build has "Retry build", which repeats the build without
  the workspace page's question about one-time parameters. Only the owner's
  notification has it, and it never repeats a delete.
- The buttons need an unlocked device. With the app lock on there are none, and
  no text either (P94).
- Before it sends, the app checks that the question is still open or that the
  failed build is still the latest. When nothing went out, the notification
  comes back and says so.
- There is no Stop: iOS has no notification for a working chat.

### P56 iOS: share from another app into a new chat (2026-12-24)

- "Coder" in the share sheet takes text, a link, up to 10 images and up to 10
  files. It has no form of its own. It opens the app on New chat, where the
  text joins the draft on a new line and the files attach as picked ones do.
- A page's title goes above its link.
- A file that can only go to a workspace stays on the draft without one, and
  joins the workspace the user picks.
- The share waits for sign-in, for the app lock and for the page to load, for
  up to a day. Closing New chat before the page takes it drops it. The demo
  does not take it.
- iOS gives a share extension no supported call to open its app. The extension
  asks the application object in its responder chain. When that fails, it says
  to open Coder, and the app takes the share then.
- The extension hands the share over in the app group `group.<app id>`. A
  development build on a device is signed without the group, so there the
  extension says that it could not share.

### P57 Android uploads go on in the background (2026-12-24)

The product owner chose this over keeping the app open. It amends P53.

- On Android 14 and later a user-initiated data transfer job runs while files
  upload, so the system does not freeze the app. It has no time limit, unlike a
  `dataSync` foreground service, and needs no declaration in Play.
- After three seconds a silent notification counts the files and shows the
  percentage. It names no file, because it also shows on the lock screen.
- The upload itself stays in the app. Closing the app from the recent apps ends
  it, and the file leaves the draft, which never keeps unfinished uploads.
- Android 13 has no such job, so uploads there still need the open app.

### P58 iOS: a Live Activity for a working agent (2026-12-24)

- A chat of the user's own that works shows on the Lock Screen and in the
  Dynamic Island with its title, the deployment, the time it runs and Stop. A
  tap opens the chat. At most three show at once.
- Settings, Notifications has "Show working agents". It is on by default, as on
  Android, and iOS asks about it once itself.
- iOS starts one only while the app is on screen, and suspends the app about
  30 seconds after it leaves. There are no pushes for Live Activities (P87), so
  after two minutes without a check the text changes to "Was working at 14:32"
  and the timer goes. iOS can apply that some minutes late. The background
  refresh checks again.
- A turn that ends on screen removes it. One the app sees end in the background
  leaves its result for five minutes.
- Stop needs an unlocked device. The app checks that the chat still runs, asks
  for the interrupt and waits for the end. A failure shows in the activity.
- With the app lock on, it shows no title or deployment and has no Stop.

### P59 iOS: a light theme (2026-12-25)

The product owner approved the web's light colors and asked for System as the
default. O1 stays the dark theme.

- Settings has "Appearance" with System, Light and Dark. It is one choice for
  every account on the device.
- The light colors are the `:root` tokens of `site/src/index.css` under the
  same names as O1. The two diff colors that are mixes are computed from the
  light branch of `@pierre/diffs`.
- Icons take the web's light filters (`theme/externalImages.ts`), diagrams
  mermaid's `neutral` theme and code the light highlighting theme.
- The terminal stays dark in both themes, as on the web: its colors are made
  for a dark background. Live Activities stay dark as well.

### P60 iOS shows a turn's attachments as the web's pill (2026-12-25)

Larger previews under the answer shipped in build 1476. The product owner found
them overkill and asked for what the web does (`TurnAttachments.tsx`): one small
"Attachments" pill with up to three thumbnails or file icons, then the count of
the rest. A tap lists the files.

### P61 iOS: share into a chat (2026-12-25)

- The share sheet can suggest the user's own chats beside the apps, as it does
  people. The app names a chat to iOS when it is opened, and iOS picks and ranks
  what it shows. No other app can ask for a fixed list.
- A tap opens that chat, on its account, with the share in its draft. Nothing is
  sent until the user sends it. "Coder" still starts a new chat (P56).
- When the chat is archived, gone or out of reach, a new chat on the same account
  takes the share. When that sign-in has ended, the app asks first whether a new
  chat on the open deployment may take it, or whether to discard it (2027-01-01).
- Shares for several chats open one after the other, the newest last. Leaving a
  page drops its unsent files, so after a share with files, or one that went to
  a new chat, the rest wait. They go on when the app is opened again and the
  files are sent, or when the user shares something else.
- With the app lock on there are no suggestions, as they show titles. Turning it
  on removes them, and so do archiving a chat and signing out.

### P62 iOS: "Add to a Coder chat" in the share sheet (2026-12-25)

The product owner asked for more explicit share sheet commands. P61 leaves it to
iOS whether a chat shows, so this row is always there.

- It lists New chat and up to 20 of the user's own recent chats. A tap opens the
  app as P61 does, with the share in the draft.
- The action cannot sign in, so the app writes the list to the app group as it
  leaves the screen: titles and ids of the current account's loaded chats.
- With the app lock on there is no list. Turning it on removes it, and so does
  signing out. Archiving a chat takes it off.

### P63 iOS: a Home Screen widget for agents (2026-12-25)

- It lists the user's own chats that need them, then those that hit an error in
  the last day, then those still working, with a button for a new chat. Small
  shows the first one, medium up to three and large up to seven, fewer at large
  text sizes. Android's widget shows the same three groups.
- The widget cannot sign in, so the app writes the list to the app group as it
  leaves the screen and after a background check. The widget says when that was,
  and after ten minutes a working chat reads "Was working".
- With the app lock on it says that the lock hides the chats. Signing out and
  switching accounts remove them.

### P64 Android opens links to chats and workspaces (2026-12-25)

- The links are those of iOS under Android's own scheme, which already has the
  OAuth callback: `com.coder.mobile://chat/<id>`, `workspace/<id>`, `new-chat`
  and `agents` with the web's `prompt` and `debug_workspace_build`.
- They name no deployment, so they open on the current one. They wait for
  sign-in and the app lock.
- Any website can offer such a link, so it only navigates or fills the draft.
- A link's prompt shows alone and leaves the saved draft aside, on both apps
  (P100). Shared text joins the draft on a new line.

### P65 Android takes any shared file (2026-12-25)

This follows P56 for iOS, with these differences:

- A shared file uploads when the user sends the chat, not at once, as before.
- The app copies shared files to its cache, since the other app only lends them,
  and deletes them when it starts again. There is no size limit of its own.
- A picture in a format that chats do not take, such as HEIC, becomes WebP, as
  before. Otherwise it would need a workspace.
- Android has no way to limit the count in the share sheet. A share of more than
  10 pictures or 10 other files is refused with a message.

### P66 Android: share into a chat (2026-12-25)

This follows P61 for iOS, with these differences:

- The share sheet offers the last four chats the user opened on the open
  deployment. Switching deployments removes them. It offers fewer where Android
  allows the app fewer than seven shortcuts.
- They also show in the launcher's long press menu, after "Needs you". Android
  does not offer a chat for sharing that is hidden there.
- A chat the user dragged to the Home Screen stays there, because an app cannot
  remove it. It shows "Coder Agents" instead of its title when its deployment is not
  open or the app has a lock, until the chat is opened again without one.
- Such a chat always opens on its own deployment (2026-12-30). If another one is
  open, the app switches first, as for an alert, and the app lock comes before the
  chat. When the account ends, Android shows the shortcut as disabled with "This
  chat belongs to a deployment you are not signed in to.", and signing in again
  enables it, also with the app lock on. A shortcut that the app does not know
  opens nothing.
- An ID in a share counts only if the app offered that chat itself.
- A share for a chat of another signed-in account opens that account first. If the
  account has ended, the app asks before it copies anything: a new chat on the open
  account, or discard (2027-01-01).
- No switch of the deployment deletes a draft any more (2027-01-01). Drafts are
  encrypted on the phone for each account and go when that account ends. A file that
  is not uploaded yet does not stay in its draft, as after a restart of the app.
- There is no list of all chats in the share sheet, as PR #198 adds on iOS.

### P67 Android keeps the web's attachments (2026-12-25)

The product owner does not want the previews of P60 on Android: "I want it like
web does it." A turn's files stay behind the small **Attachments** button of
`TurnAttachments.tsx`, which now has the web's pill shape, as has **Sources**.
There is no photo grid and no "Show in Chat", which the web does not have either.

### P68 Android: help on the address screen (2026-12-25)

This follows iOS, with these differences:

- **Recent** lists only deployments this device signed out of, the last five.
  Saved ones are under **Switch deployment**. Removing a saved deployment there
  also keeps it off this list.
- Tapping a recent deployment only fills in its address. The check then starts
  by itself, as it does after typing.
- A button removes a recent deployment, where iOS uses a swipe.

### P69 Android: the project scope follows O8 (2026-12-25)

O19 replaces this. The chat list has no project choice, Projects is a place of the
bar. What follows is how it was.

Android's title menu now has O8's marks, the dot for unread chats elsewhere,
the last chosen projects and the remembered scope. The differences:

- The menu keeps its chat counts, which the server's summaries do not replace.
- A mark sits on the project's tile: an octagon for needs attention, a spinner
  for working and a dot for unread.
- Search within a project has two chips under the field instead of the system's
  search scopes.
- The full list has a search field but no organization groups.
- Another window has its own project and does not keep it.
- **The compact list has O8's title row** (product owner, 2026-12-30). Beside the
  avatar nobody saw that "All chats" chooses which chats show. The large title
  with its round button is now the first row of the list, with the project's gear
  and description, and the top bar keeps the avatar, the usage rings (P1), Search,
  Filter and the bell. When the title row has scrolled away, the small title takes
  the place of the rings, and its menu has "Project settings". The bar never holds
  both.
- The quick filters stay under the bar while the list scrolls. On iOS they scroll
  away with the title.
- In a window lower than 480 dp the small title is in the bar from the start,
  without title row and rings. If the bar is too narrow for the rings, they are
  not there. The demo and an offline list have no rings. Wide layouts keep the
  title above the list and the rings in the rail.

### P70 The time of each finished turn (2026-12-26)

Both apps follow coder/coder#32972, which is newer than the pinned commit. iOS
leads (#239).

- The newest finished turn shows its time after the Attachments and Sources
  pills, or under its steps when it ends in them. A turn that is still working
  shows none.
- The label is the time for today, the weekday for the past six days, then the
  month and day, with the year when it differs. `shared/goldens/turn-time/` has
  the cases. Unlike the web, it follows the device's region and 24-hour setting.
- The web shows an earlier turn's time on hover. The apps have it in the long
  press menu of the message that started the turn, as "Finished" with the full
  date and time. That keeps dates out of the chat. On iPad the answer's menu has
  it too.
- A screen reader reads the label as "Finished" with the full date and time.
- Android keeps **Copy** first, then the pills and the time. A long press on a
  message selects its text there, so an earlier turn's time shows when you hold
  the buttons under the message that started it.
- On iOS the row starts with Copy message (#271), by the web's rule: the
  message has text, no files, and ends in text. Answers of earlier turns have it
  too. Android already had it.

### P71 Working diffs can show the lines around a change (2026-12-26)

Both apps can open the unchanged lines that the **Working** diff leaves out, as
the web does since coder/coder#33181 (`LocalDiffPanel.tsx`,
`reconstructDiffSides.ts`). Android leads, iOS follows.

- **Who:** people with SSH access to the chat's workspace, asked with
  `POST /api/v2/authcheck`. To find out whether the server has the route, the app
  asks `GET /api/v2/chats/{chat}/diff/local-file` once without parameters: 400
  means yes and 404 means no. The web does not check, but the apps also support
  older servers. Without either, the diff looks as before.
- **Where:** modified and renamed text files. Added and deleted files have no
  hidden lines, and a patch always holds all of a symlink or submodule. Pull
  request diffs and the demo have no control.
- **Control:** a row in place of the hunk header says "24 unmodified lines". Up to
  100 lines open at once. A longer stretch opens 100 lines from either end, or all
  of it with "Expand all". The row before the first change opens from its end and
  the row after the last change from its start. Until the file has loaded, that
  last row says "More unchanged context may be available".
- **Loading:** the first tap on a file reads it, and the app keeps the text until
  the patch changes. It is never saved.
- **Check:** every visible line must still match, with LF and CRLF equal. If not,
  nothing opens and the app says "The file does not match this diff." and "Close
  any open comment, refresh the diff, then try again." An edit to a hidden line
  shows as unchanged until the next refresh, as on the web.
- **Quoting:** an opened line has its old and its new number and quotes like a
  visible one.
- **Refresh:** a changed patch closes the opened lines. While a comment is open the
  diff stays as it is and catches up afterwards.

`shared/fixtures/contracts/local-diff-lines.json` has the web's test cases. Both
apps test against it.

### P72 iOS: the terminal's text size (2026-12-26)

- A pinch changes the text size in whole points, from 8 to 32.
  Every terminal on the device then uses it, also after a relaunch. Until then
  the size follows Dynamic Type.
- For VoiceOver the terminal is one adjustable element with its text size as the
  value: a swipe up or down changes it. SwiftTerm 1.x has no VoiceOver support,
  so the output itself is not read.
- SwiftTerm 1.x soft resets the emulator when its font changes, so the app puts
  the running program's modes back. The 2.0 pre-releases fix it.

### P73 Deleting someone else's workspace needs the owner's name (2026-12-26)

Both apps follow coder/coder#33446, which is newer than the pinned commit. iOS
leads (#257).

- Another user's workspace shows as `owner/name`, and that is what confirms its
  delete. The name alone does not. The viewer's own workspaces need only the
  name, as before.
- This applies on the workspace's page and row, and to "Archive & delete
  workspace". The web changed only the first two.
- Names are compared exactly, with case.

### P74 The chat overview keeps current work visible (2026-12-26)

Both apps follow coder/coder#33948, #33949, #33950 and #33951, which are newer
than the pinned commit. iOS leads (#259).
`shared/fixtures/contracts/overview-current-work.json` has the orders.

- **Subagents:** requests for action, then other active ones, then the newest
  idle or failed ones, five in all. An error is neither active nor idle: the
  heading reads "0 of 2 active", not "All 2 idle".
- **Branches:** first the open pull request of the branch the chat reported
  last, even a draft, or else the open one it tracked last. Then the other open
  ones by review state (approved, changes requested, in review, draft), then
  branches without a pull request, unknown, merged and closed. The newest comes
  first within a state. A repository's name repeats when the next row is from
  another one.
- **Repositories:** while the workspace's agent or its Git connection is away,
  the last known names stay as "Last known repository", without a branch, counts
  or an action. The next snapshot replaces them, even an empty one. They are not
  saved.
- **Attachments:** a turn's button and list have the newest file first. With
  several sources, a picture in the overview is labeled You, Team or Agent.

### P75 The build timeline counts only start scripts (2026-12-26)

Both apps follow coder/coder#33087 and coder/coder#33086, which are newer than the
pinned commit. Android leads (#258).

- Timings of scripts that ran at stop or on a schedule are dropped first. The
  total, the bars and the rule that a repeated script keeps its latest run then
  all use the same ones.
- The apps read the timings again each second while an agent of the latest build
  is starting. After that they read until the answer has as many connections and
  scripts as the build reports: agents that connected once, and scripts with a
  status, whatever started them.
- The web has no limit for the second part. The apps stop after a minute, as
  before, because a timing that the server lost never comes.
- When the build reports more later, such as a cron script that ran, the apps
  read once more. That does not change the timeline.

`shared/fixtures/contracts/build-timings.json` has the cases for both.

### P76 Workspaces whose template the user cannot see (2026-12-26)

Both apps follow coder/coder#33302, which is newer than the pinned commit.
Android leads (#260). The server lists such a workspace with
`template_loaded: false` and zero values for the template's settings, and it
answers the workspace's own routes with an error. Without the field nothing
changes.

- **Row:** the web's warning icon stands beside the name and reads "Template
  unavailable". The status stays. The app has no quick actions for the row.
- **Tap:** a dialog has the web's text: "This workspace's template was deleted
  or you don't have permission to view it, so you can't open or manage it." The
  web shows it on hover. An open page whose row loses its template
  closes to the list with the same dialog.
- **Bulk actions:** the row cannot be selected, and a selected row that loses
  its template is dropped.
- **Chats:** New chat and the composer's workspace list leave it out.
- Nothing else reads the template's settings there. The row is never outdated
  and has no required version.
- **iOS:** the list refreshes only while it is on screen, so an open page closes
  by itself on an iPad but not on a phone. The iPad's "Recently used" list leaves
  these workspaces out.

### P77 Previews open and refresh by themselves (2026-12-26)

Both apps follow coder/coder#33450 and coder/coder#33337, which are newer than
the pinned commit. iOS leads (#241).

**Opening:**

- A preview that the agent publishes while the chat is open gets a tab in the
  panel. Since 2027-01-01 the tab is not selected and waits for a tap (P100).
  Only messages after a connection's first status count, so catch-up and stored
  history open nothing. Neither does a changed message.
- It opens only where the panel sits next to the chat. It does not on a phone, on
  a window where the panel covers the chat, with the panel expanded, or while the
  app or the chat is not on screen.
- While the keyboard is in the panel and the published preview is already the
  current one, nothing changes.
- Only the workspace's owner, only for the chat's workspace and agent, and never
  for the tool of an MCP server. The card of such a tool has no button either.

**Refreshing:**

- A file preview loads again when its files change, while it is on screen. The
  switch "Auto-refresh" is on for each new tab. It shows once the server watches
  the preview, so a preview of a port has none.
- A connection starts with the current revision. The page loads again only if that
  differs from the last one seen, and then starts at the top. The agent keeps its
  watcher while nobody is connected, so returning to an unchanged preview keeps
  the page and its position. A replaced watcher (more than 32 previews, an agent
  restart, a Windows agent) has a new revision even if no file changed.
- **iOS:** the page itself is kept for the three previews shown last, while the
  chat is open. A fourth preview, leaving the chat, or iOS ending the page's
  process in the background makes it load again.
- **Android:** `PanelPreviews` keeps the pages of the 3 tabs shown last. A fourth
  preview, reopening a preview, or dropping the chat makes it load again.
- "Auto-refresh (partial)" means that some folders are not watched, and
  "Auto-refresh (reconnecting)" that the connection dropped.
- Close code 4004 ends the watch until the preview is opened again. The apps treat
  a 404 the same way, because a deployment can be older than this route. The web
  would try forever.

`shared/fixtures/contracts/live-previews.json` has the cases for both.

### P78 A workspace's schedule can be edited in the app (2026-12-26)

Both apps have the web's schedule form (#242), which overrides "workspace
settings" in the out of scope list of `handoff/docs/01-product-brief.md` for the
schedule alone. Android leads. The shared cases are in
`shared/fixtures/contracts/workspace-schedule.json`.

- **Place:** a **Schedule** row on the workspace's page opens a sheet. The +1
  hour and minus buttons still move only the current stop time.
- **Like the web:** the texts, the defaults when a switch turns on, the
  template's limits, and the two requests, each sent only when its part changed.
  After new autostop hours are saved for a running workspace, the app asks about
  a restart. Without permission to update the workspace the form is read-only,
  and prebuilt workspaces have none.
- **Days the template blocks:** they cannot be picked, and the default leaves
  them out. The web's default includes them.
- **Hours keep their fraction:** a workspace that stops after 90 minutes shows
  1.5. The web shows 2.
- **No time zone in the schedule:** it shows as UTC, which is how the server
  reads it. The web shows the browser's zone.
- **Schedules the form cannot hold:** the API allows more than one start a day.
  The start time then shows "Not set", and nothing changes until the user edits
  autostart and picks a time.
- **A save that fails halfway:** the saved part stays saved, and another try
  sends only the other part.

### P79 The app says why a workspace's stop time moved (2026-12-26)

Both apps follow coder/coder#31279 (#242), which is newer than the pinned commit.
Android leads. The shared cases are in
`shared/fixtures/contracts/deadline-change.json`.

- The reason, the time and who or what caused it show under the stop time. The
  web has them in a tooltip, which a phone lacks. The texts are the web's.
- Nothing shows when the server does not send `deadline_change`, when it
  does not know the time, or while the app says that the workspace is
  shutting down. As on the web, a required stop keeps its reason even after
  the stop time.
- After the user moves the stop time or turns autostop off, the old reason goes
  away until the server sends the new one.

### P80 The account's default workspace schedule can be set in the app (2026-12-26)

Both apps follow coder/coder#32987 to #32989 (#242), which are newer than the
pinned commit. Android leads. The shared cases are in
`shared/fixtures/contracts/account-schedule.json`.

- **Place:** a **Workspace schedule** row under **Settings > User** opens the
  form. The row is hidden when the server answers 404.
- **Saving:** edits save by themselves after 1 second, and at once when the
  page closes or the app goes to the background. An edit that is taken back is
  not sent. An edit whose save failed stays until it is saved or the app is
  closed.
- **Old copies:** before every PUT the app reads the schedule again and blocks
  a stale save. Returning to the foreground also reads without hiding the form.
  If the schedule changed somewhere else, the app shows the new values and says
  that the change was not saved. The web does neither.
- **Whole object:** every save replaces the whole object. The **Scope** part
  (apply to existing workspaces and excluded workspaces) shows once the user's
  workspaces are loaded, if there are any, or when the saved schedule has it on,
  and is sent with every save, shown or not. While **Apply to my existing
  workspaces** is on, every save also changes the existing workspaces.
- **Unknown fields:** a save starts with a copy of the server's whole object,
  so fields the app does not know go back unchanged. A part the user did not
  edit goes back exactly as it came. The web does neither.
- **Not saved:** nothing is saved while autostart has no day or while all
  workspaces are excluded.
- **Hours:** hours are picked from the web's list.
- **iOS:** the fields of a part show only while it is on, as in the workspace's
  own schedule sheet. Excluded workspaces are picked in one searchable list with
  checkmarks.

### P81 Creating a workspace (2026-12-26)

The product owner wants workspaces created in the app (#243). This overrides the
out of scope list of `handoff/docs/01-product-brief.md`. iOS leads. Source:
`site/src/pages/CreateWorkspacePage/` at the pinned commit.

**Where:** the Workspaces list, its empty state and New chat's workspace picker.
They show only once the app knows a template the user can create a workspace
from: one of an organization where the check `create` on their own `workspace`
passes. The empty state tells a user without that permission to ask an
administrator.

**Template:** a searchable list, by either name, with the most used first.

**Form:**

- The template is read again first, so the form uses its active version now.
- The name starts empty, as on the web, with a suggestion to take. The rules are
  the web's: letters, digits and single dashes, 32 characters at most.
- The parameters use the form of P33 and P36. Unlike there, an immutable
  parameter takes a value, and only the values that the user or a preset set are
  sent for evaluation. The template still derives the others from them.
- While Create workspace is grey, a line under it names the first thing that is
  missing and goes there; after a second of checking the parameters it says that
  instead.
- The default preset is chosen. A preset's parameters are locked, and hidden
  unless "Show preset parameters" is on or one has a problem. "None" keeps the
  last values and unlocks them.
- External sign-ins open in the browser. The app asks every second for a minute
  whether it is done, and once when the user returns, and the form keeps its
  values. After the minute a button checks again. Only required ones hold the
  submit back.
- The request goes on if the screen closes. Values stay in memory only.
- On Android a failure to create shows directly above the button that was tapped.
- The apps wait a minute for the answer to a create. If it is lost, the list is
  read again, because the workspace may exist.

**After:** the workspace's page opens with its first build. From New chat the
draft stays instead, with the new workspace attached, because leaving it would
interrupt what the user was writing. Its picker offers
only templates of the draft's organization, as a chat cannot use a workspace of
another one.

**Dashboard:** a link under the form opens the web's form, for another owner or a
control the app does not know. The app always creates for the user.

**Demo:** the new workspace is a copy of the template's first one, with its own
agent and build. docker-go has two presets. On Android the demo's docker-go is
deprecated, so its successor docker-go-v2 has the presets there.

`shared/fixtures/contracts/create-workspace.json` has the cases for both apps.

### P82 Encrypted copies of chats and workspaces on the phone (2026-12-26)

Both apps follow #244. Android leads. The shared cases are in
`shared/fixtures/contracts/saved-chat.json`. Both apps have all of it.

**What is saved**

- A chat that was opened: its newest messages without gaps, the queue,
  `snapshot_version`, `turn_start_id` and the chat itself. The file has the
  shape of the newest messages page (`messages`, `queued_messages`, `has_more`,
  `turn_start_id`, `snapshot_version`), so the normal decoder reads it and both
  apps can share fixtures.
- The unfiltered list of active chats and the list of the user's own workspaces,
  the first page of each. Offline the list says that more needs a connection.
- Chats that were never opened are not fetched ahead. Offline their row says
  that the chat is not saved on this phone. Offline the app shows the saved
  list together with every chat that has a copy, because older saved chats are
  not on the first page.
- Workspaces keep only the fields that the app shows, not the server's answer:
  an agent's `environment_variables` and `scripts` and a resource's
  `metadata` are in that answer.
- A message is saved as it came. Bytes inside a message stay (`data` of a file
  part without a `file_id`, a screenshot in a tool result), because the stream
  does not send an unchanged message again, and they count toward the size
  limit. Files that are loaded by their ID, the Terminal tab, build logs and
  parameters are never saved.

**Opening a chat**

- Show the copy, then open the stream with its `snapshot_version`, with no
  messages page. The chat and the display preferences are read again next to
  it.
- A 400 when the stream opens: load the newest page and replace the copy.
  Neither retries the same version for ever.
- The saved `snapshot_version` is the highest one seen, not the next one. The
  stream sends that version again, so a version that was only half applied
  repairs itself.
- A message, reset or queue event goes into the copy by the same rules as on
  screen.
- The copy is written when a turn ends and when the chat or the app is left,
  not for every event. If the app is killed in between, the next stream sends
  the difference from the older version.
- Known limits: after a long absence the stream sends every changed message,
  which can be more than one page. A database that was restored and has moved
  past the saved version cannot be detected.

**Encryption**

- One random AES-256 data key for each signed-in account encrypts its files
  with AES-GCM. The hardware key only wraps that data key: Android Keystore,
  StrongBox if present and working; Secure Enclave on iOS. StrongBox is too
  slow for whole chats.
- The unwrapped data key is in memory only while the app is unlocked and in
  front. When the user leaves, the app writes the copy first, then drops the
  key and locks. If the system does not give enough time, it drops the write,
  never the lock. The older copy stays valid.
- iOS: files are excluded from backups and have complete file protection.
  Keychain items stay after the app is deleted and files do not. So at app start
  a wrapping key without its folder is deleted, which also covers an app that was
  killed halfway. Without a Secure Enclave there are no copies.
- iOS wraps the data key with HPKE for a Secure Enclave key and binds it to the
  account's folder. A SHA-256 beside the stored enclave key is checked before
  use, because a changed one can stop the app inside CryptoKit.
- File names are an HMAC of the ID with the data key, in the app's no-backup
  folder. Nothing about copies is logged.
- A copy is bound to its account and ID (GCM additional data), so files cannot
  be swapped.

**How age counts** (2026-12-30)

- A copy lives for 30 days after the server confirmed it. The app keeps the
  latest time that it has seen, in a small file beside the copies, and counts
  from the later of that time and the clock. It checks this at the start and at
  every read.
- While the clock is more than 24 hours behind that time, the copies are hidden
  and nothing is deleted. When the date is right again, they are back with their
  true age.
- Only data that the server has just confirmed sets the time back. Copies that
  were confirmed more than 24 hours after the clock's time go at that moment.
  This repairs a phone whose date was in the future for a while.
- A missing or broken file means that no time is known yet. It goes with the
  account and with the switch "Keep chats on this phone".

**Who may read them**

- Only the unlocked app. Widgets, shortcuts, sharing, assistants and
  notifications do not.
- Background checks neither read nor write copies. They keep their own small
  record as today. So the key can require an unlocked phone:
  `WhenUnlockedThisDeviceOnly` on iOS, `setUnlockedDeviceRequired` on Android
  15 and later (older versions have known faults with it).
- With the app lock on, no copy is decrypted before the unlock.
- A copy never marks a chat as read and never causes a notification, a sound
  or an automatic preview.

**Deleting**

- Sign-out, removing a deployment and an ended session delete the wrapping
  key, then the wrapped key, then the files. At app start, copies without a
  signed-in account are deleted, in case the app was killed halfway.
- A 403 or 404 for a chat deletes its copy. A chat that is missing from the
  list is not proof, because the list has pages.
- A key that is gone or no longer opens a file deletes all copies of that
  account. A locked phone is not such a failure. Neither is a key store that
  fails for another reason: the files stay, and the app goes without copies
  until the next unlock.
- At app start, copies of an account with the setting off are deleted too, in
  case the app was killed halfway.
- An unreadable or older file format counts as no copy.
- iOS counts a key as gone only with proof: its Keychain item is missing while
  files exist or fails its checksum, the wrapped key or a file does not
  authenticate, or the enclave refuses it while a new key works at that moment.
  Any other error, and everything on a locked phone, keeps the files.
- On iOS the deletion at the end of a session is final for that session, because
  its chat can still be on screen. Only a new sign-in gets a working store. The
  copies go before the first request of a sign-out.
- iOS runs the checks of the app start when the app is first in front, never from
  a background check.
- iOS keeps the app's build number with a copy, because the app holds decoded
  messages and an older build can have dropped fields. A copy of another build
  still shows, also offline, but online the newest page is loaded and replaces
  it, as after a 400. It keeps its old number until then.

**Limits, for each account**

- 100 chats, 50 MB in total, 2 MB for one chat. The newest messages that fit
  stay and `has_more` becomes true. The cut is at the start of a turn. If the
  newest turn alone is too big, the cut is inside it and `turn_start_id` is the
  ID of its prompt, so the app loads the missing part when it is online.
  Offline the app says that earlier steps are not saved. If the newest message
  alone does not fit, there is no copy. The chats opened longest ago go first.
- 30 days since the server last confirmed the copy, checked at app start and at
  every read, also offline (see "How age counts"). This is the only protection
  when access ends while the phone is offline.

**Offline**

- A saved status does not look live. A chat that was working says "Was
  working", without a spinner or a running time, offline and before the first
  answer.
- A line at the top says "Offline. Saved 2 hours ago." It shows after the first
  failed connection, not while a normal open is under way.
- Drafts can still be written. Send and every other server action are disabled,
  with "You're offline" as the reason. Nothing is queued.
- Search, filters, archived chats and older messages say that they need a
  connection.
- Only a stream that cannot connect counts as offline, not a slow or failed
  request. Any answer from the server ends it.
- Both apps write the lists at most once a minute, because the app reads them
  again after every change.
- iOS finds out about the connection from the chat list's socket, which the
  Workspaces tab starts too. It is offline after a failed retry without an HTTP
  answer, so a short drop changes nothing. The server closes that socket for a
  user without Agents, so for them only a start without a connection is noticed.
- The web loads up to 500 earlier prompts with every chat. Only the up arrow uses
  them, so both apps load them only while a hardware keyboard is connected. On
  Android some on-screen keyboards have an up arrow too; its first press loads
  them.
- When the server can be reached again, iOS loads everything again that failed.
- New workspace stays offline and says that creating one needs a connection.

**Setting**

- Settings > "Keep chats on this phone" for each account, on by default,
  because the product owner wants chats to be readable offline. One line says
  what is saved, that it is encrypted on this phone, and that signing out
  deletes it. Turning it off deletes the key and all copies at once. The line
  says so when the phone cannot save chats. The demo saves nothing. The setting
  is stored for each account and survives a sign-out; removing the deployment
  forgets it. On iPad the texts say iPad.

### P83 Files in a workspace (2026-12-27)

Both apps follow #246. Android leads. The scripts, the requests and their answers
are in `shared/files/README.md`, the shared cases in
`shared/fixtures/contracts/workspace-files.json`.

**The route**

- The apps talk to a small script in the workspace over the route of their
  terminal. It works wherever the terminal does and needs the same permission.
  The MCP server needs an experiment and the OAuth2 provider and cannot send
  pictures. The chat's file routes cannot browse.
- The script is sent as readable text over the terminal's input. The workspace's
  process list shows only the line that loads it, with the name
  `coder-mobile-files`. Listing and reading use a script that has
  no code to change anything. Changes have a session of their own.
- One session serves a visit. It ends when the page is left and 30 seconds after
  the app goes to the background. A download or an upload has its own session,
  which closes when it is done, fails or is canceled.

**What it shows**

- "Files" on the workspace's page starts in the agent's folder. Up to 5,000
  entries are listed, and the page says when there are more. Search looks for a
  name in the open folder and below it, without crossing into another file
  system. It can be canceled. It does not start while typing, because each search
  walks the folders. On Android a Search button in the field starts it, as the
  keyboard's key does (2026-12-30).
- A file's name is bytes. The apps keep the bytes that came and send those back.
  Text is only for the screen, because two names can look the same as text.
- Links are marked. Opening a link to a folder goes to the real folder. Pipes,
  sockets, devices and broken links are listed but do not open.
- Text and pictures open in the attachment viewer, up to its limits. Larger and
  other files can only be downloaded or shared. The preview's file is deleted
  when the viewer closes and is never part of the copies of P82.
- Text is colored by its file name up to 16 KB; longer text is plain.
- A download fails when the file's size or date changes meanwhile. A checksum
  covers both directions. Notifications for transfers name no file.
- A download goes on when the page is closed, one at a time for each account.
  On Android it runs in the job of P57, so on Android 13 it needs the open app.
  A share is canceled when the page closes.
- Windows agents and workspaces without the needed tools get a sentence instead
  of a list.
- The demo has no Files page, like it has no terminal.
- The Files row is in the agent's card above Startup logs. Below all apps and
  ports it was not found. It hides when the template turned the web terminal off.

**When transfers are off**

- Download, share and upload are off, with the reason, when the agent has
  `CODER_AGENT_BLOCK_FILE_TRANSFER`, when the deployment is browser only, or when
  the workspace's template is. Looking at files stays, as in the terminal.
- The script cannot see `--block-file-transfer` on the agent's command line, and
  a server that does not send a template's `browser_only` leaves only the
  deployment's setting. This is a courtesy to the administrator's intent, not a
  barrier: the terminal can still print a file.

**Deleting**

- One entry at a time, no trash. The question names the entry, says how many
  entries a folder holds, up to 1,000, and in another person's workspace names
  the workspace as owner/name (P73).
- The script gets the folder and the name separately. It refuses when the
  folder's real path is not the one on the screen, and for a name that is empty,
  `.`, `..` or has a slash.
- It refuses the home folder, the agent's folder, everything above them, however
  the path is spelled, and whatever is or holds a mounted file system.
- Deleting a link removes the link and never its target.
- What the question did not call a folder is never deleted as one, even when a
  folder with that name took its place since the list was read. A folder's
  entries are counted again when the app comes back to an open question.
- A folder can be deleted in part, for example when one file in it is protected.
  The app says so and lists again.

**Uploading**

- The file goes into a hidden one that only its owner can read, and gets its
  name at the end. A taken name asks: replace, or keep both under a new name.
- Android asks before the upload when the open folder's list already shows the
  name, so nobody waits for a large file first (2026-12-30). The list can be old,
  so the check at the end stays.
- Replacing keeps the old file's permissions, but not setuid, setgid, its owner
  or other hard links. A link is not replaced, and the app says that it is one.
- A file that ends before the size its provider gave is not uploaded.
- A new name never overwrites a file that appeared meanwhile. That needs a file
  system with hard links. On others only replacing works, and the app shows the
  error.
- The hidden file goes away when the session ends. After a lost connection the
  agent keeps the session for some minutes first.

**iOS**

It differs in these points:

- Each folder is a screen of its own, so the back swipe works. The title's menu
  has the parent folders.
- The session ends as soon as the app goes to the background, because iOS stops
  the app before 30 seconds are over. An unfinished list starts again on return.
- Text and pictures open in a viewer of the page and not in Quick Look. Its share
  button would pass the block of an administrator, and it does not show unknown
  endings or colors. Markdown is formatted up to 100,000 characters.
- A download goes into a temporary file first. Then the system asks where to save
  it. When the page was closed meanwhile, it asks on the next Files page of this
  account. The file is deleted after that, when the account ends, and at the next
  start of the app.
- In the background a download has only the time that iOS gives, often about 30
  seconds. After that it stops, and the page says so.
- An upload goes on when the page is closed. A question about a taken name then
  waits for the next Files page of this account, and names the workspace when it
  is not that page's.
- A delete or a new folder that already runs is finished before the session ends.

**Left out:** editing, renaming, moving, permissions, search in files, deleting
several entries, and devcontainers.

### P84 New workspace button on iOS (2026-12-27)

Requested by the product owner in #313. On the compact Workspaces tab the
round button is New workspace, with a display and a plus as its icon. On the
other tabs it is New chat. There is no visible label because the system does
not show it.
It stays New chat when the user cannot create a workspace or the app does not
know it yet. The row above the list is gone; the empty list keeps its button
and the regular layout keeps its plus.
New chat stays reachable from the Workspaces tab by the quick action, search
and the keyboard shortcut. Android's floating button does the same.

### P85 Automations (2026-12-27)

Both apps follow #245: coder/coder#31770, #32596, #33810, #33811 and #33987, read
at coder/coder `26f01bac`. The routes are experimental and newer than the pinned
commit. Android leads. The shared cases are in
`shared/fixtures/contracts/automations.json`.

**When they show**

- Only with `chat-automations` in `GET /api/v2/experiments`. Without it, while
  the app does not know it, and in the demo, nothing about automations shows. A
  404 from the list means the same: the server is older or has turned the
  experiment off meanwhile. The page then says that automations are not available.
- **Place:** an **Automations** row at the top of the Agents group in Settings.
  The web has it in the sidebar beside its settings. The chat overview links to
  the automations of the chat.
- They are not part of the copies of P82. Offline the page says so, and as in P82
  every action is off.

**The list**

- One request for each organization. One that fails shows its own error with
  Retry, and the others stay usable. It is read again every 30 seconds while it is
  on the screen, as on the web.
- A row has the name, the schedule or event, the next run, how the last run ended
  and, when it is not the user's own, the owner. The organization shows when
  there are several.
- The organizations follow each other with the default one first and then by name,
  each with its automations in the order of the server.
- A paused automation says only that it is paused. The web says since when, but
  every edit moves that date too.
- An event automation whose subscription is `terminated` gets no more events,
  although it is enabled. The row and the page say so.
- The server searches names, prompts, owners and events. Filters: enabled or
  paused, mine or everyone's, and the organization. The web also picks one owner
  from all users; the search finds an owner's name.
- Servers before coder/coder#33810 know only the owner and return the whole list.
  So the apps also filter the answer themselves, by state and by the same fields
  as the server: name, prompt, the owner's name and username, and for an event
  automation "MCP event" and the event's name (2026-12-30). A field that the
  answer lacks never hides a row.
- Servers before coder/coder#33811 can only pause and resume. When one refuses an
  edit, the apps say so and that deleting and creating again works. They do not
  send `enabled` along, because such a server would then drop the other changes
  without a word (2026-12-30).
- **Accepted** means that the chat took the prompt, not that the work is done.
  `refused` shows as **Failed**, as on the web. The reason shows in words, and an
  unknown one with spaces for its underscores.
- A row opens the automation's page with the prompt, the target, the model and
  project, the last run and up to five next runs.

**Who may do what**

- The app asks `authcheck` for `run`, `update` and `delete` on `chat_automation`
  with the owner and the organization of each automation. Until it knows, and
  when the check fails, the actions are off with a reason.
- **Run now:** only the owner, and only an enabled schedule. An administrator
  cannot send a prompt as somebody else.
- **Pause and resume:** whoever may update, so also an administrator.
- **Edit:** only the owner, and only with permission to update. Others see the
  settings.
- **Delete:** whoever may delete. The question names the automation, and its owner
  when that is somebody else. It says that chats are kept.
- An event automation can be paused, renamed, given another prompt and deleted.
  It keeps its event and its chat. One of an unknown kind can only be paused and
  deleted.

**Run now, pause and delete**

- Run now asks first, because it starts real work at once and the row sits in a
  menu. The web does not ask.
- One action at a time for each automation. Neither the app nor its HTTP client
  sends Run now, Create, an edit or Delete again by itself, also not after a
  connection that broke.
- After a lost answer or a 5xx to Run now the app says that the run may have
  started and that another try could run it twice. It reads the automation again.
  A last run that is newer than the one before the tap shows as the last run and
  not as accepted, because the schedule can have started it at the same moment.
  In both cases the next question before Run now says that the last try may have
  started a run already.
- The server does a whole run inside the request and stops when the app gives up.
  So Run now waits up to a minute for its answer, like creating a workspace, and
  not the usual 15 seconds.
- After a lost answer to the others it reads the automation again and shows what
  the server has. When that is still the old state, the app says so and that the
  connection was lost, not that the action failed: it can still be under way.
- A 404 does not prove that the automation is gone. The server also sends it when
  the experiment was turned off or the organization cannot be read any more.
  After a 404 the app reads the list, and says "deleted" only when the list
  answers without the automation.
- A 409 means that nothing was done: the automation is paused or was changed
  meanwhile, or the target of an edit is gone. The app shows the server's message
  and detail and reads again. The same goes for a 400 without field errors, for
  example at the limit of 50 automations.
- The answer of Run now is shown as it is: accepted, with a link to its chat when
  it names one, or skipped or refused with the reason.

**Schedule and time zone**

- The server keeps a cron expression with five fields and the name of a time
  zone. A schedule at one time on some days shows as days and time. So do every
  few minutes, every hour, and one day of the month. Everything else shows the
  expression itself, because a wrong sentence is worse than none.
- The zone's name always shows with the schedule. The next and the last run are in
  the zone of the schedule, as on the web. Events use the phone's zone.
- The form has days and a time, like P78, and **Custom** with the expression. A
  schedule that days and a time cannot hold opens in Custom, and nothing changes
  until the user edits it.
- A new schedule starts with weekdays at 9:00 in the phone's time zone. The web
  starts with UTC.
- The app checks that there are five fields and a zone. The server checks the
  rest, also that runs are five minutes apart, and its message shows at the field.

**Create and edit**

- Creating needs `create` on `chat_automation` in the organization.
- Name up to 128 characters, prompt up to 131,072 bytes, both without a zero
  character. The target is a new chat with a model and maybe a project, or one
  of the user's own active root chats.
- Saving sends only what changed. Another target is always sent whole, because
  the server clears what is missing.
- A new automation starts without a model, as on the web. The app does not choose
  one, because every run costs what that model costs.
- The search for a chat asks the server, so that it finds old ones too. The web
  searches only the chats it has loaded.
- For an edit only a setting that changes has to be complete. An automation whose
  model or chat is gone can still get another name.
- After a lost answer to Create the app says to look at the list before another
  try, because it may exist, and it reads that list again. The next Create from
  the same form asks first and says that the last try may have created it
  already. That stays until a Create succeeds. A refusal of the next one says
  nothing about the one whose answer was lost.
- The app remembers that a Create was sent. When the process ends before the
  answer, the form comes back with the same warning and the same question. Two
  equal automations would both run on their schedule.
- After a lost answer to an edit the app reads the automation again. When that
  still has the old settings, it says that they are not saved so far, and not
  that saving failed.
- A target of a kind that the app does not know cannot be changed, so that it is
  not replaced by accident. The other settings can.
- The open form stays through a rotation, another tab and a restart of the
  process. One with a very long prompt does not survive the restart, because
  Android limits what an app may keep. It ends with signing out. No draft is
  kept in a file.
- After saving, the page and the list say which settings the server did not take.

**In the chat overview**

- The section Automations lists those that send to the chat and the one that
  created it, which says so. It is the first section, and a stored order without
  it puts it last. It shows only when there are some, or when they could not be
  read, also when an earlier answer had none. Reading them needs only the list
  of the chat's organization.
- A row opens the page of the automation in Settings, and Back returns to the
  chat. A form that is open in Settings for something else stays open behind the
  page and is there again later. Edit on the page asks before it replaces that
  form.

**Older and newer servers**

- Missing fields count as empty and unknown ones are ignored. A row without an ID,
  an organization or an owner is left out. An unknown outcome shows its word.
- A server from before coder/coder#33811 knows only the enabled state. It drops
  other settings and reads a request without that state as a pause. It was on
  coder's main for one day, so the app does not work around it. It compares the
  answer with what it sent, says which settings were not saved, and says when
  the automation is paused now. It compares in the form of the server, which
  trims the name and keeps one space between the fields of the expression.

**iOS (2026-12-29)**

- From the chat overview the page opens on top of the chat, in the Agents tab and
  not in Settings. The compact sheet closes first. The automations are read with
  the chat, when the overview opens and after Back from the page.
- The actions are in a menu on the page and in the menu of a long press on a
  row. Delete is also a swipe. An action that is off shows its reason there.
- The result stays above the page and above the list until it is dismissed or
  the next action on this automation starts. After a delete the page closes.
- An action goes on when its page is left. Another account has its own actions
  and never sees the result.
- The warning about a run that may have started is not kept over a restart of
  the app.
- The form is a sheet, and each window has its own. Saving closes it. Saving an
  edit counts as an action on the automation, also for another window.
- Only a Create without an answer comes back after iOS ended the app, with the
  same warning and question. iOS keeps it in the state of the window, for each
  account, and not in a file of the app. It is lost when the user swipes the app
  away, when its text has more than 100,000 characters, and with every way of
  signing out, also when the session ended.
  Another form that is open when iOS ends the app is lost.
- After a switch of accounts a Create that was under way comes back in the same
  way with its account, also when its answer has arrived meanwhile.
- `*/1` shows as "Every minute".
- The search, the filters and the organization stay while the app runs, also
  when Settings is left. A restart clears them.
- A chat that is opened from an automation opens over it in the tab Automate (O19),
  and in Agents in wide windows.

### P86 What's new and feedback on Android (2026-12-28)

Issue #329. TestFlight does both on iOS, so this is for Android only.

**The entries**

- `android/app/src/main/assets/whats-new.json` has one entry for each change that
  a user notices, the newest first: a number that only grows, the date, a text
  that says what is new, and optionally what to try. A pull request that changes
  something for users adds its entry. A unit test checks the order and the
  lengths.
- "New" means a higher number than the newest one the user has seen. The version
  code does not work for this, because directly installed builds all have 1.
- The number that was seen is kept for the app and not for an account. Signing
  out or switching does not show old news again.

**When it shows**

- Once after an update, as a sheet over the first page, when an account is signed
  in and the app is unlocked. All entries that are new, with **Done** and **Send
  feedback**. They count as seen when the sheet is closed.
- Never in the demo, and never in a window that a link, a share, a shortcut or a
  notification opened. Then it waits for the next normal start.
- An app without the number is either new or older than this feature. It is older
  when an account is signed in at the start and Android's update time is later
  than the install time: then everything shows. Otherwise the newest number is
  stored and nothing shows.
- **What's new** in Settings, above the version, shows all entries by date at any
  time, in the demo too.

**Send feedback**

- In Settings and at the end of What's new. A page with a text, one optional
  picture, and the list of what the app adds: its version and commit, the Android
  version and the device model. Nothing else goes along: no deployment, name,
  chat or log.
- The picture comes from the system's picker and is written again without its
  metadata, because a photo can have the place where it was taken.
- The app cannot know when the mail app has read the picture. One that was handed
  over stays in the app's cache and is deleted when the page opens a day or more
  later. Any other goes with **Remove**, another picture or Back.
- **Continue in mail app** opens the user's mail app with everything filled in.
  The user sends it there. Without a mail app the page says so and offers to copy
  the address and the text.
- The app cannot know whether the mail was sent, so it says nothing about that
  and keeps the text while the page is open.
- The address is a value of the build and is not in this repository. A build
  without it has no entry for feedback anywhere. It comes from the environment
  variable `CODER_FEEDBACK_ADDRESS`, or from `address` in
  `~/.config/coder-play/feedback.properties`, next to the signing file.

**Google Play**

- `android/tools/release_notes.py` prints the texts of the entries that an older
  commit did not have, at most 500 characters. What to try is left out, because
  Google does not allow release notes to ask users to do something.

### P87 No push notifications (2026-12-28)

Neither app uses push notifications. APNs and FCM accept pushes only from
someone who holds the app's keys, so every Coder deployment would need a proxy
service that somebody runs. The product owner decided against that. This ends
#36.

- Both apps post every notification themselves, from what they read over the
  existing APIs. Nothing registers the device with a server.
- iOS uses the open app, the background refresh and the Live Activity (P58).
- Android uses the open app, the background checks (O10) and the Live Update.
- The systems decide when an app may run in the background. So a notification
  can be late or missing while the app is closed, and the settings say so.
- The handoff's text about server pushes no longer applies.

### P88 Android: what a working agent's notification says off the screen (2026-12-29)

Android does what iOS does (P58), as nothing updates the notification once the
app leaves the screen (O10).

- Two seconds after the last window loses its connection to the chats, "Working"
  changes to "Was working at 14:32", without the moving bar and no longer as a
  Live Update. It can be swiped away. This is so off the screen and also on it
  without a network. It is live again once the app is connected.
- iOS waits two minutes, because the system changes the text there. Android
  freezes an app soon after it leaves the screen, so a later change could stay
  out.
- Stop stays. When it fails, that text shows in place of the time.
- When the app's process is gone, the next background check of the account
  removes the notification once the agent no longer works, also when "An agent
  is working" is the only kind that is on.

### P89 Android: notification buttons without the running app (2026-12-29)

Android ends the app's process when it needs the memory, but its notifications
stay. Their buttons then did nothing. They follow P55 now:

- The chat's buttons act at once and have eight seconds. The answer's text is
  never written to disk for this.
- Retry of a build stops the workspace, waits and starts it again (as on the
  web), which can take minutes. A WorkManager job with IDs only does it, and the
  notification says "Retrying the build." When the app opens meanwhile, the job
  finishes the retry. When the process ends, the job or the app goes on.
- A tap that was accepted goes on when the app opens and clears its old
  notifications. Then the result shows only in the app.
- Stop needs only that the agent still works. It no longer compares when the
  chat last changed, because the app does not know that off the screen.
- An answer goes out only to the same single question. When it is closed or
  another one is open, the notification says "This question is no longer open."
  and has no buttons.
- When nothing went out, the notification stays with its buttons and says so.
  After eight seconds without an answer from the server, it says so too, though
  the message can still arrive. The next tap checks the question again.
- With the app lock on, there are no buttons.
- Alerts from a background check had no buttons then. P92 adds them.

### P90 Android: a check finds turns that began and ended since the last one (2026-12-29)

- The first part of #354. A background check compares two lists, so it missed a
  turn that was never seen working. Like iOS (P55, `snapshotOutcome`), a chat now
  alerts when it is idle or failed and unread, and was read when last seen.
- A new chat alerts when it was created after everything the phone has seen. That
  compares times of the server only, never the phone's clock.
- `updated_at` must be newer too. A turn moves it, and reading a chat or marking
  it as unread does not, so one turn never alerts twice.
- A failed chat the phone did not know still alerts even when it is not unread:
  the server counts only answers as unread, and a turn can fail before one.
- As on iOS, a second turn in a chat that is still unread gives no new alert.
- A turn that someone stopped gives none, if the phone saw it stopping.
- The first check stays quiet, also about unread chats, and so does the first one
  after the update for the chats it already knew.

### P91 Android: notifications for messages from an agent (2026-12-29)

- The second part of #354. A message that an agent sends with `notify_user` was
  only in the inbox. It now gives a notification, from the open app and from a
  background check, as on iOS. Other inbox entries give none.
- It belongs to "Needs you" and follows that switch. It has no buttons.
- Each message alerts once. The app remembers hashes of the last 100 message IDs,
  never the text. A message that was read elsewhere gives no alert, and with the
  inbox open on screen, in any window, a new one gives none either.
- The first list is quiet, also after "Needs you" was off, so that old messages
  do not arrive all at once.
- A tap opens the inbox of that account. The message has no link of its own. iOS
  opens the chats instead.
- With the app lock on there is no title and no text (P94).

### P92 Android: buttons on alerts from a check (2026-12-29)

- The third part of #354. An alert from a background check now has the same
  buttons as one from the open app: the answers and Reply for a single question,
  and Retry for a failed build. They follow P55 and P89 without a difference.
- The work is the same as for a tap without the running app, also while the app
  runs, because the running app does not know alerts from a check.
- Retry needs to know what the user may do with the workspace. One check asks
  that for at most three failed builds. A further one, or one where the question
  fails, has no button, and a tap on it still opens the workspace.
- There is no "Build log" button. A tap on the notification opens the same, and
  a button that opens the app does not remove the notification.
- With the app lock on there are no buttons.

### P93 Android: background checks are on for new accounts (2026-12-29)

- The fourth part of #354. The product owner changed the default of O10. An
  account that is set up from now on is checked every 15 minutes, because without
  checks or push (P87) nothing tells people about an agent while the app is closed.
- The setup stores the 15 minutes whatever the answer to Android's permission
  dialog is. Without the permission a check reads nothing. When someone allows
  notifications later in Android's settings, the checks work without a further step.
- "Off" is stored now and stays, also through an update, and through a sign-out
  and a new sign-in to the same deployment as the same user. Before, the app
  removed the choice.
- An account from before this update keeps what it has. One without a stored
  interval stays without checks, because the app cannot tell "Off" from "never
  chosen" there.
- The setting says that checks use some battery and can be late.

### P94 Alerts hide the chat's text while the app lock is on (2026-12-29)

The product owner wants no text of a chat on the Lock Screen while the app lock is
on (#355). This is the rule for both apps. Android already did it.

- A notification then has the app's name as its title and only its kind as the
  text. No chat title, question, error, workspace, deployment or message of an
  agent, also when a button did not work. The kinds on iOS are "Needs you",
  "Finished" and "Failed".
- A tap opens the same place as before, after the unlock. For that the
  notification keeps the IDs of the account and of the chat or workspace.

**iOS**

- Turning the lock on removes the notifications with text of all accounts. It
  does not rewrite them, because iOS would show them as new. The titles of the
  answer buttons, which iOS keeps apart from the notifications, go too.
- The app does the same at every start with the lock on, for notifications of an
  earlier version.
- Turning the lock off changes only new notifications.
- A notification that is just being shown as a banner when the lock is turned on
  can still be read until it goes.

### P95 Android: the browser sign-in checks who answered (2026-12-29)

- An OAuth server can name itself in its answer (`iss`, RFC 9207). When the
  answer has a name, it must be the one that the deployment gave in its metadata,
  or the address the user typed. Otherwise the app sends the code nowhere and says
  that the sign-in was cancelled.
- When the metadata names another `https` address as the server, the page says so
  with that address, and no longer that this is not a Coder deployment.

### P96 Android: limits for streams, and a start that never locks out (2026-12-29)

- One message of a live stream may have 8 MB, as much as one HTTP answer. A
  bigger one ends the connection while it is still arriving, and the app connects
  again as after any lost connection. The app does not offer compression for
  streams, because the unpacked size is not known before. At most four finished
  messages wait for the app to read them; then the connection waits too.
- OkHttp 5 replaces 4.12, because only it lets the app see the bytes of a stream
  before a message is complete.
- The widget, the launcher and the assistant read at most 20 pages of chats that
  need attention, which is 1,000 chats.
- When the app crashed twice in a row within 30 seconds after it opened a
  deployment at the start, the next start does not open it. A screen offers Try
  Again, Switch Deployment and Sign Out, so the other deployments stay reachable.
  Android's own record of how the app ended decides that, so closing the app by
  hand does not count. The screen stays until the user chooses, also when Android
  ends the app meanwhile. After Try Again, two more crashes bring it back.

### P97 Android: limits for large and unusual data (2026-12-29)

Each limit is far above what a real deployment or workspace needs.

- **Files page:** one line of a workspace's answer may have 4 MiB, a whole answer
  8 MiB. The longest real one, the names of 5,001 files, has under 2 MiB. More
  ends the file session. A download stops as soon as the file gives more than the
  size it had at the start. Before, it stopped after the last byte.
- **Shared files:** the first 100 MiB of a share are always copied. After that the
  copy goes on while the phone has more than 1 GiB free. Otherwise the app says
  that it could not read the file. A share that the user leaves stops copying.
- **Changed words in a diff:** the app stops marking words after 10 million steps
  in one file, and the rest of the file shows without marks. At most two files
  are worked out at once.
- **Template parameters:** the app no longer tests a value against the template's
  pattern. The server does that with each evaluation and reports the error on the
  field, which holds the submit back as before. The minimum and maximum of a
  number stay in the app. This changes the rule for the submit button above.
- **Default schedule:** the list of the user's workspaces ends after 40 pages, which
  is 1,000 workspaces.
- **Times:** a time of a workspace or chat outside the range of JavaScript's dates
  counts as no time, as in log lines already. A chat without a valid time of its
  last change sorts as the oldest.
- **Skills:** front matter may have 32 levels and 64 KiB, the size limit of a skill.
- **Large messages:** a message is formatted up to 2,000 blocks and spans and 500
  links. From the block that goes over, the rest shows as it was written, and later
  links are plain text. Both apps use the same limits. On iOS a code block counts as
  four, because it takes that much longer. Added on 2027-01-01.
- **Long texts:** a message shows its first 100,000 characters, and a code block or
  the output of a tool its first 64,000. Both end at the end of a line if one comes
  within 2,000 characters, and after 10,000 lines at the latest. A line below says
  that the rest is too long to show, and that Copy has all of it where that is true.
  Saved copies and what the app sends stay complete. Added on 2027-01-01.

### P98 Android: one cleanup for every end of a session (2026-12-29)

A session ends by Sign Out, by removing a deployment, because the server refuses
the session while the app is open, or because a background check finds that out.
All four now delete the same things of that account on the phone:

- offline copies, drafts and background checks with their notifications, as before
- the state that the app keeps for the account: selected project, organization,
  workspace and tools, tabs and terminals of the panel, which parts of a chat's
  overview are folded, pending starts
- the chats that the share sheet, the app's menu and its widget on the Home Screen
  show
- the log or workspace file that was shared last to another app

**What stays**

- The account's settings, for a later sign-in as the same user: app lock, offline
  copies, notifications and background checks (P93), completion sound, appearance,
  voice, and how diffs look.
- The app's own registration at the deployment. It gives no access to the account,
  and a new sign-in uses it again. Otherwise each sign-in would add another app to
  the deployment's list. It goes when the user removes the deployment from the
  recent ones.

Files that the user attached to a draft go when the open account ends, and at each
start as before. At a start the app also deletes what older versions left behind for
accounts that are gone. Files whose account it cannot tell go after a week, so a
sign-in that was broken off keeps its registration for the next try. A shared log or file has a new address each time, so an app
that got an earlier one cannot open the next.

### P99 Android: saved chats whose key is locked (2026-12-30)

The key of the saved chats (P82) needs an unlocked phone. On a phone with
Android 17 the app said that it could not save chats although the phone was
unlocked. On emulators with Android 16 and 17 the same happens when Android
unlocks the phone but holds back the keys that need it. How a phone gets there
is not proven. An unlock without the PIN, for example by a trusted device, fits.

- The key keeps its rule. Without it, code that runs on a locked phone could
  open the chats.
- In this state nothing is lost: the app makes no new key, overwrites nothing and
  deletes only copies that are older than 30 days. It cannot save either.
- The app says so below "Keep chats on this phone" in Settings and below the
  offline line of the lists: "Saved chats are locked. Enter your phone's PIN,
  pattern or password to open them." With a connection the lists say nothing.
- "Unlock" opens the system's prompt for the PIN, pattern or password. A
  fingerprint was not enough on an emulator, so the prompt does not offer it.
  Cancel changes nothing, and no prompt opens by itself.
- The app also tries again when it comes to the front, after the app lock and
  when Android reports an unlock. A PIN typed into the app lock is enough.
- When the user unlocks the phone with the app in front, Android calls the phone
  locked for a moment more, 0.4 seconds on an emulator. An attempt in that time does not count, and
  the app waits up to 5 seconds for the phone.
- When the key opens, the app saves the current list and the open chats at once.
- The system log gets one line when the state begins and one when it ends,
  without any data of the account.
- iOS has no such state.

### P100 What the app shows as it is, and when it asks (2026-12-30)

Both apps. Android leads the wording, iOS uses the same words.

**Links**

- A link in a message opens at once, as on the web. The app asks first when the
  text of the link names another address than the one it opens: the text holds
  an address with another host, or it is itself a bare domain with another host.
  A leading "www." does not count, a subdomain is another host. A local address
  is compared before it becomes the forwarded one.
- A text without a scheme counts as a domain only when its last part is in a
  list of usual top-level domains, or when it is the host of a deployment that
  is signed in. File names (README.md, main.rs) and code (React.memo, ASP.NET)
  never ask.
- A link whose text holds hidden characters asks too.
- So does one whose text has `http://` or `https://` but no address that the app
  would open, for example one with a user name.
- In the terminal, a program can put a link on any text, and the library gives
  the app only the address. Such a link always asks. An address that stands on
  the screen itself opens at once. An address with a user name or a password
  does not open. On iOS the terminal library opens no links.
- The question is "Open This Link?" with the whole address below it, the host in
  its ASCII form, and "Open" and "Cancel".
- The question belongs to the unlocked content of the account. The app lock and
  the end of the session take it away.
- The SSH command and `coder rm --orphan` are offered only when every name in
  them follows the rules of coderd (`codersdk/name.go`, `provisioner/regexes.go`,
  and older agent names with underscores). The workspace stays in every list.

**Hidden characters**

- One rule for both apps, with the cases in `shared/fixtures/hidden-characters`.
  It is the list of the web (`invisibleUnicode.ts`) by code point, with tag
  characters, variation selectors, the zero width non joiner and the empty Hangul
  letters (U+3164, U+FFA0), and without what is ordinary text: joiners inside an
  emoji, joiners and non joiners after letters of scripts that need them, one
  variation selector after a character that can have one (after ASCII only the
  digits, # and * of a keycap), the tags of a flag, and a byte order mark at the
  start of a line of a file. This is stricter than the web, which lets the non
  joiner pass everywhere. Personal and project instructions keep the list of the
  server for their warning, because it removes those characters there.
- Diffs, code blocks and inline code, files that an agent read, and paths show a
  replacement character for each UTF-16 unit, so marks and colors stay in their
  places. Ordinary prose stays as it is. The page of a file says "Contains hidden
  characters". The copy buttons and "add to chat" keep the real text, a text
  selected on the screen is copied as it is shown.
- The composer counts by this rule. Text from a link, another app or an
  assistant loses hidden characters before it goes into the draft, and the
  composer says so once. What the user types or pastes stays.
- An upload whose name starts with a dot or holds hidden characters asks first,
  before anything is sent. Then comes the question about a taken name, one at a
  time.

**A prompt from a link** (2027-01-01)

- The text of a link shows alone in New chat. The user's own draft stays as it is
  and comes back with "Discard", or once the form closes or the chat is sent.
- Above it stands "This text came from a link" with the caution of the web. It
  stays until the text is sent or discarded, also after an edit.
- The text is never saved, also not after an edit. Without the process it is gone.

**Copying in the terminal** (2027-01-01)

- The first time a program in a terminal wants to copy, the app asks: "A program in
  this terminal wants to copy text. Let programs here use your clipboard?", with
  "Allow" and "Don't Allow". Nothing is copied before the answer.
- The answer holds for this terminal until it restarts. It is not saved.
- A program can copy only while its terminal is on the screen, and at most 100,000
  characters at once. Longer text is dropped.
- The question is a row above the keys, not a dialog, so it cannot appear under a
  finger that is typing. Copying a selection by hand never asks.

**Previews of the agent** (2027-01-01)

- A preview that the agent publishes gets a tab that is not selected. Nothing loads
  before the user opens it, with the tab or the card in the chat. This differs
  from the web. The saved tab remembers that it waits.
- If such a preview becomes the shown one because another was closed, the panel
  says "The agent published this preview. Nothing loads until you open it." with
  "Open preview".
- A preview that the user has opened loads again when it is published again.

**Tool cards**

- The row of a call shows the agent's sentence (`model_intent`), as on the web.
  The opened card starts with the readable name of the tool and the MCP server
  that ran it: "Delete branch, through GitHub". Receipts and voice mode stay short.
- Without a sentence the row names the tool, and the opened card starts with
  "Through GitHub". Built-in tools have no such line.
- A call to an MCP server that shows as a command, a file or a diff keeps that
  look. Its row has the icon of the server, and the opened card starts with
  "Through GitHub".
- A server that is not in the user's list is "an MCP server". Until the list is
  loaded, the card names no server.

### P101 Android: a sent message that never appears (2027-01-01)

The rule is the iPhone app's. A sent message waits for the message or the queued
row that the server's reply names, so a message from another device no longer ends
it. If the reply names nothing, equal content ends it.

A queue update that is newer than the reply, comes at least 5 seconds after it and
still lacks the message ends the wait. The message goes from the chat and a notice
says that it did not appear. The notice goes when the message arrives after all, at
the next send and when the chat opens again. The app does not send it again.

### P102 Android: more in the file diff and the Git panel (2027-01-01)

This follows iOS: the next file, wrapped lines, the bar for comments that wait for
the next message, the offer to pin a project after a chat moved there, and the
actions to copy a pull request's link or the branch. These parts differ:

- Wrap lines is a button in the header. Both sides of a split diff always wrap.
- Next file is off while a comment is being written, so its text is not lost.
- On a phone the diff stays open after a comment is added. Review closes the panel
  and opens the keyboard for the message. A window with room for the panel shows
  the comments in the composer beside it, so it has no bar.
- A path longer than three lines loses folders at its start, so the file name always
  shows. TalkBack reads the whole path. Where the buttons leave too little room, the
  path has its own row below them.
- In a window lower than 480 dp, such as a phone in landscape, the panel hides the
  row with the views and "View PR" while a file is open, so the diff has more lines.
  Back to the files brings it back.

### P103 Android: the compaction threshold in the context sheet (2027-01-01)

The context sheet has the slider, the source and Reset of the iOS sheet, with the same words.

- The section takes the place of the "Compacts at" line, which said the same. The line comes
  back below it while the organization's override could not be loaded.
- When the user's own thresholds did not load, the section is hidden, because it would
  call a saved threshold the model's default.
- A failed save or reset uses the words of the settings page.

### P104 Android: the terminal's text size (2027-01-01)

As P72 on iOS: a pinch changes the text size in whole steps, from 8 to 32 dp. Every terminal
on the device then uses it, also after a restart. Until then the size follows the system's.

- **The program:** during the pinch only the picture changes. The program gets its new rows
  and columns once, at the end. Other windows of the same session get them too, as with any
  change of the size.
- **The magnifier** of the terminal library is gone. It made the picture larger only while
  two fingers were down.
- **While text is selected** two fingers do not change the size.
- **TalkBack:** the size is a stop of its own above the lines, and a swipe up or down changes
  it. On iOS the whole terminal is that element. Here it is small, so it covers nothing that
  the terminal library offers to TalkBack.

### P105 The iOS app lock covers every way into the app (2026-12-29)

"The app lock is on" means the setting, not that the app is locked right now. The
product owner chose the rule for Siri and Shortcuts (2026-12-29), as on Android
(P42).

- Siri and Shortcuts get nothing from the chats. The pickers and the search for
  chats, workspaces, projects and models are empty and say that the lock is on.
  Ask Coder starts no agent and says to open Coder. Check My Agents gives counts
  without titles.
- Open Chat and Talk to Coder still open the app, behind the lock. A saved
  shortcut keeps its chat but shows no title.
- Voice mode ends when the app locks. Nothing half spoken is sent, it stays as text
  in the composer. With the app lock off, voice mode goes on as before.
- Leaving the app locks it on every page, also on the sign-in pages while another
  account is signed in. Those pages stay usable, so a locked account can still be
  left (P49), but what opens from them is behind the lock.
- Signing in never turns the lock off, and "Not Now" does not either. The last page
  of the sign-in offers the lock only while it is off. Settings turns it off.
- On a device without a passcode nothing can check the owner. The app then opens,
  turns the lock off and says so.

### P106 Limits for Markdown in the iPhone app (2026-12-30)

An agent's text can hold Markdown that no person writes and that costs far more
to show than its length suggests. The iPhone app limits three things. The text
itself always stays readable.

- Quotes and lists show 8 levels, as each one takes width from the text. Bold,
  italics and links show 32. What is deeper shows as plain text at the last level.
- A table with more than 5,000 cells shows as its source in a code block. So does
  one with more than 100 cells whose source has fewer characters than cells,
  because the missing cells of a short row are filled up.
- A text with more than 50,000 characters that can start a level, or with more
  than 1,000 quote marks in a row, shows as plain text.

### P107 Limits for tool results in the iPhone app (2026-12-31)

A tool result can be far larger than anything a person would read. The iPhone app
limits the work for it.

- The line diff of the edits of one call compares at most 4,000,000 pairs of
  lines, about 2,000 by 2,000. Above that only equal lines at the start and
  the end match, and the rest shows as removed and added.
- The transcript of an ACP agent holds 10,000 messages. The card of an agent inside
  it does not show a transcript of its own.
- A number that does not fit shows as the largest number that does.
- The app does not check the pattern of a template parameter. The server checks
  it, and its message shows at the field.

### P120 The iPhone app sends the session token only to the API (2026-12-29)

A deployment serves workspace apps on its own origin and passes the
`Authorization` header on to them. So the token follows the route and not only
the origin.

- The API client refuses to send the token to a path outside `/api/`, or to one
  with a dot segment. Every identifier in a path is encoded as one segment.
- Images and icons load without the token, as on Android. Only the content of a
  chat file, `/api/v2/chats/files/<UUID>`, gets it.
- `coder-ios://chat/<id>` and `coder-ios://workspace/<id>` open only with a UUID.

### P121 The iPhone app signs in only at the address the user entered (2026-12-29)

- Every OAuth2 endpoint of a deployment has to be on the origin the user
  entered, as on Android. A deployment that answers at one address and signs in
  at another shows that other address and asks the user to enter it, if it is
  theirs. A pasted token still works there (O18). The loopback case (D81) stays.
- An account that signed in before this at such an address keeps its session.
- When the answer from the browser names its issuer (RFC 9207), it has to be the
  same deployment. Coder does not name it yet.
- A redirect is followed only for a read on the same origin. A WebSocket follows
  none.

### P122 Which addresses open, and answers that look like commands (2027-01-01)

- On both apps, an address that comes from a deployment, a template, a repository
  or an agent opens only with http or https. iOS has one check for it,
  `URL.isWebLink`; mail addresses in messages and notifications open there too.
- So an external app of a template with another scheme, such as `ssh://`, `vnc://`
  or `zed://`, does not open from the phone. Its row stays in the list, greyed out
  with a lock. On iOS it says "Does not open from the Coder app", and so does the
  row of an app that needs a session token.
- On iOS, "/clear" and "/compact" are commands only when they come from the
  editor. An answer to a question and a spoken message are always messages, also
  when their text is the same.

### P123 iOS: a start that never locks out (2027-01-01)

The rule is Android's (P96): when the app ended by itself twice in a row within 30
seconds after it opened a deployment, the next start does not open it. A screen
offers Try Again, Switch Deployment and Sign Out, and stays until the user chooses.
After Try Again, two more ends bring it back.

- iOS does not tell an app how its last run ended. The app writes a mark when it
  opens a deployment and removes it after 30 seconds, or when it leaves the screen.
  A start that finds the mark counts one failed start. Closing the app by hand
  leaves the screen first, so it does not count. An empty battery in the first
  seconds does.
- A start in the background opens nothing on the screen and does not count.
- Another deployment starts its own count. A notification or a share for a held
  deployment does not open it. The share waits for Try Again.

### P124 iOS: one cleanup for every end of a session (2027-01-01)

The rule is Android's (P98). Sign Out, removing a deployment, a session that the
server refuses and one that a background check finds refused all delete the same
things of that account on the phone, in one place in the code, `AccountData`.

**What goes**

- saved copies, downloaded attachments and the web data of previews
- the state that the app keeps for the account: selected project, recent projects
  and models, tabs of the panel, region, pending starts, uploads on their way
- background checks with their notifications, and what the share sheet, the app's
  menu and its widget show
- when the open account ends, and at each start: files made for a preview of a
  pasted text or for the share sheet

**What stays**

- The account's settings, for a later sign-in as the same user: notifications,
  whether chats are kept on the phone, and how diffs look.
- The app's registration at the deployment.

Removing the deployment deletes these too. If it is still signed in, its token goes
from the phone at once, and the app then asks the server to revoke it. Before the cleanup the session stops
writing, in every window, so a delayed save brings nothing back. Uploads stop. A
start does the cleanup once more for accounts that are signed out or gone, in case
the app ended in the middle.

A session that the server refused stays on the screen. Until the next sign-in the
widget, the app's menu and the share sheet show nothing of it.

**Drafts and choices** (2027-01-01). Message drafts, the draft and choices of New chat and
the protocol of listening ports are kept per account, under the web's key with the
account in front, and go with the session. Two accounts no longer share the draft of
New chat.

What an earlier version kept without the account:

- With one account on the phone, all of it moves to that account at the first start.
- With several, the draft of New chat, its organization and its workspace go to the
  account that is open. What names a chat, project, workspace, organization or model
  goes to the account that reads it. What no account read is deleted after seven days,
  or when no account is signed in any more.

The web data of previews stays on a list until it is deleted, because a preview that is
still closing can hold it. The app tries again for a while and at the next start. A
window that was open also forgets its last chat.

### P125 iOS: limits for what a server or a workspace sends (2027-01-01)

These are Android's limits (P96, P97). Each is far above what a real deployment or
workspace needs.

- **Files page:** one line of a workspace's answer may have 4 MiB, a whole answer 8 MiB
  and 100 fields. More ends the file session, and the page offers Retry. A download
  stops as soon as the file gives more than the size it had at the start.
- **Answers of a deployment:** 8 MiB unpacked, 1 MiB during sign-in and for the check of
  a region's latency, which also ends after 5 seconds. A longer one stops while it
  arrives and counts as an answer that the app cannot read, or as no Coder deployment
  during sign-in. A file of a chat may have 100 MiB, because that is the longest
  recording that Coder stores.
- **Live streams and terminals:** one message may have 8 MiB. At most four wait for the
  app to read them, then the app reads no more and the server has to wait. Nothing is
  dropped, and a terminal that prints faster than the phone can show it slows down.

### P126 iOS: the sign-in page of an MCP server has no session (2027-01-01)

- The app sends the connect and the callback request to the deployment itself. The web
  view between them shows the provider's pages, keeps nothing and has no session of
  the deployment. It opens web pages only and gives them no camera or microphone.
- The app takes the provider's answer only at the address that the connect request
  named, with the state of this attempt, and once. It sends the answer to the address
  of the deployment that it uses itself.
- Below the server's name the sheet shows the address of the open page: with a lock for
  https, with "http://" otherwise, and foreign letters in their "xn--" form.
- When the provider or the server refuses, the sheet closes and the page shows the
  server's message.
- A provider that is the deployment itself asks for a sign-in in the sheet. A sign-in
  service that does not allow web views inside apps, such as Google, cannot be used
  there.

### P127 iOS: no sign-in runs over a live session (2027-01-01)

As on Android. The address of a deployment that is signed in opens its session, typed or
chosen from the recent ones, by browser or with a token. With the app lock on it stays
behind the lock. Nothing is deleted, drafts stay, and a token that was pasted is not used.
Who wants another user on that deployment signs out first, which cleans up as in P124. A
session that the server refuses asks to sign in again.

A new sign-in is stored once the server has said who it belongs to. Until then the phone
does not change. If that request fails, the tokens cannot be stored, or the user leaves the
page, the app asks the server to revoke the new tokens. A pasted token stays valid, so the
user can try it again.

- Limit: if the app ends in those seconds, the new tokens stay valid on the server until
  they expire, or until the same user signs in again.

### P128 iOS: addresses in another script, and which regions are checked (2027-01-01)

- The name of a deployment in another script shows as `xn--…`, the name that is looked up,
  as Safari shows a name that mixes scripts. It can look like a name that it is not.
  This is so wherever the address says whom to trust: sign-in, the account panel, a
  session that ended, a share and the sign-in of an MCP server.
- The app connects to a region only over `https`, or over `http` when the address of the
  deployment itself is `http`. Any other region stays in the list without a latency, and
  a terminal goes through the primary region instead.
- Latency checks run 6 at a time, for at most 64 regions. A check does not follow a redirect.
- A link that opens New chat to debug a workspace build attaches the user's own build log
  in the user's own organization, as on the web.

### P129 iOS: how much of an arriving block is repaired (2027-01-01)

The app closes open bold text, links and code marks of a reply that still arrives, with
the web's own remend. The web repairs the whole block. The app repairs the last item,
paragraph or table row only, since these marks do not reach into the next one. The parts
before it get remend's escapes.

remend reads a text again for each of some markers. A part for which that would take about
10 ms shows its open marks as written. The estimate counts characters and no time, so the
same text always shows the same way.

### P130 Code over 16 KB and lines over 2,000 characters have no colors (2027-01-01)

This holds on iOS and Android. The text stays whole, and copying and scrolling work as
for any other code.

- **Code over 16 KB** stays plain. Android has this limit already, and so has the text of
  a file on iOS.
- **A line of more than 2,000 characters** stays plain, and the lines around it keep their
  colors. The time for a line grows with the square of its length. The limit is in the
  highlighter that both apps share (`tools/shiki/core.mjs`).
- A block of 16 KB with only lines just below that limit can still take about 5 seconds on
  iOS. The app stays usable, but other blocks get their colors later. Such a block is rare,
  so iOS has no time limit. Android stops after 3 seconds.

### P131 The start page with the figure (2027-01-01)

The product owner's demo of 2027-01-01 replaces the page of `Onboarding-Welcome`. It has
the logo, the figure as thin lines, "Start building your autonomous agent workflows",
"Connect to a deployment", "Try a demo" and "About Coder". The sample rows, the long text
and the badge are gone. Colors follow O1. Both apps have it.

- The lines are the demo's. Both apps test their port against
  `shared/fixtures/contracts/onboarding-figure.json`.
- It plays for 5.6 seconds each time the page newly comes up, also beside the address form
  and for someone who has accounts: at a start of the app, after a sign-out, an ended
  session or the demo, and when the user switches the deployment (product owner,
  2027-01-02). The final picture is there at once after a link, with a share, and back from
  a later page on a phone. A rotation, a fold or a return to the app goes on where it was.
- Beside the address form it goes on while the user types or takes the next step.
- On a phone someone who has accounts gets the address form without this page, and so does
  Add Deployment everywhere.
- A tap ends it, and a tap at the end plays it again. The buttons can be used as soon as
  they show.
- With less motion it is the final picture, without blinks and swing. With VoiceOver or
  Switch Control the headline and the buttons are there from the start.
- No time passes while the page is covered or the app is in the background, and nothing is
  drawn. At rest it draws 12 frames a second, and all frames only for a blink.
- The figure is as large as on a phone on every screen. Where the headline is high up it is
  smaller, and it is gone in landscape on a phone and with the largest text. Then the page
  scrolls, so every button stays in reach.
- On the iPad and the open Duo the page stands left of the address form, without
  "Connect to a deployment", because the form is the way in.

On Android (2027-01-02):

- It plays each time the page newly comes up: a cold start, a sign-out, an ended session and
  the end of the demo. The final picture is there at once after a link or a share, after back
  from the address, and with the animations of the system off. A rotation, a fold or the
  background does not start it again.
- With TalkBack the headline and the buttons are there from the start, and the figure plays.
- From 752 dp the logo and the figure stand left of the headline and the buttons, also in
  landscape on a phone. Where there is no room for the eyes the figure goes and the page
  scrolls.
- "Switch deployment" stays, below "Connect to a deployment", while other accounts exist.

### P132 iOS: the address form is a sheet, and the address is checked while it is typed (2027-01-01)

"Connect to a deployment" opens the sheet of the product owner's demo over the start page.
The address, what the check found and "Continue in browser" are on one page. The pages "Where
Is Your Deployment?" and "Deployment Found" and the step labels are gone. Add Deployment, and
the page after a sign-out or an ended session, show the same form without the start page below
it. On the iPad and the open Duo it stays beside the start page (P131), and a fold moves it
into the sheet and back with everything in it.

- The check starts 0.7 seconds after the last key, or at once with Return. "Continue in
  browser" works when it found a deployment. An edit drops the answer and everything that was
  known, so nobody signs in at another address than the field shows.
- As before, the check registers this app with the deployment once (Q7). Now that happens
  without a tap on "Continue".
  An edit drops a check but not its request, so the checks of one deployment register one
  after the other, and the later one finds the client of the earlier one.
- The check after a pause never opens a session that is signed in. Return, a recent
  deployment, "Try Again" and "Continue in browser" do (P127).
  Return and a recent deployment do so also while a check runs.
- Typing the address of a deployment that is signed in does not check its client again. The
  client belongs to the tokens of the session. Only Coder's own "invalid_token" makes the app
  register a new client. Any other answer is an error and changes nothing.
- The demo says "Signs in with your identity provider" and "No client secret is stored". The
  app does not know how the deployment signs people in, so it says that the browser does it.
- The sheet can be closed at any time. It keeps the address, and a sign-in that runs ends as
  in P127. After the sign-in it closes, and the page with the choices comes.

### P133 Android: the address form is a sheet over the start page (2027-01-02)

"Connect to a deployment" opens the sheet of the product owner's demo over the start page,
as on iOS (P132). Add Deployment shows the same form as a page, because there an account is
open. What the page did before stays:

- The check starts half a second after the last key and needs no tap. It registers nothing:
  the app registers with the deployment (Q7) after "Continue in browser".
- "Continue in browser", or Go on the keyboard, works when the check found a deployment. An
  edit drops the answer.
- The session token (O18), the other address of a deployment (P95), what to check after a
  failure and the recent deployments are where they were.
- A signed-in deployment opens instead of a new sign-in, as before.
- The sheet can be closed while no sign-in runs, and keeps the address.
- The demo says "Signs in with your identity provider" and "No client secret is stored". The
  app cannot know how the deployment signs people in, so it says that the browser does it.

### P134 iPad and the open Duo: a rail, one right side and a column (2027-01-02)

The product owner drew the wide layout anew. It replaces the top bar with the places (O19,
screens 29 and 30). The layout still goes by size class and width, never by device.

**The rail** is a column at the left edge over the full height.

- On top a round button closes it. Then come the places with an icon over the label: Agents,
  Projects, Automations and Workspaces. Agents has the number of needs you (O19). The figure
  that stood at the foot is gone with the one of the phone's bar (2027-01-02).
- While the rail is closed, a round button with three lines stands left of the list's title.
  The rail is open at the first start, and the choice is kept on the device.
- The rail slides in and out in 0.3 s, and the list and the page move with it. Its button stays
  in place and turns from the three lines into the X. With Reduce Motion the rail is there at once.
  Android does the same, but there the button with the three lines fades. With animations turned
  off, or in a half-folded window, the rail is there at once.
- The labels keep their size with large text, as in the phone's bar. Holding one shows it
  large. In a low window the places move up, then they scroll.

**The list** has a large title, without the logo, and search and filter in a pill beside it.
Its rows are the phone's (O19), and the chosen one is filled. In Projects the chats of a project
open below its row (P146).

- The search field opens below the title. It ends with the button for "Search or jump to",
  which had its place in the top bar. Cmd K stays.
- The lists have the phone's groups, so the tabs of Projects, the states of Workspaces and
  the filter for paused automations are gone. A status from the filter sheet of Workspaces
  brings its chips back, as on the phone.
- Projects can be searched by name here. A row also has the number of automations, on iOS
  only. The server tells only the user's own chats. Automations are counted only when the
  whole list was read without a filter.
- Dragging the divider to the left edge, or the shortcut, hides the list. Then the rail shows
  in any case. Its top button, with the unread count, and a tap on a place bring the list back.

**One right side for all places.** A place changes only the list. A row of the list replaces
the page on the right, and a link in a page changes only the right side. So a chat stays
open while the user looks through the projects. A second tap on a place scrolls its list
to the top. When the Duo closes, the page on the right is shown in its tab, and when it
opens, the list is the one of that tab. Settings takes both sides, and the page is there
again after it.

**The column** at the right edge has the picture, which opens the panel, then for an open
chat its workspace and "Share", and at the bottom a button that creates what the list holds,
for those who may. The chat's header keeps the title, the status, the workspace with its
menu, the three dots and the button of the inspector (P137 replaces it while the panel is open).

**Glass:** the round buttons and the pills of the wide layout are the system's glass, in the
rail, the list's title, the chat's header, the panel's card and the column. Before they had an
outline only. The button that creates, and the button of the inspector while the panel is open,
have the light fill of a primary action in the glass. Buttons inside cards keep the web's outline.

On the open Duo the system draws the clock and the signs at the top of this column
(`toolbarVerticalBehavior`), which O5 had turned off.

### P135 Automations and search on a project's page (2027-01-02)

- The page lists the automations that start their chats in the project (`project_id`), as
  P85 has them for a chat: only when there are some, or when they could not be read. An
  automation that sends to one existing chat of the project is not listed, because its
  answer does not name the project.
- The server lists automations for an organization and cannot filter by project, so the app
  reads that list and keeps those of the project. It is read when the page opens, comes
  back or is pulled down, not every 30 seconds.
- A row opens the automation over the project, as in a chat, and the way back leads to the
  project. In wide windows the list beside it stays (P134).
- Search asks the server as the search of the chat list does, limited to the project and
  to chats that are not archived. It has no filters. On phones the magnifier in the bar
  opens the field, and the results take the place of the page. In wide windows the field is
  above the chats.
- Android has both since 2027-01-02. There the magnifier opens the field in wide windows too,
  as on its other pages, and the results take the place of the page.

### P136 iOS: one viewer for a chat's attachments (2027-01-02)

- Attachments open in one full screen viewer with previous and next, a swipe and a strip
  of small pictures. It goes through the list it was opened from, in that order: the
  transcript, a turn's files, the browser, or the panel with its filter. Expired files are
  left out. A file from the composer opens alone.
- The app draws pictures, PDFs and text up to 2 MB. CSV, video, SVG and office files stay
  with the system's preview, which keeps every swipe over it. There a swipe works only
  from the 24 pt at the sides. The buttons and the strip always work.
- Only the shown file and its two neighbours are loaded, and the pictures visible in the
  strip, because the server has no small versions. A download ends when its file is none
  of them any more, unless the chat also shows the file.
- A link in a document always asks first, with the question of P100, because the text on
  the page need not be the address. Only web links open. This also goes for the system's
  preview.
- An animation of more than 8 megapixels shows as a still picture, because the system
  decodes its frames in full size.
- The panel's filter stays All, You, Team and Agent. The product owner's demo has no Team,
  but a shared chat can have files of others. It shows only when the files have more than
  one sender.
- The demo's Delete is left out: the API has no request that deletes a chat's file.
- "Quick Look" in a file's menu is now "View".

### P137 iPad and the open Duo: the panel is a card in the place of the list (2027-01-02)

The product owner drew the chat with its panel anew (P134 has the rest of the wide layout).

- **Place:** the open panel takes the place of the list and the rail. An arrow before the
  chat's title closes it, and both come back as they were. The arrow has the unread count of
  the hidden list. The button of the panel is gone meanwhile.
- **Three panes:** a window with 360 pt each for list, chat and panel, beside rail and column,
  keeps the list. There the button stays and there is no arrow. The rail counts also while it
  is closed.
- **Width:** the user can drag the edge while chat and panel keep 360 pt each. In a smaller
  window each has half. Nothing lies dimmed under the panel any more.
- **Full size** covers the chat, ends typing in the message field and takes the chat out of
  the Tab key. A terminal keeps its keyboard. The button that makes the panel smaller then
  has the unread count of the hidden list.
- **Tabs** are chips: Overview, Git, Terminal, Preview. The round + has more terminals, apps,
  ports and full size. The first tab is called Overview on the phone too. One terminal shows
  its name, from two on there are capsules.
- **Overview** has project, workspace and cost, then a row each for automations, repositories,
  branches, subagents and attachments. A row opens its page in the card. Holding a row moves
  it. The summary stands at the end. A count is missing while the server has not told all.
- **Back:** a project or a workspace opened from a chat lies over the chat. Back leads to the
  chat with its draft and the panel as it was, also after folding, and on the phone. If the
  chat was archived meanwhile or another row was chosen, Back leads to the list. The phone's
  sheet has no row for the project. A chat that is opened again from there is gone back to, and
  a project that is deleted there leaves the chat. In wide windows the way back from a workspace
  over its chat is in the column, in the place of the workspace's button, and Share is gone
  meanwhile. Other pages have their own button at the top. Android does the same.
- **Git** lists the files. A file opens the diffs of all files at its place. This differs from
  the web, which shows all diffs at once. The page closes when its file has no changes any more.
- **Commit** writes into the message field and focuses it. In wide windows the panel stays and
  full size ends. On the phone the sheet closes.
- **Folding** turns the panel into the phone's sheet and back with its tab and page, and closes
  the keyboard over it. A page of Overview is its open section there.
- **A project's page** has two columns only where each has 280 pt, more with larger text.

### P138 iOS: a chat streams only while it is on screen (2027-01-02)

The server marks a chat read when its stream opens and when it closes. So a chat under
another page or the new chat page, in another tab or under Settings closes its stream, and what comes in
meanwhile stays unread. Back opens it again from the version that the app has. Before, every chat on a
path kept its stream.

- The panel beside or over the chat counts as on screen, also at full size.
- The draft, the scroll position, the panel with its terminals and a message that is being
  sent stay as they are. None of them needs the stream.

### P139 iPad and the open Duo: the preview has its address at the bottom and a real full size (2027-01-02)

- **Address bar:** round, below the page, with the address, full size and Reload. The page ends
  above it, so the bar never covers it. The lock shows only for https.
- **Menu of the address:** the preview's name, Auto-refresh and Close. The capsules show from two
  previews on.
- **Auto-refresh** that is reconnecting or partial has a line above the bar, in the words of the
  phone. At full size the Reload button has a dot, and VoiceOver reads the words.
- **Keyboard:** while it is open the bar is gone and the page reaches the keyboard.
- **Full size** of a preview is the page and a column with only two buttons, smaller and Reload.
  List, rail, tabs, account and New chat are gone, also in a window with three panes. Smaller has the unread
  count of the hidden list. Git and the terminal keep their full size from P137.
- **Sign-in:** a preview that asks for a sign-in, whose sign-in failed, or that the user has not
  opened yet leaves full size and cannot enter it. The address is always there to read then.
- **Another chat** ends full size in every tab, because who opens one, such as a subagent, wants to
  read it. Also when a project page comes in between. Back from a workspace or a project finds the
  same chat as it was, at full size too. So does a restored window.
- **Leaving:** smaller, Escape, a notification, a link and the list end a preview's full size.
  While the focus is in the page, Escape belongs to the page alone: WKWebView does not tell
  whether the page used the key, and no script is added to the page for it.
- **Edge swipe:** it first only leaves full size, also of Git and the terminal. This is the swipe of
  the navigation stack itself, which then works as before. The swipe that starts anywhere on the
  page waits meanwhile. In wide windows no swipe leads back a page (P140).
- **Folding** keeps the page, its state and the full size. The phone keeps its sheet.

### P140 iPad and the open Duo: the way back from a page over another (2027-01-02)

A workspace, a project, an automation or a chat can lie over another page on the right side.

- **Command [ and VoiceOver's escape** lead back one page. The page below keeps its draft, its
  place and its panel. Command [ leaves full size first and does not close the panel. It also works
  while a preview's page has the focus, so the page does not get it. It does nothing while a
  sheet is open.
- **Escape** leads back from a workspace, a project and an automation, never from a chat: people
  press it there to end typing or to close a menu.
- **A page that the project opens itself,** such as its instructions, skills or access, keeps the
  navigation bar with a Back of its own (P142). While it is open, Command [ does nothing and Escape
  only ends typing, so that text that is not saved stays.
- **Order of Escape,** one step for each press: a dialog or a menu, what the message field does with
  it, typing in a field, the pane chosen with Tab, full size, the panel, then the page. Git at full
  size also leaves full size first. The terminal and a preview's page keep the key, also at full size.
- **No swipe back.** Measured on an 11 inch iPad: the navigation stack's edge swipe starts only at
  the window's edge, where the rail is, and not within 25 pt beside the list. So it would work only
  for a chat whose panel has the list's place. The stack's swipe that starts anywhere works beside
  the list and leaves a diff alone, but a drag over the panel's tabs left the chat. At full size the
  edge swipe still leaves full size (P139).
- Windows with the phone's layout stay as they were.

### P141 Android: what is typed in a project's forms is not lost (2027-01-02)

- **Creating or editing a project** asks "Discard unsaved changes?" on Cancel, Back and a swipe, as
  the instructions and the skills do. A skill also asks when a pasted file is not imported yet.
- **The instructions in a wide window** can give way to a row of the list, New chat or a
  notification. That does not ask. The draft stays with its project and shows when the instructions
  open again, as an automation's form does. It is gone once it is saved or discarded, or when the
  app is stopped.

### P142 iOS: Back can be seen on the open Duo, and a project's instructions ask (2027-01-02)

- **Open Duo:** the system moves Back and buttons that show only a symbol into a vertical bar at the
  window's right edge. There our column with the account picture covers them. So in wide windows the
  pages that keep the navigation bar draw their own Back, and their symbol buttons stay in the
  horizontal bar: a project's instructions, skills and access, an automation, and in Settings the
  personal instructions, the skills, the inbox and the lists of the default schedule. The bar cannot
  be turned off for one page alone, as the clock would move too.
- **Instructions of a project** ask "Discard your changes?" on Back and on VoiceOver's escape while
  there is text that is not saved, as the workspace parameters do. Back is hidden while they are saved.
  On the phone the swipe back does nothing meanwhile.

### P143 iOS: what is typed in a project's forms is not lost (2027-01-02)

Android has the same in P141.

- **Where the instructions give way without Back,** to another project, a notification or a link, or
  when a Duo folds, nothing asks. The text stays with its project and shows when its instructions open
  again. It is gone once it is saved, deleted or discarded, on sign out and when the app is stopped. A
  newer text on the server shows as the conflict.
- **Another row** now shows that project's page. Before, the row was selected and the first project's
  instructions stayed beside it.
- **New project, Edit project and a skill** ask on Cancel and when the sheet is pulled down. A skill
  also asks when a pasted file is not imported yet.
- **Personal instructions in Settings** ask on Back like those of a project.
- **When a Duo folds or opens,** New project stays open. Edit project on a project's page, a skill and the
  personal instructions close. Their input stays in memory in the same way and shows when the same form
  opens again. That also holds when another section of Settings takes the place of the personal
  instructions. Before, they stayed beside the newly selected section.

### P144 Android: number keys for the four places, and a way back (2027-01-02)

The number keys follow the order of the bar: 1 Agents, 2 Projects, 3 Automations, 4 Workspaces. The
numbers are fixed: where a deployment has no automations, 3 does nothing and 4 stays Workspaces. Settings
has only the comma.

- Control on Android, Command on iOS. Before, the keys were Agents, Workspaces and Settings. The system's
  list leaves Automations out where there are none.
- **A number key** does what a tap on the place does: in a wide window only the list changes. Under a sheet,
  a dialog or the account panel the numbers, the comma and Ctrl [ do nothing.
- **Ctrl [** and **Escape** in a wide window follow P140, also in the order of their steps. Escape on Android
  has no step for a pane, because Tab does not choose one. A new chat and a form are left with Back only.
- **Preview:** Ctrl [ goes to the app also while the page has the focus. Escape goes to the page first, and at
  full size one that the page does not use makes it smaller, as before.
- **Space and Shift Space** page down and up while the focus is in the transcript. In a field they type, and
  on a button they press it. A click does not put the focus there, so in a wide window Escape does: from the
  message field, and when there is no panel to close. It has no ring there and Tab does not stop at it.
- **A terminal** keeps every key without Shift, and Escape and Space also with it. Ctrl Shift [ is the app's.
- **Personal instructions** that are not saved stay in memory when a key, a tap or Back leaves Settings, and
  show when the page opens again. They are gone once they are saved or cleared, on sign out and when the app is stopped.
  A save that runs goes on after Settings is left. **Compaction** keeps a threshold in the same way, also
  when it opens from a chat, and opens again on that model.

### P145 iOS: Command and a number open the four places (2027-01-02)

Android has the same with Control in P144.

- The number keys follow the order of the bar: 1 Agents, 2 Projects, 3 Automations, 4 Workspaces. The
  numbers are fixed: where a deployment has no automations, 3 does nothing and 4 stays Workspaces.
  Settings has only the comma.
- **A number does what a tap on the place does.** In wide windows it also shows the list where the
  panel or a preview at full size has its place. On the phone it also works on a page without the bar,
  where the number of the open place leaves that page as it is, and it closes Settings.
- **Under a sheet or a dialog** the numbers and the comma do nothing, and the numbers also do nothing
  under the account panel. Before, the comma closed a project's form and lost what was typed.
- **Compaction in Settings** now keeps thresholds that are not saved like the personal instructions
  (P143). An API key that is not saved is not kept.

### P146 The Projects column opens into the chats of a project (2027-01-02)

Asked for by the product owner, for the wide layout of both apps. Phones and narrow windows, such as
the open Duo held upright on iOS, keep the list and the page of a project as they are.

- **Below its row** a project shows all its chats, and the open one is selected (product owner,
  2027-01-02). They have the order, the filter and the menu of its page: the pinned ones first. The rows
  are those of Agents, without the name of the project, and their titles line up with the project's.
  They have no swipes, as on the page. The pin of a project stays, also when its name is cut.
- **The next page** of a project loads when the end of its loaded chats comes into view, for each open
  project by itself, with the sign of the project's page. After a failed page the loaded chats stay, as
  on that page.
- **Subagents** open below their chat with its chevron, as in Agents. The list does not open them
  by itself.
- **A project opens** with a tap on its row, which also shows its page, with its chevron, or by itself
  when its page or one of its chats opens on the right, from any list. A tap never closes it. Closed
  by hand, it stays closed until another page or chat of it opens. What is open lasts as long as the
  app runs, for each window, and is not saved on the device.
- **The fill** is on what is open: the page's project, or the chat. An open subagent without a
  row gives the fill to its chat, and a chat without a row gives it to its project. A workspace or an
  automation that lies over a chat or a project changes nothing.
- **The column scrolls to the open chat** when the column appears and when the chat opens from
  somewhere else, but only if its row is not fully in view. Then the row stands about a third from the
  top. It does not scroll after a tap in the column, after a refresh, or once the user scrolled or
  closed the project.
- **A chat that is not loaded yet** is looked for in the further pages, one after the other and at most
  five for one open chat. Until it is found the project has the fill. A page that fails ends the search,
  and so does another page or chat, closing the project or leaving the column.
- **A tap on a chat** replaces the page on the right, and the list stays. When the Duo closes, Back leads
  to the projects.
- **Control-Tab** goes through the loaded chats that the column shows, with the open subagents, over
  all open projects and around the end. With the list hidden it does nothing in Projects.
- Only open projects load their chats, while the list is on screen. Until then, and after a failure, the
  rows have the placeholders and texts of the lists.
- The state of a project is "Expanded" or "Collapsed" for screen readers, with the action "Show chats" or
  "Hide chats". On iOS its chevron turns unless Reduce Motion is on. On Android it changes at once, as
  the one of a chat with subagents does there.
