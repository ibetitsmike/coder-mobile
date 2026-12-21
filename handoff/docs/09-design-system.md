# 09. Design system

The look is two layers:

1. **System layer (iOS).** Shapes, materials, controls, motion and layout
   metrics come from the system. Use the native component and do not restyle
   it beyond tint.
2. **Brand layer (Coder).** Color, type, the logo, the monospaced label style
   and the status vocabulary come from the Coder Brand Design System.

The design files in `design/` were drawn in HTML. They are a picture of the
intended result, not a stylesheet to port. Where a pixel value in the HTML
differs from what the native component does by default, the native default
wins. `design/kit/ios.css` exists to draw that picture and documents which
native component each class stands for (table below).

Machine-readable values: `design/tokens.json`.

## Color

The app is dark only in version 1. The palette is the brand palette; semantic
roles are defined here for the app.

| Role | Value | Brand token | Use |
|---|---|---|---|
| `background` | `rgb(9, 11, 11)` | `--coder-ink` | Screen background |
| `surface` | white at 5% over background | none | Grouped list rows, cards |
| `surfaceRaised` | white at 9% over background | none | Segmented track, tiles, search field |
| `sheet` | `#17191A` | none | Sheet and panel background |
| `separator` | white at 11% | `--color-border` family | Row separators, card borders |
| `textPrimary` | `#FFFFFF` | `--coder-white` | Titles, body |
| `textSecondary` | white at 74% | `--color-text-muted` | Secondary body |
| `textTertiary` | white at 58% | none | Metadata, placeholders, inactive icons |
| `accent` | `rgb(117, 17, 226)` | `--coder-purple-600` | Filled accent buttons |
| `accentBright` | `rgb(151, 71, 255)` | `--coder-purple-500` | Switch on-state |
| `accentText` | `rgb(188, 124, 255)` | `--coder-purple-400` | App tint: links, selected tab, selection checkmarks, the question card outline, merged pull requests |
| `positive` | `rgb(102, 255, 171)` | `--coder-green` | Working, running, additions, success |
| `warning` | `rgb(255, 128, 103)` | `--coder-coral` | Errors, failures, deletions, destructive |
| `info` | `rgb(72, 147, 252)` | `--coder-blue` | Starting, unread dot |
| `infoText` | `rgb(184, 215, 245)` | `--coder-blue-light` | Informational text, diff hunk headers, "Outdated" |

Rules:

- The app tint (`accentText`) is the only place purple is used for chrome.
- Status is never carried by color alone. Every status has an icon or label.
- Additions and deletions carry `+` and `-` signs as well as color.
- Text contrast is at least 4.5:1. `textTertiary` is the lightest text color
  allowed on `background`; do not go lower.
- Primary call to action is white with ink text (system prominent button with
  a white tint). The purple filled button is reserved for answering an agent
  ("Submit", "Add to Message").

A light appearance is not designed. If it is added later it needs its own
pass: the brand light surfaces are `--coder-white`, `--coder-gray-50` and
`--coder-gray-100`, and the accent for text on light is `--coder-purple-600`.

## Typography

| Family | Role | Licence note |
|---|---|---|
| Lay Grotesk (500) | Display: large titles, onboarding headlines, screen headings | Licensed brand font. App embedding rights must be confirmed before shipping (document 12). |
| Geist (400, 500, 600) | All UI text | SIL Open Font License |
| FT System Mono (400, 500) | Uppercase section labels, metadata, counters | Licensed brand font, same note |
| Geist Mono (400, 500) | Code, file paths, branch names, terminal, diff | SIL Open Font License |

Every text style maps to a Dynamic Type text style so it scales. Use
`Font.custom(_:size:relativeTo:)`.

| Style | Family | Size / weight at default | Relative to | Use |
|---|---|---|---|---|
| `display` | Lay Grotesk | 40 / medium | `.largeTitle` | Welcome headline |
| `title` | Lay Grotesk | 32 / medium | `.largeTitle` | Large navigation titles, onboarding step titles |
| `heading` | Lay Grotesk | 22 to 28 / medium | `.title2` | Detail headers (workspace name, project name) |
| `rowTitle` | Geist | 16 / medium | `.body` | List row titles |
| `body` | Geist | 16 / regular | `.body` | Messages, paragraphs |
| `callout` | Geist | 14 / regular | `.subheadline` | Secondary paragraphs |
| `caption` | Geist | 13 / regular | `.footnote` | Row subtitles, footers |
| `label` | FT System Mono | 12 / medium, uppercase, +0.05em | `.caption` | Section headers |
| `meta` | FT System Mono | 12 / regular | `.caption` | Metadata lines, counters |
| `code` | Geist Mono | 13 / regular | `.footnote` | Inline code, paths, tool commands |
| `codeBlock` | Geist Mono | 12.5 / regular, 1.6 line height | `.caption` | Tool output, terminal, diff |

Section labels are the one deliberate departure from the system look: grouped
list headers use the `label` style (monospaced, uppercase) instead of the
system header style. This is the brand's voice and costs nothing in behaviour:
they are still plain `Section` headers.

Open decision recorded in document 12: whether UI text should be SF Pro
instead of Geist. The design uses Geist. Switching is a one-line change in
`DesignKit` if the type styles above are used everywhere.

## Spacing, shape, material

| Token | Value | Notes |
|---|---|---|
| Spacing scale | 4, 8, 12, 16, 20, 24, 32, 40 | Brand `--space-*` |
| Screen margin | 16 (lists), 24 (onboarding) | Use the system list margins where a `List` is used |
| Minimum touch target | 44 by 44 | |
| Grouped list corner radius | System | Drawn as 24 in the HTML |
| Buttons | System capsule | |
| Tool cards, text field, terminal block | 16 | Custom content, continuous corners |
| Letter tiles | 8 (36 pt tile), 6 (24 pt tile) | |
| Materials | System Liquid Glass for bars, bar buttons, menus, the composer and sheets | Never emulate glass with a translucent fill |

Motion: system defaults only. No custom springs. Respect Reduce Motion (the
working spinner becomes a static ring).

## Design class to native component map

`design/kit/ios.css` class names appear in every design file. This is what
each one must become.

| Design class | Native component |
|---|---|
| `k-tabbar`, `k-tab` | `TabView` and `Tab`. Compact width: bottom bar. Regular width: `.tabViewStyle(.sidebarAdaptable)` so the bar floats at the top. |
| `k-fab` (beside the tab bar) | The tab bar's detached accessory button (search-role tab slot or bottom accessory), system glass, labelled "New chat" |
| `k-topbar` | The same `TabView` on regular width plus toolbar items |
| `k-nav`, `k-iconbtn`, `k-textbtn` | `NavigationStack` toolbar with `ToolbarItem`s; system glass button style |
| `k-title` | Large navigation title (`.navigationBarTitleDisplayMode(.large)`) with the `title` font |
| `k-nav-title` + `k-nav-sub` | Principal toolbar item with title and subtitle |
| `k-search` | `.searchable` |
| `k-chips` > `k-chip`, `k-seg` | `Picker` with `.segmented` style |
| `k-chip` outside `k-chips` (terminal tabs) | Horizontal `ScrollView` of bordered capsule buttons |
| `k-group`, `k-row` | `List` with `.insetGrouped` style, `Section`, rows as `NavigationLink`, `Button`, `Toggle`, `LabeledContent` |
| `k-label` | `Section` header in the `label` text style |
| `k-row-val` with up and down chevrons | `Picker` with `.menu` style |
| `k-toggle` | `Toggle` |
| `k-radio.is-on` | Selection checkmark in a `List` row (single or multiple selection) |
| `k-btn` | `Button` with `.borderedProminent` (white tint); `.sec` is `.bordered`; `.acc` is prominent with the accent tint; `.danger` uses `role: .destructive` |
| `k-field` | `TextField` in a rounded container with a focus ring in `accentText` |
| `k-sheet`, `k-grab`, `k-scrim` | `.sheet` with `presentationDetents` and the system drag indicator |
| `k-menu`, `k-menu-item`, `k-menu-sep` | `.contextMenu` with preview (long press) or `Menu` (toolbar button); separators are `Divider` or `Section`s inside the menu |
| Swipe tiles drawn at the row's trailing edge | `.swipeActions` |
| `k-composer` | Custom view in a `safeAreaInset(edge: .bottom)` with system glass background |
| `k-send` | Circular prominent button, 44 pt |
| `k-pill` | Bordered capsule `Button` or `Menu` label |
| `k-bubble` | Custom: user message bubble |
| `k-tool`, `k-tool-head`, `k-tool-body` | Custom: `DisclosureGroup`-like tool card |
| `k-diff`, `k-dl` | `DiffKit` view |
| `k-term` | `TerminalKit` view |
| `k-badge` | Custom capsule label (status badge) |
| `k-dot`, `k-spin`, `k-unread` | `DesignKit` status glyphs; the spinner is `ProgressView` tinted `positive` or `info` |
| `k-letter`, `k-tile`, `k-avatar` | Custom small views in `DesignKit` |
| `k-bar` | `ProgressView(value:)` with linear style |

Anything in the right column that says "custom" is content, not chrome, and is
the complete list of custom views the design calls for.

## Icons

Use SF Symbols. The design files use Lucide-style line icons as stand-ins.
Verify each name in the SF Symbols app for the minimum OS.

| Meaning | SF Symbol |
|---|---|
| Agents tab | `bubble.left` |
| Workspaces tab | `display` |
| Settings tab | `slider.horizontal.3` |
| New chat | `square.and.pencil` |
| Search | `magnifyingglass` |
| Filter | `line.3.horizontal.decrease` |
| Open right panel | `sidebar.right` |
| Show or hide list (opened Duo) | `sidebar.left` |
| More actions | `ellipsis` |
| Pull request | `arrow.triangle.pull` |
| Branch | `arrow.triangle.branch` |
| Commit | `smallcircle.filled.circle` or a custom symbol |
| Working | `ProgressView` |
| Idle | `checkmark` |
| Paused, interrupting, requires action (web uses a pause glyph) | `pause` |
| Error, failed | `exclamationmark.triangle` |
| Pin | `pin` |
| Rename, edit | `pencil` |
| Move to project, project | `folder` |
| Share | `square.and.arrow.up` |
| Open in browser | `arrow.up.right.square` |
| Archive | `archivebox` |
| Delete | `trash` |
| Mark unread | `circle.fill` (small) |
| Terminal | `apple.terminal` or `terminal` |
| File | `doc` |
| File edit | `pencil.line` |
| Plan, instructions | `doc.text` |
| Skills | `sparkle` |
| MCP connections | `point.3.connected.trianglepath.dotted` |
| Compaction | `arrow.down.right.and.arrow.up.left` |
| Secrets | `key` |
| Templates | `square.grid.2x2` |
| Access, members | `person.2` |
| Attach | `paperclip` |
| Voice input | `mic` |
| Send | `arrow.up` |
| Stop | `stop.fill` |
| Start | `play.fill` |
| Restart, retry, refresh | `arrow.clockwise` |
| Update | `arrow.up.to.line` |
| Download logs | `arrow.down.to.line` |
| Favorite | `star` |
| Schedule | `clock` |
| Port, browser, deployment URL | `globe` |
| Editor | `chevron.left.forwardslash.chevron.right` |
| Lock, private | `lock` |
| VPN hint | `shield` |
| Notifications | `bell` |
| Face ID | `faceid` |
| QR scan | `qrcode.viewfinder` |
| Keyboard | `keyboard` |

## Status vocabulary

Statuses are product language shared with the web. Labels are exact.

### Chat status

The value set and labels come from the web's status config (document 06 has
the citations). The visual treatment below is the iOS design.

| `ChatStatus` | Label | Glyph | Color |
|---|---|---|---|
| `running` | Working | spinner | `positive` |
| `waiting` | Idle | checkmark | `textTertiary` |
| `paused` | Paused | pause | `warning` |
| `interrupting` | Interrupting | pause | `warning` |
| `requires_action` | Requires action | pause | `warning` |
| `error` | Error | triangle | `warning` |
| unknown value | treated as `waiting`, as the web does | checkmark | `textTertiary` |

The label is the glyph's accessibility label.

The status glyph is always the row's leading glyph. A chat's pull request
state is a second, smaller icon at the start of the subtitle line, with the
accessible names "Pull request open", "Draft pull request", "Pull request
merged", "Pull request closed", or "{n} pull requests" for several. Document
06 section 3.2 gives the precedence. Use `positive` for open, `accentText` for
merged, `warning` for closed and `textTertiary` for draft and for the count.

`requires_action` is not what a question from the agent produces (document 10,
screen 11). The `k-dot wait` purple dot in the design kit is used only as an
illustration on the notification opt-in screen.

### Workspace status

| Status | Badge | Glyph | Color |
|---|---|---|---|
| Running | Running | dot | `positive` |
| Starting, Stopping, Deleting, Canceling, Pending | the label | spinner | `info` |
| Stopped, Canceled, Deleted | the label | none | neutral |
| Failed | Failed | triangle | `warning` |
| Unhealthy (derived) | Running | triangle | `warning` |
| Outdated (derived) | secondary text "Outdated" | none | `infoText` |
| Dormant (derived) | secondary text | none | `textTertiary` |

Document 08 has the full status list and how the derived badges are computed.

## Accessibility requirements

- Every icon-only button has an accessibility label (the design files carry
  them as `aria-label`; reuse the wording).
- Status glyphs expose the status label to VoiceOver.
- Diff lines read as "added", "removed" or "unchanged", then the line number,
  then the content.
- All text scales with Dynamic Type. Rows grow; nothing truncates a status.
  At accessibility sizes, trailing metadata wraps under the title.
- The composer, the question card and the diff comment editor are reachable
  and operable with Full Keyboard Access.
- Reduce Motion and Reduce Transparency are honoured by using system
  materials and system transitions.
