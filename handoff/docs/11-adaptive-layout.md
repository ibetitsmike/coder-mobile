# 11. Adaptive layout: iPhone and iPhone Duo

The app has two layouts, chosen by available width, not by device:

| Layout | When | Structure |
|---|---|---|
| Compact | Horizontal size class compact: iPhone, Duo closed, narrow multitasking windows | One column, bottom tab bar, right panel as a sheet |
| Regular | Horizontal size class regular and window width of at least 700 pt: Duo opened, later iPad | Two panes, tab bar at the top, right panel as a real sidebar |

Never branch on device model. The Duo's sizes below are assumptions and will
be wrong in detail; a layout keyed to size class and width will still work.

## Assumed sizes

| Form factor | Points | Source |
|---|---|---|
| iPhone | 390 by 844 | Reference size for all compact designs |
| Duo closed | 474 by 696 | Assumption: a shorter, wider cover display |
| Duo opened | 904 by 640 | Assumption: a near 4:3 inner display, wider than tall |

If the real device reports different numbers, nothing in this document
changes except the screenshots.

## Compact layout

Designs: rows "Onboarding", "Coder Agents", "Workspaces", and "iPhone Duo,
closed".

- `TabView` with a bottom system tab bar: Agents, Workspaces, Settings. On the
  Agents tab the bar's detached trailing button is New chat.
- Each tab is a `NavigationStack`. Pushed screens hide the tab bar.
- The conversation's right panel is a sheet with detents (large by default,
  medium available). The conversation stays visible and dimmed above it. The
  panel's tab strip (Summary, Git, Terminal, and the Add panel button) is a
  segmented picker at the top of the sheet.
- Opening a file from the Git tab pushes the full-screen diff viewer inside
  the sheet's own navigation stack on iPhone. On return, pending line comments
  are shown above the composer.
- Filters are a sheet containing a `Form`.

### Duo closed versus iPhone

Same layout, two metric adjustments because the cover display is shorter and
wider:

| Element | iPhone | Duo closed |
|---|---|---|
| Navigation title | Large title that collapses on scroll | Starts collapsed (inline) to save height |
| List rows | Title and subtitle stacked, trailing column with time over diff stat | Same, but trailing items sit on one line beside the title because there is width for it |
| Composer | Two rows: text, then controls | One row: add, text, model, context, send |
| Workspace rows | Status badge trailing, actions by swipe and context menu | Status badge plus an inline primary action button (stop, start, cancel, retry) |

Implement these with `ViewThatFits` and by reading the vertical size class and
available height, so the same code yields both results.

## Regular layout (Duo opened)

Designs: row "iPhone Duo, opened".

- The same `TabView`, in the sidebar adaptable style, so the system bar floats
  at the top centre. Toolbar buttons sit either side: a list toggle on the
  left, search and the tab's primary action on the right.
- Each tab is a two-column `NavigationSplitView`.

| Tab | Leading pane | Detail pane |
|---|---|---|
| Agents | Chat list (about 340 pt) | Conversation |
| Agents, a project selected | Project list (about 300 pt) | Project page with Chats and Setup side by side |
| Workspaces | Workspace list (about 350 pt) | Workspace detail |
| Settings | Settings sections | The selected section's form |

### The right panel on the opened Duo

The rule is **two panes at most**.

- Opening the right panel collapses the chat list and shows the panel as a
  trailing sidebar: conversation (about 428 pt) on the left, panel on the
  right. The panel button in the conversation header shows as selected.
- Closing the panel restores the chat list.
- The list toggle in the top bar brings the list back; doing so closes the
  panel. A badge beside the toggle shows how many chats are unread while the
  list is hidden, so the user does not miss them.
- In the Git tab the diff renders inline in the panel (no push), and a pending
  line comment appears as a chip in the composer of the conversation beside
  it. This is the layout the web product has, and the reason the opened Duo is
  the best form factor for reviewing.
- The panel's width is user adjustable by drag within 360 to 520 pt and is
  remembered (see the web's persisted panel size in document 07).

### Onboarding on the opened Duo

Two panes: brand and value statement on the left, the current step on the
right. Steps 1 and 2 (URL entry and capability check) merge into one right
pane: the checks appear under the field once the URL validates.

## Fold and unfold transitions

- State is owned above the layout. Folding while a conversation is open keeps
  the conversation on screen in the compact stack; the back button leads to
  the list. Unfolding shows the list and the same conversation side by side.
- If the right panel is open when the device folds, it becomes the sheet at
  the large detent on the same tab and scroll position. Unfolding turns it
  back into the sidebar.
- A diff that was pushed full screen in compact becomes the inline diff in the
  sidebar, with the same file and scroll position.
- Text being typed in the composer, a pending question answer and pending line
  comments survive the transition.
- Streams are not restarted by a layout change.

## Keyboard and pointer

An opened Duo will often have a hardware keyboard. Support the web's shortcuts
that make sense (document 07, section 10) through `.keyboardShortcut`, show
them in the system shortcut overlay, and honour the "send with Return"
setting described in document 10.

## What to test on every screen

1. iPhone at default and at the largest accessibility text size.
2. Duo closed.
3. Duo opened, with the right panel closed and open.
4. Fold and unfold while: a stream is active, the composer has text, a sheet
   is presented, a context menu is open.
5. Split View style narrow windows if the device supports them.
