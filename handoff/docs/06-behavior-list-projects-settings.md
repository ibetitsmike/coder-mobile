# 06. Behaviour outside the open conversation: chat list, actions, sharing, projects, new chat, settings

Source of truth: `coder/coder` at commit `5f61a045ab6c50b93603b520fea62f2911ac232a`. Everything here was read from the web frontend source. Nothing was run.

Scope: what the web UI does around the conversation. The raw endpoint contract and the open conversation page (`AgentChatPage`) are documented elsewhere. Endpoints are named as `METHOD /path` only.

Conventions used in this file:

- Path prefixes in citations: `AP/` means `site/src/pages/AgentsPage/`, `Q/` means `site/src/api/queries/`, and `api.ts` means `site/src/api/api.ts`. All other paths are relative to the repository root.
- A bare file name in a citation (for example `ChatsPanel.tsx:233`) repeats the full path given for that file earlier in this document. Every bare name used here is unique among the cited files. A citation written as `:123` refers to the single source file named at the top of that subsection.
- "INFERRED:" marks a conclusion that is not stated literally in the code.
- "NOT FOUND:" marks something that was looked for and is not in the web UI at this commit.
- Quoted strings are the final text the user sees. Some are assembled in code from a template and a noun (for example a template that ends in " created." joined to "Personal skill"); they are quoted here in assembled form, with `{placeholders}` for runtime values.
- "Toast" means the transient message the web shows through `toast.success`, `toast.error`, `toast.warning` or `toast.info`.
- The web layout has one breakpoint that matters for a phone: Tailwind `sm` (640 px). "Mobile" below means narrower than `sm`. A native iOS phone client should follow the mobile rules.

## 1. Entry and gating

### 1.1 What shows the Agents entry

- The desktop navbar shows an "Agents" link to `/agents` only when the site-wide permission `createChat` is true (`site/src/modules/dashboard/Navbar/Navbar.tsx:65`, `site/src/modules/dashboard/Navbar/NavbarView.tsx:182-191`).
- `createChat` is the authorization check `{object: {resource_type: "chat", any_org: true, owner_id: "me"}, action: "create"}` (`site/permissions.json:162-165`). The server test states an organization member gets `true` and a user with no organization membership gets `false` (`site/site_test.go:274`, `site/site_test.go:296`).
- The mobile navbar menu shows the "Agents" link unconditionally (`site/src/modules/dashboard/Navbar/MobileMenu.tsx:85-87`).
- NOT FOUND: an experiment that gates the Agents entry or the `/agents` routes. The only experiment checks under `AP/` are `chat-virtual-desktop` (`AP/AgentChatPage/AgentChatPage.tsx:209`) and `enable-ai-workspace-debug` (`AP/AgentCreatePage/AgentCreatePage.tsx:190`). Searched with `grep experiments.includes` across `site/src/pages/AgentsPage`.
- The `/agents` routes sit under `RequireAuth` but outside `DashboardLayout`, so they render without the dashboard navbar and without any permission guard on the route itself (`site/src/router.tsx:590-591`, `site/src/router.tsx:864-871`). `RequireAuth` redirects a signed-out user to login and signs the user out on any 401 response (`site/src/contexts/auth/RequireAuth.tsx:41-46`, `site/src/contexts/auth/RequireAuth.tsx:63-72`).
- The Agents sidebar has its own section switcher (button "Agents") with the items "Workspaces", "Templates", "Agents" (`AP/components/ChatsSidebar/chats/SectionSwitcher.tsx:12-16`, `AP/components/ChatsSidebar/chats/SectionSwitcher.tsx:34`).

### 1.2 What happens without the permission

The page still loads and the sidebar still queries the chat list. Only the composer changes:

- The form computes `denial = "product"` when `createChat` is false or when the user has no organization in which they may create chats (`AP/components/AgentCreateForm.tsx:255-257`).
- With a denial the composer is disabled and read-only (`AP/components/AgentCreateForm.tsx:627`, `AP/components/AgentCreateForm.tsx:1047-1059`), the model selector placeholder is "Select model" (`AP/components/AgentCreateForm.tsx:630-631`), and an info alert replaces any create error (`AP/components/AgentCreateForm.tsx:940-951`).
- Alert copy: title "Permission required"; body "You don't have permission to use Coder Agents. Your existing chats are kept and reappear when your access is restored. Contact your Coder administrator, then refresh this page." followed by a link "View docs"; action button "Refresh", which reloads the page (`AP/components/ChatAccessDeniedAlert.tsx:11`, `AP/components/ChatAccessDeniedAlert.tsx:20-31`).
- On a project page, when the user cannot create chats in the project's organization, the body is "You don't have permission to create chats in the {organization display name or name} organization, which this project belongs to. Ask your Coder administrator for access, then refresh this page." (`AP/components/AgentCreateForm.tsx:280-287`, `AP/components/AgentCreateForm.tsx:258-260`).

### 1.3 Default landing route and route map

`/agents` is the landing route. Its index element is the new chat page (`site/src/router.tsx:871`). The browser tab title is "Agents" (`AP/AgentsPageLayout.tsx:526`).

| Route | Renders | Citation |
|---|---|---|
| `/agents` | Layout (sidebar plus outlet). Index: new chat page (`AgentCreatePage`). | `site/src/router.tsx:864-871` |
| `/agents/projects/:projectId` | Same `AgentCreatePage`, in project mode: project page with composer, chats and details. | `site/src/router.tsx:934`, `AP/AgentCreatePage/AgentCreatePage.tsx:503-504` |
| `/agents/:agentId` | Open conversation (`AgentChatPage`). Out of scope here. | `site/src/router.tsx:935-942` |
| `/agents/settings` and `/agents/settings/general` | Settings, General section. | `site/src/router.tsx:872-874` |
| `/agents/settings/user-agents` | Settings, "Agents" section (personal model overrides). | `site/src/router.tsx:887-890` |
| `/agents/settings/skills` | Settings, Skills. | `site/src/router.tsx:891` |
| `/agents/settings/mcp-connections` | Settings, MCP connections. | `site/src/router.tsx:892-895` |
| `/agents/settings/compaction` | Settings, Compaction. | `site/src/router.tsx:875-878` |
| `/agents/settings/api-keys` | Settings, Secrets (API keys). | `site/src/router.tsx:916` |
| `/agents/settings/personal-skills` | Redirect to `/agents/settings/skills`. | `site/src/router.tsx:896-899` |
| `/agents/settings/instructions`, `lifecycle`, `admin`, `agents`, `coder-agents`, `experiments`, `providers`, `models`, `mcp-servers`, `templates` | Legacy redirects into `/ai/settings/...` (admin area, see 9.8). | `site/src/router.tsx:879-886`, `site/src/router.tsx:900-915`, `site/src/router.tsx:917-932` |
| `/agents/:agentId/desktop` | Desktop pop-out page. Out of scope. | `site/src/router.tsx:944-955` |
| `/agents/:agentId/embed` | Embedded conversation. Out of scope. | `site/src/router.tsx:958-959` |

Query string rule: sidebar filters live in the URL query string and every in-app link under `/agents` forwards `location.search`, so filters survive navigation (`AP/components/ChatsSidebar/tree/ChatTreeNode.tsx:308-311`, `AP/AgentsPageLayout.tsx:294`, `AP/components/ProjectPage/ProjectChatRow.tsx:165-169`).

### 1.4 Layout on mobile

- With a conversation open, the sidebar is hidden and only the conversation shows (`AP/AgentsPageLayout.tsx:530-531`). The conversation top bar has a "Back" arrow to `/agents` (`AP/components/ChatTopBar.tsx:227-241`).
- On `/agents` and on a project page, three things stack in one column: the page header first, the chat list in the middle, and the composer (or project page) last (`AP/AgentsPageLayout.tsx:534`, `AP/AgentsPageLayout.tsx:575-578`, `AP/components/AgentPageHeader.tsx:121`, `AP/components/AgentCreateFormFrame.tsx:8`).
- The sidebar's own header row (logo, section switcher, settings gear, collapse) and its "New chat" and "Search" rows are desktop only (`AP/components/ChatsSidebar/chats/ChatsPanel.tsx:494-497`). On mobile a "Search chats" icon button appears in the Chats heading row instead (`AP/components/ChatsSidebar/chats/ChatsPanel.tsx:455-465`).
- The account footer with the usage indicator is desktop only (`AP/components/ChatsSidebar/chats/UserSidebarFooter.tsx:17`).
- The mobile page header shows the product logo (link to `/workspaces`) and a "More options" menu with "Settings", "Turn sound off" or "Turn sound on", and, when web push is available, "Turn notifications off" or "Turn notifications on" (`AP/components/AgentPageHeader.tsx:140-144`, `AP/components/AgentPageHeader.tsx:164-223`).
- Settings on mobile: `/agents/settings` shows only the settings navigation list; a section route shows only the section content with a back arrow labelled "Settings" to `/agents/settings` (`AP/AgentsPageLayout.tsx:489-492`, `AP/AgentsPageLayout.tsx:532-533`, `AP/AgentsPageLayout.tsx:574`, `AP/AgentSettingsPage/AgentSettingsLayout.tsx:7-11`).

### 1.5 Global shortcuts (desktop only, listed for completeness)

Cmd or Ctrl plus N starts a new chat, plus K toggles the search dialog, plus comma opens settings (`AP/hooks/useAgentsPageKeybindings.ts:22-43`). "New chat" clears the saved draft only when the user is already on plain `/agents` with no prompt deep link; coming back from a conversation keeps the draft (`AP/AgentsPageLayout.tsx:280-295`).

## 2. Chat list data

### 2.1 The query

- The sidebar list is an infinite query built by `infiniteChats(getSidebarChatListInput(sidebarFilters))` (`AP/AgentsPageLayout.tsx:190-192`).
- Request: `GET /api/v2/chats` with `limit=50`, `offset`, and `q` (`Q/chats.ts:1234`, `Q/chats.ts:1331-1352`, `api.ts:3295-3310`). `project_id` is not sent for the sidebar list (`Q/chats.ts:1371-1374`).
- Paging is offset based. First page offset 0, then `offset = (pageNumber - 1) * 50`. There is a next page only while the last page returned exactly 50 rows (`Q/chats.ts:1336-1347`).
- Infinite scroll: a sentinel element at the end of the list calls `fetchNextPage` when it scrolls into view, and shows a spinner while fetching. It is rendered only while `hasNextPage` or a next page is in flight (`AP/components/ChatsSidebar/chats/ChatsPanel.tsx:784-789`, `AP/components/ChatsSidebar/chats/LoadMoreSentinel.tsx:13-35`).
- The query refetches on window focus and retries failed requests 3 times (`Q/chats.ts:1366-1367`).
- The `q` string is space separated `key:value` terms (`Q/chats.ts:1297-1321`):
  - `archived:true` or `archived:false`, always present.
  - `pr_status:a,b` when any PR status filter is selected.
  - `has_unread:true` when the Unread filter is on.
  - `status:a,b` when some but not all chat statuses are selected. `running` is expanded to `running,interrupting`.
  - `source:a,b` when sources is not empty. The default is `source:created_by_me`.
- So the default request is `GET /api/v2/chats?limit=50&offset=0&q=archived:false source:created_by_me` (`AP/utils/agentSidebarFilters.ts:40-47`, `AP/utils/agentSidebarFilters.ts:101-112`, `Q/chats.ts:1287-1293`).
- The list contains root chats only. Sub-agent chats arrive embedded in each root's `children` array (`AP/components/ChatsSidebar/tree/chatTree.ts:20-21`, `site/src/api/typesGenerated.ts:2243-2250`).

### 2.2 Sort order

- The client does not sort the main list. Rows render in the order the pages arrived (`AP/AgentsPageLayout.tsx:245`, `AP/components/ChatsSidebar/chats/ChatsPanel.tsx:209-215`).
- The server orders by: pinned before unpinned, then `pin_order` ascending, then `updated_at` descending, then `id` descending (`coderd/database/queries/chats.sql:839-847`).
- Client-side exceptions:
  - The Pinned section is sorted by `pin_order` ascending (`AP/utils/pinnedChats.ts:13-15`).
  - A project folder's rows are sorted by `updated_at` descending, then `id` descending (`AP/components/ChatsSidebar/chats/projectGrouping.ts:81-85`).
  - A chat that the watch stream reports as newly created is prepended to the first page (`Q/chats.ts:240-252`).
- Watch events patch rows in place and do not move them. A fresh order arrives with the next refetch (see 2.3).

### 2.3 The watch stream

Connection:

- One WebSocket to `/api/v2/chats/watch`, opened while the Agents layout is mounted, wrapped in a reconnecting helper (`api.ts:88-98`, `AP/AgentsPageLayout.tsx:329-332`, `AP/AgentsPageLayout.tsx:478-479`).
- On every open (first connect and each reconnect) the UI invalidates the chat lists, the chats-by-workspace map and all search results. If a conversation is open it also invalidates that chat and its diff contents (`AP/AgentsPageLayout.tsx:465-477`).
- A message that fails to parse is logged and skipped (`AP/AgentsPageLayout.tsx:335-338`).

Each message carries `kind`, `chat` and, for diff events, `changed_diff_status` (`AP/AgentsPageLayout.tsx:339-340`, `AP/AgentsPageLayout.tsx:413-417`). The ten kinds are `action_required`, `chat_summary_change`, `context_dirty`, `created`, `deleted`, `diff_status_change`, `project_change`, `status_change`, `summary_change`, `title_change` (`site/src/api/typesGenerated.ts:4252-4262`).

Handling, in order:

1. Completion chime. For a root chat `status_change`, compare the cached status with the new one and maybe play the chime (`AP/AgentsPageLayout.tsx:128-131`, `AP/AgentsPageLayout.tsx:342-353`). The chime plays only when the previous status was `running`, the new status is `waiting` or `paused`, the chat is not the one currently visible, and the chime preference is on (`AP/utils/chime.ts:120-148`, `AP/components/ChatConversation/chatStore.ts:82-84`).
2. `deleted` means archived. The server publishes one `deleted` event per family member and there is no hard delete event (`AP/AgentsPageLayout.tsx:355-363`). The UI sets `archived: true` and `pin_order: 0` on the cached chat, removes it from any cached list whose archived filter does not match, removes it from its parent's `children`, drops it from cached search results, then invalidates lists, chats-by-workspace and searches (`Q/chats.ts:477-486`, `Q/chats.ts:499-589`, `Q/chats.ts:598-613`). An open conversation is not closed; it flips to its archived state.
3. Before any other write, in-flight background refetches of the lists and of the already loaded chat are cancelled so stale responses cannot overwrite the event. Pagination fetches and first loads are never cancelled (`AP/AgentsPageLayout.tsx:373-382`, `Q/chats.ts:1022-1035`, `Q/chats.ts:1143-1148`, `Q/chats.ts:1158-1169`).
4. `created`:
   - Child chat (`parent_chat_id` set): prepended to the parent's `children` in every cached list. If the parent is not in a loaded page the child is dropped (`AP/AgentsPageLayout.tsx:384-393`, `Q/chats.ts:353-369`).
   - Root chat: prepended to the first page of every cached sidebar list whose archived filter matches the chat and whose status filter includes its status (`interrupting` counts as `running`), unless the chat is already present in any page (`AP/AgentsPageLayout.tsx:407-411`, `Q/chats.ts:210-253`). `created` is also sent when a chat is unarchived (`AP/AgentsPageLayout.tsx:408`, `Q/chats.ts:615-638`). Lists are then invalidated.
5. Every other kind is merged field by field (`Q/chats.ts:774-938`):

| Field | Changes on | Rule | Citation |
|---|---|---|---|
| `title`, `title_source`, `title_updated_at` | `title_change` only | Applied when the event's `title_updated_at` is newer than the cached one, or either is missing. | `Q/chats.ts:799-813` |
| `status` | `status_change` only | Applied when the event is not a title event and event `updated_at` is not older than cached `updated_at`. | `Q/chats.ts:786-796` |
| `updated_at`, `workspace_id`, `last_model_config_id` | any non-title event | Same freshness rule. | `Q/chats.ts:861-875`, `Q/chats.ts:891-893` |
| `build_id` | any non-title event | Same freshness rule and only when the event's `agent_id` equals the cached one. | `Q/chats.ts:867-870` |
| `has_unread` | `status_change` | Set to `true` when the event is fresh and the chat is not the open chat. Never set to `false` by an event. | `Q/chats.ts:887-890` |
| `last_turn_summary` | `summary_change` only | Taken from the event, no ordering. | `Q/chats.ts:881-883` |
| `summary` | `chat_summary_change` only | Taken from the event, no ordering. | `Q/chats.ts:884-886` |
| `diff_statuses`, `diff_status` | `diff_status_change` only | Rows are keyed by `(remote_origin, git_branch)`. The changed row replaces its key. A row with no ref fields, URL or PR data is a tombstone and removes the ref named in `changed_diff_status.ref`. | `Q/chats.ts:710-767`, `Q/chats.ts:815-847` |
| `context` | `context_dirty` only | Shallow merge into the cached context. | `Q/chats.ts:853-856` |
| `project_id` | `project_change` only | Taken from the event. | `Q/chats.ts:894-897` |
| `queued_for_capacity` | `status_change` | Forced to `false` when the new status is not `running`. | `Q/chats.ts:857-860` |

   The merge is applied to the chat in every cached list, to the chat inside any parent's `children`, and to the single-chat cache (`Q/chats.ts:944-977`).
6. Follow-up refetches after a merge:
   - Chat lists: for a root chat on `status_change` or `project_change`, and on `diff_status_change` only when a PR status filter is active (`AP/AgentsPageLayout.tsx:102-125`, `AP/AgentsPageLayout.tsx:418-426`). INFERRED: this refetch reloads every loaded page, which is how row order catches up after a status change.
   - Search results: on `title_change`, `status_change`, `diff_status_change`, `action_required` (`Q/chats.ts:1070-1079`, `AP/AgentsPageLayout.tsx:427-429`).
   - Chats-by-workspace: on `status_change`, `action_required` (`Q/chats.ts:1053-1059`).
   - Chat cost: on summary and title events, and on a `status_change` to a non-active status (`AP/AgentsPageLayout.tsx:135-152`).
   - `context_dirty`: the single chat is invalidated (`AP/AgentsPageLayout.tsx:440-448`).
   - `project_change`: the single chat is invalidated, and lists that have not finished their first load are restarted (`AP/AgentsPageLayout.tsx:449-460`).

Opening a chat clears its unread dot locally: whenever the route's chat id changes, the UI sets `has_unread: false` for that chat in the cached lists, then invalidates lists and searches. The code comment states the server marks a chat read on stream connect and disconnect (`AP/AgentsPageLayout.tsx:308-328`).

### 2.4 How sections are built

Inputs: the flat loaded list, the current user id, and the loaded projects.

1. "Owned" means `chat.owner_id === currentUserId` (`AP/components/ChatActionsMenuItems.tsx:114-117`).
2. Pinned = owned root chats with `pin_order > 0`, sorted by `pin_order` ascending. Another user's chat is never shown as pinned, whatever its `pin_order` (`AP/utils/pinnedChats.ts:4-15`, `AP/components/ChatsSidebar/chats/ChatsPanel.tsx:219`).
3. Shared with you = root chats the user does not own (`AP/components/ChatsSidebar/chats/ChatsPanel.tsx:220-222`). The default Source filter is "Created by me" only, sent as `source:created_by_me` (`AP/utils/agentSidebarFilters.ts:46`). INFERRED: with that default the server returns no chats owned by others, so this section stays empty until "Shared with me" is selected.
4. Unpinned owned chats are split by project (`AP/components/ChatsSidebar/chats/ChatsPanel.tsx:223-228`, `AP/components/ChatsSidebar/chats/projectGrouping.ts:17-42`):
   - A chat whose `project_id` matches a loaded project goes into that project's folder.
   - A chat with no `project_id` is "unfiled".
   - A chat with a `project_id` that is not in the loaded project list is unfiled once projects have loaded, and is withheld while projects are still loading so it does not jump.
5. Unfiled chats are grouped by date or by status (see 2.5).

Render order inside the scroll area (`AP/components/ChatsSidebar/chats/ChatsPanel.tsx:604-780`):

1. "Projects" section (only when the user belongs to at least one organization; `AP/components/ChatsSidebar/ChatsSidebar.tsx:108-111`). See section 7.
2. Heading "Chats", or "Archived chats" when the archive filter is "Archived" (`AP/components/ChatsSidebar/chats/ChatsPanel.tsx:441-442`), with the filter button on the right.
3. "Pinned" section, when not empty.
4. "Shared with you" section, when not empty.
5. Date or status sections, only the non-empty ones (`AP/components/ChatsSidebar/chats/ChatsPanel.tsx:430`).

Each section header reads "{label} ({count})" and is a toggle with the accessible name "Collapse {label} section" or "Expand {label} section" (`AP/components/ChatsSidebar/chats/ChatSectionHeader.tsx:24`, `AP/components/ChatsSidebar/chats/ChatSectionHeader.tsx:31`, `AP/components/ChatsSidebar/chats/ChatSectionHeader.tsx:36`).

States:

- Loading: a skeleton of 6 placeholder rows (`AP/components/ChatsSidebar/chats/ChatsPanel.tsx:647-667`).
- Load error: the error alert plus a "Retry" button that refetches (`AP/components/ChatsSidebar/chats/ChatsPanel.tsx:638-646`).
- Empty (no pinned, no shared, no sections, and not waiting on projects): a dashed box with "No chats match these filters" when result filters are applied, else "No archived chats" in the archived view, else "No chats yet". With filters applied the box also has a "Clear filters" link (`AP/components/ChatsSidebar/chats/ChatsPanel.tsx:434-447`, `AP/components/ChatsSidebar/chats/ChatsPanel.tsx:671-683`).

### 2.5 "Grouped by": Date or Status

Date (default). Buckets use the device's local time zone and `chat.updated_at` (`AP/utils/timeGroups.ts:17-30`, `AP/components/ChatsSidebar/chats/ChatsPanel.tsx:423-429`):

| Bucket label | Rule |
|---|---|
| "Today" | `updated_at >= local midnight today` |
| "Yesterday" | `updated_at >= local midnight yesterday` |
| "Past 7 days" | `updated_at >= local midnight 7 days ago` (rolling window, not the calendar week; `AP/utils/timeGroups.ts:5-7`) |
| "Older" | everything else |

Order is always Today, Yesterday, Past 7 days, Older (`AP/utils/timeGroups.ts:9-14`).

Status. One section per status, in this fixed order, labelled with the status label from section 3: `requires_action`, `error`, `running`, `interrupting`, `waiting`, `paused` (`Q/chats.ts:70-77`, `AP/components/ChatsSidebar/chats/ChatsPanel.tsx:414-422`).

Grouping only applies to unfiled owned chats. Pinned, Shared with you and project folders are not regrouped (`AP/components/ChatsSidebar/chats/ChatsPanel.tsx:420`, `AP/components/ChatsSidebar/chats/ChatsPanel.tsx:426`).

### 2.6 Sub-agent nesting

- Tree fields: a root chat's `children` array holds its sub-agent chats. A child has `parent_chat_id` (and `root_chat_id`). Depth is capped at 1: children never have children (`AP/components/ChatsSidebar/tree/chatTree.ts:35-45`, `site/src/api/typesGenerated.ts:2171-2172`, `site/src/api/typesGenerated.ts:2243-2250`).
- Defensive rule: a chat in the flat list whose `parent_chat_id` points at another chat in the list is nested under that parent even if it was not embedded (`AP/components/ChatsSidebar/tree/chatTree.ts:48-63`).
- Children render under their parent, indented 26 px per level, only when the parent is expanded (`AP/components/ChatsSidebar/tree/ChatTreeNode.tsx:53`, `AP/components/ChatsSidebar/tree/ChatTreeNode.tsx:267-269`, `AP/components/ChatsSidebar/tree/ChatTreeNode.tsx:415-429`).
- Default is collapsed (`AP/components/ChatsSidebar/tree/ChatTreeNode.tsx:209`).
- Ways to toggle: the leading status icon turns into a chevron button on pointer hover or keyboard focus (`AP/components/ChatsSidebar/tree/ChatTreeNode.tsx:289-304`), and the row menu has "Show subagents ({n})" or "Hide subagents" (`AP/components/ChatActionsMenuItems.tsx:373-380`). On a touch device only the menu item is reachable, because the chevron is gated on `@media(hover:hover)` or focus (`AP/components/ChatsSidebar/tree/ChatTreeNode.tsx:295-296`).
- Opening a chat auto-expands all its ancestors once, when the active chat id changes. A later manual collapse is kept (`AP/components/ChatsSidebar/chats/ChatsPanel.tsx:311-343`).
- Persistence: none. Sub-agent expansion is in-memory component state and resets when the layout remounts (`AP/components/ChatsSidebar/chats/ChatsPanel.tsx:192`).
- Children are removed from their parent's list when archived individually, and a child `deleted` event does the same (`Q/chats.ts:405-430`, `Q/chats.ts:509-511`).

### 2.7 Where list UI state lives

| State | Where | Value | Citation |
|---|---|---|---|
| Filters and group-by | URL query string (replaced in place, never pushed) | `archived=archived`, `group_by=chat_status`, `pr_status=a,b`, `chat_status=a,b`, `unread=true`, `source=a,b`. A parameter is omitted when it equals the default. | `AP/utils/agentSidebarFilters.ts:58-98`, `AP/utils/agentSidebarFilters.ts:152-161` |
| Section collapsed (Pinned, Shared with you, date or status sections) | In memory only | Map of section key to boolean | `AP/components/ChatsSidebar/chats/ChatsPanel.tsx:193-195`, `AP/components/ChatsSidebar/chats/ChatsPanel.tsx:388-393` |
| Sub-agent expansion | In memory only | Map of chat id to boolean | `AP/components/ChatsSidebar/chats/ChatsPanel.tsx:192` |
| Project folder open or closed | In memory only. A folder with no explicit toggle is open exactly when it is the active project (the open chat's project, or the viewed project page). | Map of project id to boolean | `AP/components/ChatsSidebar/chats/ChatsPanel.tsx:196-200`, `AP/components/ChatsSidebar/chats/ChatsPanel.tsx:345-383`, `AP/components/ChatsSidebar/chats/ChatsPanel.tsx:613-619` |
| "Projects" section collapsed | `localStorage` key `agents.sidebar.projects-collapsed.{userId}` | `"true"` when collapsed; the key is removed when expanded | `AP/utils/projectsSectionStorage.ts:2-4`, `AP/utils/projectsSectionStorage.ts:22-34` |
| Sidebar width (desktop) | `localStorage` key `agents.left-sidebar-width` | Integer pixels as a string, 240 to 660, default 320 | `AP/components/ChatsSidebar/sidebarWidth.ts:1-7`, `AP/components/ChatsSidebar/sidebarWidth.ts:36-66` |
| Sidebar collapsed (desktop) | In memory only | boolean | `AP/AgentsPageLayout.tsx:244` |

## 3. Row rendering rules

All rules are from `AP/components/ChatsSidebar/tree/ChatTreeNode.tsx` unless noted.

### 3.1 Row anatomy

Left to right: leading icon, then a two-line text block (title on line 1; PR icon, diff stats and subtitle on line 2), then a narrow right column (timestamp or unread dot or actions trigger on top, shared icon at the bottom). The whole text block is a link to `/agents/{chat.id}` that keeps the current query string (`ChatTreeNode.tsx:306-346`). The active chat's row has a left border and a stronger background (`ChatTreeNode.tsx:259`).

### 3.2 Leading icon: status versus PR state

There is no precedence contest. The leading icon always shows the chat status (`AP/components/ChatsSidebar/tree/statusConfig.ts:92-115`, `ChatTreeNode.tsx:278-287`). The PR state is a separate, second icon at the start of line 2 (`ChatTreeNode.tsx:331`, `AP/components/ChatDiffStats.tsx:51-64`).

Status table (`AP/components/ChatsSidebar/tree/statusConfig.ts:20-51`). An unknown status falls back to the `waiting` row (`AP/components/ChatsSidebar/tree/statusConfig.ts:53-55`).

| `ChatStatus` | Label | Icon (lucide name) | Colour token (CSS class) |
|---|---|---|---|
| `waiting` | "Idle" | `CheckIcon` | `text-content-secondary` |
| `running` | "Working" | `Loader2Icon`, spinning | `text-content-link` with `animate-spin` |
| `interrupting` | "Interrupting" | `PauseIcon` | `text-content-warning` |
| `requires_action` | "Requires action" | `PauseIcon` | `text-content-warning` |
| `error` | "Error" | `AlertTriangleIcon` | `text-content-destructive` |
| `paused` | "Paused" | `PauseIcon` | `text-content-warning` |

The label is the icon's accessible name (`ChatTreeNode.tsx:284-285`).

PR icon (line 2). Take `chat.diff_statuses` and keep only entries with a non-empty `pull_request_state` (`AP/components/ChatsSidebar/tree/statusConfig.ts:105-107`). Then (`AP/components/ChatsSidebar/tree/ChatNodePRIcon.tsx:15-49`):

- 0 entries: nothing.
- More than 1 entry: the count followed by a generic PR icon, in `text-content-secondary`, accessible name "{n} pull requests".
- Exactly 1 entry: one icon by this precedence (`AP/components/ChatsSidebar/tree/statusConfig.ts:57-90`):

| Condition, first match wins | Icon | Colour token | Accessible name |
|---|---|---|---|
| `pull_request_state === "merged"` | `GitMergeIcon` | `text-git-merged-bright` | "Pull request merged" |
| `pull_request_state === "closed"` | `GitPullRequestClosedIcon` | `text-git-deleted-bright` | "Pull request closed" |
| `pull_request_draft` is true | `GitPullRequestDraftIcon` | `text-content-secondary` | "Draft pull request" |
| otherwise | `GitPullRequestArrowIcon` | `text-git-added-bright` | "Pull request open" |

### 3.3 Diff stat

Shown only when there is exactly one PR entry (same filtered list as above), that entry has a `url`, and at least one of `additions`, `deletions`, `changed_files` is greater than 0 (`AP/components/ChatDiffStats.tsx:28-35`, `AP/components/ChatDiffStats.tsx:54-61`). Source fields: `diff_statuses[i].additions`, `.deletions`, `.changed_files`. Rendered as "+{additions}" in `text-git-added-bright` and a minus sign (U+2212) followed by `{deletions}` in `text-git-deleted-bright`. Tooltip: "{n} file" or "{n} files", then ", +{additions} -{deletions}" (`AP/components/ChatDiffStats.tsx:36-47`). The code deliberately uses the sole PR's row and not `chat.diff_status`, which may be a newer branch-only ref with zero counts (`AP/components/ChatDiffStats.tsx:54-56`).

### 3.4 Subtitle precedence

`subtitle = errorReason || streamingSubtitle || displayedTurnSummary || modelName` (`ChatTreeNode.tsx:136-137`).

1. `errorReason`: only when `status === "error"`. First the in-memory error text recorded by the open conversation for this chat id, else `chat.last_error.message` (`ChatTreeNode.tsx:91-94`). An error subtitle wraps to at most one line with a clamp instead of truncating (`ChatTreeNode.tsx:335-337`).
2. `streamingSubtitle`: when `status === "running"` and a model name is known, "{modelName} streaming…" (`ChatTreeNode.tsx:96-98`).
3. `displayedTurnSummary`: `chat.last_turn_summary` when non-empty. Stale-summary rule: a summary that was already present while the chat was running is hidden after the run ends until either a different summary arrives or 10 seconds pass (`ChatTreeNode.tsx:95-134`).
4. `modelName` from `chat.last_model_config_id` (`AP/components/ChatsSidebar/tree/modelDisplayName.ts:5-29`): "Default model" when the id is empty or the nil UUID; the model's `display_name`, else its `model`, when found among the loaded models of all the user's organizations; `undefined` (no subtitle) while models are still loading; "Unavailable model" when not found after loading.

Models for this lookup come from `GET /api/v2/organizations/{organization}/chats/models`, one request per organization the dashboard lists (`AP/AgentsPageLayout.tsx:194-196`, `AP/hooks/useOrganizationChatModels.ts:12-31`, `api.ts:353-354`).

### 3.5 Right column: time, unread dot, actions

- Relative time uses `chat.updated_at` with this format (`site/src/utils/time.ts:133-163`): under 60 s "now"; under 60 min "{m}m"; under 24 h "{h}h"; under 7 days "{d}d"; under 5 weeks "{w}w"; under 12 months "{mo}mo"; otherwise "{y}y". Units are truncated whole differences.
- Unread dot: when `chat.has_unread` is true and the row is not the open chat, a small filled dot in `bg-content-link` replaces the time, and screen readers get "(unread)" after the title (`ChatTreeNode.tsx:326-328`, `ChatTreeNode.tsx:364-371`). The only field involved is `has_unread`.
- For the open chat the time and dot are hidden and the actions trigger is always visible (`ChatTreeNode.tsx:361`, `ChatTreeNode.tsx:402`).
- On pointer hover or keyboard focus the time or dot is swapped for the actions trigger (vertical ellipsis, accessible name "Open actions for {title}") (`ChatTreeNode.tsx:356-361`, `ChatTreeNode.tsx:397-408`). The same menu also opens as a context menu on the row (`ChatTreeNode.tsx:248-252`).
- While an archive or unarchive for this chat is in flight, a spinner replaces the time and the actions trigger is removed (`ChatTreeNode.tsx:349-353`, `ChatTreeNode.tsx:392`).

### 3.6 Shared icon

When `chat.shared` is true, a people icon with the accessible name "Shared chat" sits at the bottom of the right column (`ChatTreeNode.tsx:135`, `ChatTreeNode.tsx:386-391`). `shared` is true when the chat's root chat has explicit user or group ACL entries (`site/src/api/typesGenerated.ts:2210-2213`). The conversation top bar shows the same icon after the title (`AP/components/ChatTopBar.tsx:285-290`).

## 4. Filters and search

### 4.1 Filter menu

Trigger: a filter icon button, accessible name "Filter agents", in the Chats heading row (`AP/components/ChatsSidebar/filters/FilterPopover.tsx:202-204`). Selecting an item does not close the menu (`AP/components/ChatsSidebar/filters/FilterPopover.tsx:84-87`).

| Control | Options (labels) | Default | Effect | Citation |
|---|---|---|---|---|
| "Grouped by" (radio submenu; the current value is shown on the row) | "Date", "Status" | Date | Client-side grouping only (see 2.5). URL `group_by=chat_status`. | `FilterPopover.tsx:46-53`, `FilterPopover.tsx:212-242` |
| "PR status" (multi-select submenu) | "Draft", "Open", "Merged", "Closed", "No PR" | none selected | Server: `pr_status:draft,open,merged,closed,none` in `q`, in that fixed order. | `FilterPopover.tsx:38-44`, `FilterPopover.tsx:252-265`, `Q/chats.ts:114-120` |
| "Chat status" (multi-select submenu) | "Requires action", "Error", "Working", "Idle", "Paused" | all selected | Server: `status:` term when a strict subset is selected. "Working" also matches `interrupting`. Unchecking the last one re-selects all. | `FilterPopover.tsx:60-63`, `FilterPopover.tsx:147-161`, `Q/chats.ts:61-69`, `Q/chats.ts:1308-1316` |
| "Source" (multi-select submenu) | "Created by me", "Shared with me" | "Created by me" only | Server: `source:created_by_me,shared_with_me`. Unchecking the last one resets to the default. | `FilterPopover.tsx:55-58`, `FilterPopover.tsx:163-177`, `site/src/api/typesGenerated.ts:3016-3021` |
| "Unread" (checkbox) | on, off | off | Server: `has_unread:true`. The client additionally hides any cached row whose `has_unread` does not match, so an optimistic mark-as-read disappears at once. | `FilterPopover.tsx:297-306`, `Q/chats.ts:1305-1307`, `Q/chats.ts:1353-1365` |
| Archive status (two-segment radio) | "Active", "Archived" | Active | Server: `archived:false` or `archived:true`. Also changes the heading to "Archived chats". | `FilterPopover.tsx:307-327` |
| "Reset filters" | | | Disabled when nothing differs from the defaults. Resets every filter, including archive status, to the defaults, and keeps the current group-by. | `FilterPopover.tsx:329-342` |

- The menu label above the filters reads "Filters", or "Filter (1)", or "Filters ({n})" where n counts modified filters among PR status, Chat status, Source, Unread and archive status (`FilterPopover.tsx:179-197`, `FilterPopover.tsx:246-251`).
- A submenu row shows a dot when its selection differs from the default (`FilterPopover.tsx:111-115`).
- "Clear filters" in the empty state resets PR status, Chat status, Unread and Source but keeps archive status and group-by (`AP/components/ChatsSidebar/chats/ChatsPanel.tsx:475-483`).
- Applying any of PR status, Chat status, Unread or a non-default Source disables drag reordering of pinned chats (`AP/components/ChatsSidebar/chats/ChatsPanel.tsx:233-242`, `AP/components/ChatsSidebar/chats/ChatsPanel.tsx:702-718`).
- Project folders fetch with the same filters as the sidebar (`AP/components/ChatsSidebar/chats/ChatsPanel.tsx:612`, `Q/chats.ts:1385-1396`).

### 4.2 Search dialog

Opening: the "Search" row in the desktop sidebar, the "Search chats" icon on mobile, or the keyboard shortcut (`AP/components/ChatsSidebar/chats/ChatsPanel.tsx:455-465`, `AP/components/ChatsSidebar/chats/ChatsPanel.tsx:555-571`).

- Endpoint: `GET /api/v2/chats` with `limit=50` and `q`. No `offset`, no paging (`Q/chats.ts:1235`, `Q/chats.ts:1428-1436`).
- Debounce: 500 ms on the whole query string (`AP/components/ChatsSidebar/dialogs/ChatSearchDialog.tsx:88`, `AP/components/ChatsSidebar/dialogs/ChatSearchDialog.tsx:206`).
- Minimum length: none. Any non-blank text or any filter pill starts a search (`ChatSearchDialog.tsx:202-203`, `ChatSearchDialog.tsx:208-214`).
- Free text becomes `search:"{text}"` with every double quote stripped from the text. If the text was only quotes, `search:" "` is sent so the result is empty instead of the recent list (`AP/components/ChatsSidebar/dialogs/searchQuery.ts:26-28`, `AP/components/ChatsSidebar/dialogs/searchQuery.ts:133-140`).
- Filter pills. A filter icon in the input toggles a "Filter by" panel with buttons (`ChatSearchDialog.tsx:465-493`):

| Button | Key | Inserted as | Accepted values | Citation |
|---|---|---|---|---|
| "Unread" | `has_unread` | complete pill `has_unread:true` | `true`, `false` | `ChatSearchDialog.tsx:42-47`, `searchQuery.ts:80` |
| "Archived" | `archived` | complete pill `archived:true` | `true`, `false` | `ChatSearchDialog.tsx:48-53`, `searchQuery.ts:81` |
| "Status" | `status` | incomplete pill, user types the value | comma list of `requires_action`, `error`, `running`, `interrupting`, `waiting`, `paused` | `ChatSearchDialog.tsx:54-59`, `searchQuery.ts:55`, `searchQuery.ts:86-89` |
| "PR status" | `pr_status` | incomplete pill | comma list of `draft`, `open`, `merged`, `closed`, `none` | `ChatSearchDialog.tsx:60-65`, `searchQuery.ts:54`, `searchQuery.ts:82-85` |
| "Diff URL" | `diff_url` | incomplete pill | an http or https URL with a host; `https://` is prepended when no scheme is typed | `ChatSearchDialog.tsx:66-71`, `searchQuery.ts:30-32`, `searchQuery.ts:42-44`, `searchQuery.ts:65-75` |

  - Space or Enter commits an incomplete pill when its value is valid (`ChatSearchDialog.tsx:316-329`). Typing `key:value` as free text and pressing Space or Enter at the end of the input also converts it into a pill (`ChatSearchDialog.tsx:331-362`). Backspace in an empty input removes the last pill (`ChatSearchDialog.tsx:364-374`).
  - Each key can be used once (`ChatSearchDialog.tsx:268-274`). A value containing a colon or a space is sent quoted: `key:"value"` (`searchQuery.ts:107-114`).
  - The final `q` is the pills followed by the `search:` term, joined with spaces (`searchQuery.ts:118-143`). The dialog adds no `archived:` or `source:` term on its own.
- Input placeholder "Search chats..." (hidden once a pill exists) (`AP/components/ChatsSidebar/dialogs/ChatSearchInput.tsx:84`).
- Result shape: the same `Chat` objects as the list. Each row shows the status icon, the title, the PR icon, the diff stat (same single-PR rule as 3.3), a subtitle, an unread dot when `has_unread`, and the relative `updated_at`. The subtitle is `last_turn_summary` trimmed, else "No summary available" (`AP/components/ChatsSidebar/dialogs/ChatSearchResults.tsx:256-333`). Tapping a row opens `/agents/{id}` with the current query string and closes the dialog (`ChatSearchResults.tsx:287-288`).
- Above the results: "{n} result" or "{n} results", or "Showing first 50 results." when exactly 50 came back (`ChatSearchResults.tsx:75-88`).
- Before any query (and during the first debounce), the dialog shows "Recent chats": the first 10 chats of the sidebar's currently loaded list (`ChatSearchDialog.tsx:218-221`, `ChatSearchResults.tsx:28`, `ChatSearchResults.tsx:139-148`, `AP/components/ChatsSidebar/ChatsSidebar.tsx:311`).
- Loading: 6 skeleton rows on the first load of a query; while a new query loads over old results, the old results stay with a small spinner (`ChatSearchDialog.tsx:238-246`, `ChatSearchResults.tsx:335-357`).
- No results: "No matching chats." When the free text contains at least one letter or digit, the indexing note is appended: "Message content is indexed periodically, so very recent messages may not be searchable yet." (`ChatSearchDialog.tsx:207`, `ChatSearchResults.tsx:202-216`).
- Error: the error alert replaces the results (`ChatSearchResults.tsx:52-61`).
- Search results are invalidated by the watch stream (see 2.3) and by archive, rename and create.

## 5. Chat actions

One component, `ChatActionsMenu`, serves the sidebar row (as a dropdown and as a context menu), the project page row, and the conversation top bar (`AP/components/ChatActionsMenuItems.tsx:173-316`). Every write is `PATCH /api/v2/chats/{chat}` with one field (`api.ts:3541-3546`).

### 5.1 Who sees what

- "Owner" means `chat.owner_id === currentUserId`. Ownership, not authorization, decides (`AP/components/ChatActionsMenuItems.tsx:107-117`).
- Non-owner (shared chat): only the sub-agent toggle, the copy actions and the PR links (`AP/components/ChatActionsMenuItems.tsx:454-463`).
- Menu order for an owner, chat not archived (`AP/components/ChatActionsMenuItems.tsx:465-555`): Pin or Unpin; "Rename chat"; "Move to project"; sub-agent toggle; read toggle; separator; Copy; PR links; separator; "Archive agent"; "Archive & delete workspace"; hint.
- Owner, chat archived: "Unarchive agent"; sub-agent toggle; read toggle; separator; Copy; PR links (`AP/components/ChatActionsMenuItems.tsx:482-492`).
- Sub-agent (child) chats never get Pin, Move, Archive or Unarchive (`AP/components/ChatActionsMenuItems.tsx:346-354`).
- Differences by surface:
  - Sidebar row: all items. The read toggle is hidden for the chat that is currently open (`AP/components/ChatsSidebar/tree/ChatTreeNode.tsx:225-236`). PR links are passed (`ChatTreeNode.tsx:243`).
  - Project page row: no sub-agent toggle, no read toggle, no PR links (`AP/components/ProjectPage/ProjectChatRow.tsx:140-153`).
  - Conversation top bar (trigger accessible name "Open agent actions"): no sub-agent toggle, no read toggle, no PR links in the menu; "Rename chat" is hidden when archived; the menu is hidden in embed mode and while the chat is loading (`AP/components/ChatTopBar.tsx:213-215`, `AP/components/ChatTopBar.tsx:294-334`). PR links are separate chips in the top bar (`AP/components/ChatTopBar.tsx:217-221`, `AP/components/ChatTopBar.tsx:338-364`).

### 5.2 Action reference

| Action (label) | Shown when | Disabled when | API call | Optimistic update | Rollback | Messages |
|---|---|---|---|---|---|---|
| "Pin agent" | Owner, not archived, root chat, `pin_order === 0` (`ChatActionsMenuItems.tsx:345-350`, `ChatActionsMenuItems.tsx:467-480`) | never | `PATCH /api/v2/chats/{chat}` body `{pin_order: 1}` (`Q/chats.ts:2195-2197`) | `pin_order` set to (highest cached `pin_order` + 1), so the chat appears last in Pinned. A chat that was only in a project folder is copied into the sidebar list (`Q/chats.ts:979-1007`, `Q/chats.ts:2198-2218`) | Restore the previous `pin_order`, invalidate lists (`Q/chats.ts:2181-2193`) | Failure toast: server message or "Failed to pin agent." (`ChatTreeNode.tsx:150-153`). No success toast. |
| "Unpin agent" | Same, `pin_order > 0` | never | `PATCH` body `{pin_order: 0}` (`Q/chats.ts:2226-2228`) | `pin_order` set to 0 (`Q/chats.ts:2229-2247`) | Same as pin | Failure: "Failed to unpin agent." (`ChatTreeNode.tsx:158-161`) |
| Pin reorder (drag in Pinned) | Pinned section, no result filters applied (`ChatsPanel.tsx:242`, `ChatsPanel.tsx:702-718`) | | `PATCH` body `{pin_order: newIndex + 1}` (1-based position in the Pinned list) (`ChatsPanel.tsx:295-308`, `Q/chats.ts:2255-2257`) | Local order override, and cached pins renumbered 1..n (`ChatsPanel.tsx:244-270`, `Q/chats.ts:2258-2287`) | None explicit; lists are refetched on settle and the local override is dropped when fresh data arrives (`Q/chats.ts:2288-2295`, `ChatsPanel.tsx:256-264`) | Failure: "Failed to reorder pinned agents." (`ChatsPanel.tsx:249-254`) |
| "Rename chat" | Owner, not archived, when the surface provides the dialog (`ChatActionsMenuItems.tsx:495-500`) | | See 5.3 | none | none | See 5.3 |
| "Move to project" (submenu) | Owner, not archived, root chat (`ChatActionsMenuItems.tsx:353`, `ChatActionsMenuItems.tsx:501-512`) | Looks disabled and will not open when the chat family is "active" (see 5.4). A "paused" family can still move (`ChatActionsMenuItems.tsx:370-371`, `AP/components/MoveToProjectMenuItems.tsx:89-96`) | `PATCH` body `{project_id: "<id>"}` (`Q/chats.ts:1950-1957`) | `project_id` set on the cached chat (`Q/chats.ts:1958-1967`) | Restore only `project_id` (`Q/chats.ts:1968-1976`) | Failure: "Failed to move chat." (`MoveToProjectMenuItems.tsx:34-37`) |
| "Remove from project" (inside the submenu) | Chat has a `project_id` (`MoveToProjectMenuItems.tsx:127-135`) | | `PATCH` body `{project_id: "00000000-0000-0000-0000-000000000000"}` (nil UUID) (`Q/chats.ts:1953-1956`) | `project_id` cleared | Restore `project_id` | Failure: "Failed to move chat." |
| "Show subagents ({n})" or "Hide subagents" | Row has visible children and the surface passes the toggle (`ChatActionsMenuItems.tsx:347`, `ChatActionsMenuItems.tsx:373-380`) | | none (local) | | | |
| "Mark as read" (when `has_unread`) or "Mark as unread" | Surface passes both handlers (`ChatActionsMenuItems.tsx:348`, `ChatActionsMenuItems.tsx:382-399`) | While a read-state update for this chat is pending (`ChatActionsMenuItems.tsx:384`) | `PATCH` body `{read: true}` or `{read: false}` (`Q/chats.ts:2112-2114`) | `has_unread` set to `!read` on the root row or the nested child (`Q/chats.ts:1996-2052`, `Q/chats.ts:2115-2129`) | Restore the previous `has_unread` (`Q/chats.ts:2054-2094`, `Q/chats.ts:2130-2146`) | Failure: "Failed to mark agent as read." or "Failed to mark agent as unread." (`ChatTreeNode.tsx:168-181`) |
| "Copy ID" | Always. Shown directly when it is the only copy item; inside a "Copy" submenu when a branch is also available (`ChatActionsMenuItems.tsx:401-440`) | | none; copies `chat.id` | | | Success: "Chat ID copied to clipboard." (`ChatActionsMenuItems.tsx:406`). Failure: "Failed to copy text to clipboard" (`site/src/hooks/useClipboard.ts:4`, `site/src/hooks/useClipboard.ts:116`) |
| "Copy branch" | `chat.diff_status.head_branch` is non-empty (`ChatActionsMenuItems.tsx:364`, `ChatActionsMenuItems.tsx:414-428`) | | none; copies the branch name | | | Success: "Branch name copied to clipboard." (`ChatActionsMenuItems.tsx:420`) |
| PR links | Sidebar row only, for `diff_statuses` entries that have both a PR state and a `url` (`ChatTreeNode.tsx:243`, `ChatActionsMenuItems.tsx:441-452`) | | none; opens `status.url` in a new tab (`AP/components/PRMenuLinks.tsx:38-39`) | | | One PR: a single item. Several: a submenu "{n} PRs" (`AP/components/ChatsSidebar/tree/ChatPRMenuItems.tsx:37-49`). Item text: "PR #{number}" or "Pull request" when no number, prefixed with "{repo} · " when the PRs span more than one `remote_origin`, followed by the PR title (`PRMenuLinks.tsx:24-26`, `PRMenuLinks.tsx:47-53`). The number is `pr_number`, else parsed from the URL (`AP/utils/pullRequest.ts:52-54`). |
| "Archive agent" | Owner, not archived, root chat (`ChatActionsMenuItems.tsx:520-531`) | While archiving, or when blocked (5.4) | `PATCH` body `{archived: true}` (`Q/chats.ts:1612-1614`) | `archived: true` and `pin_order: 0` on the row; a child is removed from its parent (`Q/chats.ts:1615-1645`) | Lists invalidated, project lists and the single chat restored from a snapshot (`Q/chats.ts:1646-1666`) | Failure: "Failed to archive agent." (`ChatTreeNode.tsx:194-197`). No success toast. |
| "Archive & delete workspace" | As Archive, and `chat.workspace_id` is set (`ChatActionsMenuItems.tsx:532-542`) | Same as Archive | See 5.5 | none | none | See 5.5 |
| "Unarchive agent" | Owner, archived, root chat (`ChatActionsMenuItems.tsx:354`, `ChatActionsMenuItems.tsx:482-488`) | While archiving | `PATCH` body `{archived: false}` (`Q/chats.ts:1679-1681`) | `archived: false` (`Q/chats.ts:1682-1702`) | Row set back to archived, lists invalidated (`Q/chats.ts:1703-1724`) | Failure: "Failed to unarchive agent." (`ChatTreeNode.tsx:203-206`) |

How pin order is stored: on the server, as the integer `pin_order` on the chat. 0 means not pinned. Positive values order the Pinned section ascending, and the server ranks them per owner. The client never stores pin order locally (`site/src/api/typesGenerated.ts:2214`, `AP/utils/pinnedChats.ts:4-8`, `AP/components/ChatActionsMenuItems.tsx:345`). Archiving resets `pin_order` to 0 in the cache (`Q/chats.ts:477-486`).

After a successful archive the web also deletes the per-chat panel preferences from `localStorage` and clears the in-memory error text for that chat (`ChatTreeNode.tsx:188-193`, `AP/utils/sidebarTabStorage.ts:16-18`, `AP/utils/rightPanelTabStorage.ts:105-109`).

Plain "Archive agent" does not navigate. If the archived chat is open, it stays open and shows its archived state (`AP/AgentsPageLayout.tsx:355-361`). Only the archive-and-delete flow navigates away (5.5).

The "Move to project" submenu lists the projects of the chat's own organization (`MoveToProjectMenuItems.tsx:81-83`). States: "Loading projects…", the load error or "Failed to load projects.", "No projects" (`MoveToProjectMenuItems.tsx:101-109`). The chat's current project shows a check mark and does nothing when chosen (`MoveToProjectMenuItems.tsx:110-126`). Opening the submenu sends no request; it reuses the sidebar's cached project list (`MoveToProjectMenuItems.tsx:75-80`). Dragging a row onto a project folder or onto the Chats area is the same mutation (see 7.3).

### 5.3 Rename and generate title

One dialog instance is shared by the sidebar and the top bar (`AP/AgentsPageLayout.tsx:503-506`, `AP/components/ChatsSidebar/ChatsSidebar.tsx:349-358`).

- Title "Rename chat". One text input (accessible name "Chat title") prefilled with the current title and fully selected on open. `maxLength` is 200 (`AP/components/ChatsSidebar/dialogs/RenameChatDialog.tsx:145`, `RenameChatDialog.tsx:241-246`, `RenameChatDialog.tsx:252`, `RenameChatDialog.tsx:297-298`, `site/src/api/typesGenerated.ts:7209`).
- Buttons "Cancel" and "Save". Save is disabled when the trimmed value is empty, equals the current title, or while renaming, generating or typing a generated title (`RenameChatDialog.tsx:324`, `RenameChatDialog.tsx:329-338`).
- Save: `PATCH /api/v2/chats/{chat}` body `{title: trimmed}` (`Q/chats.ts:2315-2317`). No optimistic update. On settle the lists, the chat and searches are invalidated; the code comment says the server assigns `title_updated_at`, so the cache is not patched (`Q/chats.ts:2319-2330`). On success the dialog closes. On failure it stays open and a toast shows the server message or "Failed to rename chat." (`RenameChatDialog.tsx:206-224`, `AP/AgentsPageLayout.tsx:238-243`). The dialog cannot be dismissed while the rename is in flight (`RenameChatDialog.tsx:229-233`).
- "Generate" button (sparkles icon): `POST /api/v2/chats/{chat}/title/propose`, which returns `{title}` (`api.ts:3548-3553`, `Q/chats.ts:2298-2308`). The input is disabled while the request runs; the proposed title is then typed into the input at 80 characters per second, and finally selected. The title is not saved until the user presses Save (`RenameChatDialog.tsx:24`, `RenameChatDialog.tsx:180-204`, `RenameChatDialog.tsx:254-272`, `RenameChatDialog.tsx:296`).
- Generate failure: inline error under the input with the server message or "Failed to generate a new title.", plus the server detail when present. It clears when the user edits the input (`RenameChatDialog.tsx:191-203`, `RenameChatDialog.tsx:292-294`, `RenameChatDialog.tsx:302-315`).

### 5.4 When archive and move are blocked

The block reason is computed from the chat's status and the statuses of all its embedded children (`AP/components/ChatActionsMenuItems.tsx:63-93`):

- "active" if any is `running`, `requires_action` or `interrupting`.
- else "paused" if any is `paused`.
- else not blocked (`waiting`, `error`).

When blocked, "Archive agent" and "Archive & delete workspace" are disabled and a hint line appears under them (`ChatActionsMenuItems.tsx:526`, `ChatActionsMenuItems.tsx:536`, `ChatActionsMenuItems.tsx:543-552`):

- paused: "Finish editing the queued message first."
- active: "Interrupt or wait for the agent to finish first."

"Move to project" is blocked only by "active" (`ChatActionsMenuItems.tsx:370-371`). In the top bar the block uses the live stream status when available, and the children from the list cache (`AP/components/ChatTopBar.tsx:209-212`).

### 5.5 "Archive & delete workspace"

Flow (`AP/components/ChatActionsMenuItems.tsx:220-254`):

1. Do nothing when the chat is archived, has no `workspace_id`, or an archive for it is already running.
2. Look up the workspace with `GET /api/v2/workspaces/{workspace}` and its builds with `GET /api/v2/workspaces/{workspace}/builds` (`AP/utils/agentWorkspaceUtils.ts:166-186`, `api.ts:1301-1302`, `api.ts:1870-1871`). On lookup failure: toast with the server message or "Failed to look up workspace for deletion." and stop (`ChatActionsMenuItems.tsx:233-237`).
3. Decide (`AP/utils/agentWorkspaceUtils.ts:120-159`):
   - Workspace lookup returns 404 or 410: archive only.
   - The workspace was auto-created for this chat: proceed without asking. "Auto-created" means the moment the current owner acquired the workspace is at or after `chat.created_at`. That moment is `workspace.created_at`, except for a claimed prebuild (build 1 initiated by the prebuilds system user), where it is build 2's `created_at`; an unclaimed prebuild counts as not auto-created (`AP/utils/agentWorkspaceUtils.ts:33-75`).
   - Otherwise: ask for confirmation.
4. Confirmation dialog (`AP/components/ArchiveAndDeleteWorkspaceDialog.tsx:23-25`, `site/src/components/Dialog/DeleteDialog/DeleteDialog.tsx:64-67`, `DeleteDialog.tsx:76-79`, `DeleteDialog.tsx:85`, `DeleteDialog.tsx:96`, `DeleteDialog.tsx:43`): title "Archive agent & delete workspace"; description "Archiving and deleting this workspace is irreversible!"; warning "This will archive the agent and permanently delete the associated workspace and all its resources."; text "Type {workspace name} below to confirm."; field label "Name of the workspace to delete"; buttons "Cancel" and "Delete". Delete is enabled only when the typed name matches (`DeleteDialog.tsx:101`).
5. Mutation (`Q/chats.ts:1763-1784`): first `PATCH /api/v2/chats/{chat}` body `{archived: true}`; then `POST /api/v2/workspaces/{workspace}/builds` with `transition: "delete"` (`api.ts:1396`, `api.ts:1436-1440`). A 404 or 410 on the delete is treated as success.
6. Success: caches updated as for archive, workspace lists and quota invalidated, per-chat panel preferences removed (`Q/chats.ts:1785-1795`, `ChatActionsMenuItems.tsx:193-206`). If the delete build reports zero matching provisioners, a warning toast: "Delete enqueued for "{workspace name}", but no matching provisioners are available. The workspace will be deleted once one comes online." (`AP/utils/agentWorkspaceUtils.ts:188-201`). Then, if the user is still viewing the archived chat or one of its sub-agents, navigate to `/agents` keeping the query string (`AP/AgentsPageLayout.tsx:251-269`, `AP/utils/agentWorkspaceUtils.ts:84-95`).
7. Failure (`AP/utils/agentWorkspaceUtils.ts:203-240`):
   - Archive step failed: toast "Failed to archive the chat for "{workspace name}"." followed by the server message. When the workspace is not cached the text is "Failed to archive the chat for the workspace."
   - Delete step failed (the chat stays archived): toast with the server message or "Failed to delete workspace "{workspace name}".", description "The chat was archived but the workspace delete failed. Unarchive it from the archived filter, or open the workspace to delete it manually.", and an action "Open workspace" that goes to `/@{owner_name}/{workspace name}`.

## 6. Sharing a chat

Sharing lives in the conversation top bar, but it is specified here because it is a chat-level action.

### 6.1 Who sees the Share button

All of these must hold (`AP/components/ChatTopBar.tsx:132-149`, `AP/components/ChatTopBar.tsx:367-372`):

- The chat is a root chat (no `parent_chat_id`).
- The viewer owns the chat (`chat.owner_id === currentUserId`, `AP/components/ChatTopBar.tsx:206`).
- The authorization check `{object: {resource_type: "chat", owner_id: chat.owner_id, organization_id: chat.organization_id}, action: "share"}` returns true. The web sends it under the key `canShareChat` to `POST /api/v2/authcheck` (`AP/components/ChatTopBar.tsx:133-147`, `api.ts:566-572`).
- The page is not the embedded variant.

The button is an icon button with the accessible name "Share chat" (`AP/components/ChatTopBar.tsx:98-105`). It opens a popover. The popover content is rebuilt on every open, so stale selections and errors never carry over (`AP/components/ChatTopBar.tsx:84-93`, `AP/components/ChatTopBar.tsx:107-112`).

### 6.2 Popover flow

All citations in this subsection are to `AP/components/ChatSharingPopover.tsx` unless noted.

- Heading "Chat sharing" with a "Copy link" button on the right (`:318-321`).
- Copy link: copies the absolute URL `{window.location.origin}/agents/{chatId}`. The button label switches to "Copied" with a check icon until the next interaction (`:167-181`). An iOS client must copy the deployment's web URL in this exact shape so links open in a browser.
- On open: `GET /api/v2/chats/{chat}/acl` (`:213-216`, `api.ts:3281-3286`). While loading: a spinner with "Loading chat sharing" (`:327-331`). A load error or a mutation error shows as an error alert at the top (`:324-325`).
- Add row: a user-or-group picker and a button "Add member". The button is disabled until something is picked and while a change is saving (`:103-124`, `:334-346`).
- Roles: exactly one, shown as a "Read" badge. There is no role selector. The role value on the wire is `"read"`, and `""` removes access (`:64-68`, `:260`, `:276`, `:294`, `:306`, `site/src/api/typesGenerated.ts:3898`).
- Add: `PATCH /api/v2/chats/{chat}/acl` with body `{user_roles: {"<userId>": "read"}}` for a user or `{group_roles: {"<groupId>": "read"}}` for a group (`:244-285`, `Q/chats.ts:3384-3402`, `api.ts:3288-3293`). On success the ACL is refetched, the picker is cleared, and a toast says "Member added to chat." or "Group added to chat." (`:263-266`, `:279-282`).
- Remove: each listed entry has a menu (accessible name "Open menu") with one item "Remove". It sends the same `PATCH` with role `""`. Success toast: "Member removed from chat." or "Group removed from chat." (`:70-94`, `:287-309`).
- Only one change runs at a time; while one is saving, the Add button shows a spinner and row menus are disabled (`:232`, `:245`, `:288`, `:300`).
- List: groups first, then users. The current user is filtered out of the user list (`:239-241`, `:359-376`). A user row shows `username` as the title and `name` as the subtitle; a group row shows `display_name` or `name` and a member-count subtitle (`:130-157`). Table columns on desktop: "Member", "Role" (`:386-395`).
- Empty state: "No shared members or groups yet" and "Add a member or group using the controls above." (`:348-356`).
- No optimistic update. The list changes only after the refetch that follows a successful `PATCH` (`Q/chats.ts:3389-3391`).

### 6.3 The user-or-group picker

Shared with project access (7.9). Source: `site/src/modules/workspaces/WorkspaceSharingForm/UserOrGroupAutocomplete.tsx`.

- Data is fetched only when the picker opens: `GET /api/v2/organizations/{organization}/paginated-members` with `limit=0` (all members) and `GET /api/v2/organizations/{organization}/groups`. The organization is the chat's `organization_id` (`UserOrGroupAutocomplete.tsx:65-78`, `api.ts:713-718`, `api.ts:2233-2238`, `AP/components/ChatTopBar.tsx:370`).
- Search is client-side, case-insensitive substring: users match on name, username or email; groups match on display name or name (`UserOrGroupAutocomplete.tsx:80-106`).
- Options list groups first, then users, minus excluded ids. For chat sharing the exclusions are the users and groups already in the ACL plus the current user (`UserOrGroupAutocomplete.tsx:108-115`, `AP/components/ChatSharingPopover.tsx:242`).
- Option rendering: a group shows display name or name with a member-count subtitle; a user shows `username` with `email` as the subtitle (`UserOrGroupAutocomplete.tsx:133-148`).
- Placeholder "Search for user or group"; empty text "No users or groups found" (`UserOrGroupAutocomplete.tsx:31`, `UserOrGroupAutocomplete.tsx:154-155`).

### 6.4 How shared chats surface for the recipient

- INFERRED: they are returned only when the Source filter includes "Shared with me" (sent as `source:shared_with_me`), and then appear in the "Shared with you" section (2.4).
- The recipient's menu has only the sub-agent toggle, Copy and PR links (5.1). Shared access is read only (`AP/components/ChatActionsMenuItems.tsx:107-113`).
- Both owner and recipient see the "Shared chat" icon on rows where `chat.shared` is true (3.6).

## 7. Projects

### 7.1 Data model fields the UI uses

`ChatProject` (`site/src/api/typesGenerated.ts:3627-3665`):

| Field | Used for | Citation |
|---|---|---|
| `id` | Routes, folder keys, draft keys | `AP/utils/navigation.ts:12-18`, `AP/components/AgentCreateForm.tsx:272-278` |
| `organization_id` | All project endpoints; locks the project composer to this organization; limits move targets | `Q/chatProjects.ts:56-61`, `AP/components/AgentCreateForm.tsx:340`, `AP/components/MoveToProjectMenuItems.tsx:81-83` |
| `owner_id` | "Project owner" row shows "You" when it equals the current user | `AP/components/ProjectPage/ProjectDetailsPanel.tsx:46-50` |
| `name` | Folder label, page title. Names are not unique. | `AP/components/ChatsSidebar/chats/ProjectFolders.tsx:271`, `site/src/api/typesGenerated.ts:3631-3634` |
| `description` | Shown under the page title when non-empty | `AP/components/ProjectPage/ProjectPageHeader.tsx:25-29` |
| `icon` | Image URL. When empty or when the image fails to load, a folder glyph is used (open folder when the sidebar folder is expanded). | `AP/components/ChatProjectIcon.tsx:17-38` |
| `created_at` | "Created" row | `AP/components/ProjectPage/ProjectDetailsPanel.tsx:116` |
| `permissions.update` | "Edit project", edit instructions, edit skills | `AP/components/ChatsSidebar/chats/ProjectActionsMenuItems.tsx:63`, `AP/components/ProjectPage/ProjectDetailsPanel.tsx:131`, `AP/components/ProjectPage/ProjectDetailsPanel.tsx:182` |
| `permissions.delete` | "Delete project" | `AP/components/ChatsSidebar/chats/ProjectActionsMenuItems.tsx:64-71` |
| `permissions.share` | "Manage access" versus "View access" | `AP/components/ProjectPage/ProjectDetailsPanel.tsx:140`, `AP/components/ProjectPage/ProjectDetailsPanel.tsx:193` |

On a chat, `project_id` links it to a project (`site/src/api/typesGenerated.ts:2168`).

NOT FOUND: any web UI for project templates. The type has `limit_templates`, `templates`, `hidden_template_count` and `default_template` (`site/src/api/typesGenerated.ts:3641-3661`), and the server has template routes under the project (`coderd/chat_routes.go:154-157`), but no file under `site/src` outside generated types and test fixtures reads these fields or calls those routes. Searched `site/src` for `limit_templates`, `default_template`, `hidden_template_count`, `ChatProjectTemplate`. There is therefore no attach-template, default-template or "limit templates" behaviour to mimic at this commit.

NOT FOUND: any web UI for project memories. The server has memory routes (`coderd/chat_routes.go:172-175`); the only mention in the UI is the delete warning text (7.8). Searched `AP/components/ProjectPage` and `site/src/api/api.ts`.

### 7.2 List query

- `GET /api/experimental/chats/projects` returns the projects the user owns or that are shared with them, across all organizations, in one unpaginated response (`Q/chatProjects.ts:12-21`, `api.ts:3311-3316`).
- The sidebar runs it only when the dashboard lists at least one organization for the user (`AP/components/ChatsSidebar/ChatsSidebar.tsx:108-121`).
- A single project is read out of this list, not fetched separately (`Q/chatProjects.ts:23-33`).
- The list is invalidated after every project create, update, delete and after any access change (`Q/chatProjects.ts:44-45`, `Q/chatProjects.ts:62-63`, `Q/chatProjects.ts:70-84`, `Q/chatProjects.ts:134-144`).
- Folders render in the order the server returned them; the client does not sort (`AP/components/ChatsSidebar/chats/ProjectFolders.tsx:157`).

### 7.3 "Projects" section in the sidebar

All citations are to `AP/components/ChatsSidebar/chats/ProjectFolders.tsx` unless noted.

- Collapsible heading "Projects" with a plus button (accessible name "New project") on the right (`:109-128`). Collapsed state is persisted per user (2.7).
- Empty state, when expanded, loaded and there are no projects: "Group related chats together, with shared members and history." and a button "New project" (`:144-154`).
- Load error: error alert with "Retry" (`:132-142`).
- Folder row: a chevron toggle (accessible name "Collapse {label}" or "Expand {label}"), then the icon and name as a link to `/agents/projects/{id}`, then an actions button (accessible name "Open project actions for {label}") (`:238-287`). `{label}` is the name, or "{name} ({organization})" when another organization has a project with the same name, compared case-insensitively (`:211-213`, `AP/components/ChatsSidebar/chats/projectGrouping.ts:118-149`).
- Folder actions menu (dropdown and context menu): "New chat" (link to the project page; when already on that page it highlights the composer instead of navigating away), then "Edit project" when `permissions.update`, then "Delete project" when `permissions.delete` (`AP/components/ChatsSidebar/chats/ProjectActionsMenuItems.tsx:48-71`).
- Expanded folder content (`AP/components/ChatsSidebar/chats/ProjectFolderChats.tsx`):
  - The folder runs its own infinite query, `GET /api/v2/chats` with `project_id={id}`, `limit=50`, and the same `q` as the sidebar filters, because the sidebar's loaded pages may not reach a project's older chats (`ProjectFolderChats.tsx:31-44`, `Q/chats.ts:1385-1396`).
  - Rows shown = the sidebar's already loaded unpinned chats of this project, plus fetched chats the sidebar has not loaded that are in this project, unpinned, match the archive filter and are owned by the user. Sorted by `updated_at` descending (`AP/components/ChatsSidebar/chats/projectGrouping.ts:55-86`).
  - Pinned chats of the project are not listed in the folder. A line "{n} pinned chat" or "{n} pinned chats" with a pin icon is shown instead; the chats themselves are in the Pinned section (`ProjectFolderChats.tsx:92-98`, `AP/components/ChatsSidebar/chats/projectGrouping.ts:96-116`).
  - Empty folder: the same empty message the Chats area would use ("No chats yet", "No archived chats" or "No chats match these filters") (`ProjectFolderChats.tsx:106-110`, `AP/components/ChatsSidebar/chats/ChatsPanel.tsx:627`).
  - Error: alert with "Retry" (accessible name "Retry loading chats in {label}") (`ProjectFolderChats.tsx:111-126`). More pages load through the same scroll sentinel (`ProjectFolderChats.tsx:128-133`).
- Drag and drop to move a chat (desktop and touch):
  - A row can be dragged only by its owner, when not archived, not a sub-agent, and the family is not "active" (5.4) (`AP/components/ChatsSidebar/chats/projectDrag.ts:68-76`).
  - A touch drag starts after a 200 ms press with at most 5 px of movement; a mouse drag after 5 px of movement (`AP/components/ChatsSidebar/chats/ChatsPanel.tsx:102-108`).
  - Dropping on a folder moves the chat there only when the project is in the chat's organization and is not its current project. Dropping on the Chats area removes the chat from its project. Any other drop changes nothing (`AP/components/ChatsSidebar/chats/projectDrag.ts:82-96`).
  - A drop on a folder opens that folder (`AP/components/ChatsSidebar/chats/ChatsPanel.tsx:287-290`). Dragging over the collapsed "Projects" heading expands the section (`AP/components/ChatsSidebar/chats/ProjectsSectionDropArea.tsx:34-42`).
  - The API call, optimistic update and failure toast are those of "Move to project" in 5.2 (`AP/components/ChatsSidebar/chats/ChatsPanel.tsx:274`, `AP/components/ChatsSidebar/chats/ChatsPanel.tsx:291`).

### 7.4 Create and edit dialog

Source: `AP/components/ChatsSidebar/dialogs/ChatProjectDialog.tsx`. Title "Create a project" or "Edit project" (`:229`).

| Field | Label | Required | Limit and validation | Notes | Citation |
|---|---|---|---|---|---|
| Name | "Project name" on create, "Name" on edit | Yes: "Name is required." | At most 64 characters: "Name cannot be longer than 64 characters." | Auto-focused. | `:40`, `:45-47`, `:233-239`, `site/src/utils/formUtils.ts:101-108` |
| Description | "Description" | No | At most 1024 characters: "Description cannot be longer than 1024 characters." | Multi-line, 3 rows. | `:41`, `:48`, `:240-254` |
| Organization | "Organization" | Yes on create: "Organization is required."; must be one of the offered organizations: "Select an available organization." | | Create only. Not shown and not changeable on edit. Helper text when none are available: "No organizations are available. You need access to an organization to create a project."; when the preselected one vanished: "The selected organization is no longer available. Select another organization." | `:166-175`, `:255-285` |
| Icon | "Icon" | No | At most 256 characters: "Icon cannot be longer than 256 characters." | Text field holding an image URL, with an emoji picker (accessible name "Pick an emoji or icon"). | `:42`, `:49`, `:286-292`, `site/src/components/IconField/IconField.tsx:47`, `site/src/components/IconField/IconField.tsx:111` |

- Length is counted in Unicode code points of the trimmed value (`site/src/utils/formUtils.ts:97-98`). The comment says the limits mirror the server (`ChatProjectDialog.tsx:39`).
- All three text values are trimmed before submit (`:52-56`, `:181-184`).
- Buttons "Cancel" and "Create project" or "Save" (`:296-308`). The submit button is enabled only when the form is valid, not saving, and: on create, something was typed and a valid organization is selected; on edit, at least one of name, description, icon differs from the saved value after trimming (`:58-73`, `:209-216`).
- The dialog cannot be dismissed while saving (`:110-114`).
- Field-level validation errors from the server attach to fields; any other error shows as an alert in the dialog (`:192`, `:293-295`).
- Create: `POST /api/experimental/organizations/{organization}/chats/projects` with `{name, description, icon}` (`Q/chatProjects.ts:35-46`, `api.ts:3318-3327`). From the sidebar, the default organization is the user's default organization, else the first one; on success the dialog closes and the app navigates to `/agents/projects/{newId}` (`AP/components/ChatsSidebar/ChatsSidebar.tsx:108-109`, `AP/components/ChatsSidebar/ChatsSidebar.tsx:173-186`, `AP/components/ChatsSidebar/ChatsSidebar.tsx:313-316`).
- Edit: `PATCH /api/experimental/organizations/{organization}/chats/projects/{project}` with `{name, description, icon}` (all three, including unchanged ones); on success the dialog closes (`Q/chatProjects.ts:48-64`, `api.ts:3329-3339`, `AP/components/ChatsSidebar/ChatsSidebar.tsx:166-171`).
- No success toast for create or edit.

### 7.5 Project page layout

Route `/agents/projects/:projectId`. While the project list loads: a loader labelled "Loading project". If the list loaded and has no such project: "Project not found" and a link "Start a new chat" to `/agents`. If the list failed and nothing is cached: an alert "Failed to load project" with a "Retry" button (`AP/AgentCreatePage/AgentCreatePage.tsx:119-135`, `AP/AgentCreatePage/AgentCreatePage.tsx:465-500`).

NOT FOUND: tabs. The project page is a single scrolling column with no tab control (`AP/components/ProjectPage/ProjectPage.tsx:11-31`).

Top to bottom (`AP/components/ProjectPage/ProjectPage.tsx:17-28`):

1. Header: icon tile, project name, an actions button (accessible name "Project actions") when the user can update or delete, and the description below when present (`AP/components/ProjectPage/ProjectPageHeader.tsx:13-30`, `AP/components/ProjectPage/ProjectHeaderSection.tsx:89-113`). The menu has "Edit project" and "Delete project" by permission, and no "New chat" item here (`AP/components/ChatsSidebar/chats/ProjectActionsMenuItems.tsx:22-23`, `AP/components/ProjectPage/ProjectHeaderSection.tsx:102-111`).
2. The composer (7.10).
3. Two blocks, side by side on a wide page and stacked on a narrow one: the project's chats, then "Details" (`AP/components/ProjectPage/ProjectPage.tsx:24-27`).

Chats block (`AP/components/ProjectPage/ProjectChatsList.tsx`, `AP/components/ProjectPage/ProjectChatsListView.tsx`, `AP/components/ProjectPage/ProjectChatRow.tsx`):

- Query: infinite `GET /api/v2/chats` with `project_id={id}`, `limit=50`, `q=archived:false`, refetch on focus (`Q/chats.ts:1398-1423`). Cached rows that have since been archived or moved away are filtered out client-side (`ProjectChatsList.tsx:24-29`). INFERRED: this list can include other members' chats in a shared project. The request has no `source:` term, each row shows its owner's avatar, and the view's comment says another user's pinned chat stays under "Chats" (`ProjectChatsListView.tsx:77-80`, `ProjectChatRow.tsx:92-95`).
- Sections: "Pinned" (only the viewer's own pinned chats, by `pin_order`) and "Chats" (everything else, in server order) (`ProjectChatsListView.tsx:77-96`, `ProjectChatsListView.tsx:116-122`).
- Empty: "No chats yet. Every chat will leverage the same settings and history." (`ProjectChatsListView.tsx:141-144`). Loading: 3 skeleton rows. Error: alert with "Retry" (`ProjectChatsListView.tsx:103-112`, `ProjectChatsListView.tsx:123-136`).
- Row: status icon (section 3 table), title, the PR state icon of the primary `chat.diff_status` (3.2 precedence), an optional cost badge, and the owner's avatar (accessible name "Owned by you" or "Owned by {name}") (`ProjectChatRow.tsx:172-195`, `AP/components/ChatDiffStats.tsx:13-26`). No subtitle, no time, no unread dot.
- Cost badge: only when the AI Gateway feature is visible. It calls `GET /api/v2/chats/{rootChatId}/cost` per row and shows the formatted `total_cost_micros` (`ProjectChatsList.tsx:19`, `ProjectChatRow.tsx:51-77`, `api.ts:3468-3476`).
- Actions: the menu from section 5 with the project-row subset (5.1). On pointer hover the avatar is swapped for the actions button (accessible name "Open chat actions for {title}"). On a device without hover the avatar is hidden and the actions button is always shown (`ProjectChatRow.tsx:191-202`).

Details block (`AP/components/ProjectPage/ProjectDetailsPanelView.tsx`), heading "Details" (`:112-114`):

| Row | Value | Citation |
|---|---|---|
| "Project owner" | "You" when the viewer owns it; else the owner's name or username from the access list; "Unknown" when the access list failed to load | `AP/components/ProjectPage/ProjectDetailsPanel.tsx:46-55`, `ProjectDetailsPanelView.tsx:117-130` |
| "Created" | Date as "MMM D, YYYY"; full date and time on hover or focus | `ProjectDetailsPanelView.tsx:131-146`, `site/src/utils/time.ts:46-47` |
| "Organization" | Display name or name, with the organization icon. Only when the deployment shows organizations (more than one organization, or the multi-organization feature). "Unknown" when the organization is not in the user's list. | `AP/components/ProjectPage/ProjectDetailsPanel.tsx:64-71`, `ProjectDetailsPanelView.tsx:147-155`, `site/src/modules/dashboard/DashboardProvider.tsx:71-75` |
| "Skills" | A button reading "None", "1 skill" or "{n} skills", plus ", {k} disabled" when some are disabled; "Unknown" when the list failed. Opens the project skills dialog. | `ProjectDetailsPanelView.tsx:98-108`, `ProjectDetailsPanelView.tsx:156-173` |
| "Instructions" | See 7.6 | `ProjectDetailsPanelView.tsx:175-245` |
| Members | See 7.9 | `ProjectDetailsPanelView.tsx:246` |

### 7.6 Instructions

- Read: `GET /api/experimental/organizations/{organization}/chats/projects/{project}/instructions`, refetched when the window regains focus (`Q/chatProjects.ts:90-101`, `api.ts:3406-3414`).
- Display (`AP/components/ProjectPage/ProjectDetailsPanelView.tsx:185-244`):
  - Empty and the viewer can edit (`permissions.update`): "Set preferences for every chat, like project background, audience, or goals." and a button "Add" (accessible name "Add instructions").
  - Empty and read-only: "No instructions".
  - Non-empty: the text, clamped to 3 lines when the viewer can edit (the editor shows the rest) and unclamped when read-only, with a pencil button (accessible name "Edit instructions") for editors.
  - Load error: alert with "Retry".
- Editor dialog (`AP/components/ProjectPage/ProjectInstructionsDialog.tsx`):
  - Title "Create instructions" when none are saved, else "Edit instructions". Description: "Instructions are added to every chat in this project, for all users." (`:118-125`).
  - One multi-line field, at least 6 rows, placeholder "Conventions, context, and preferences for every chat in this project" (`:129-141`).
  - "Save" is enabled when the normalized draft is not empty, differs from the normalized saved text, there is no conflict, and nothing is in flight (`:99-104`). Normalization unifies line endings, strips invisible characters, trims trailing whitespace per line, collapses three or more newlines to two, and trims (`site/src/utils/invisibleUnicode.ts:68-86`). The request sends the raw draft (`:112-115`).
  - Save: `PUT .../instructions` with `{instructions}`. On success the cache is set from the response and the dialog closes (`Q/chatProjects.ts:147-169`, `AP/components/ProjectPage/ProjectDetailsPanel.tsx:166-171`).
  - "Delete" (only when instructions already exist) opens a confirmation: title "Delete instructions?", description "Chats in this project will no longer receive these instructions, for all users. This action cannot be undone.", confirm button "Delete instructions". It sends `DELETE .../instructions`; on success the dialog closes (`:186-198`, `:213-224`, `Q/chatProjects.ts:171-195`).
  - Conflict: if a refetch brings different saved text while the editor is open, a warning appears: "Someone else changed these instructions while you were editing. Load the latest version, or keep your draft to replace it." with "Keep my draft" and "Load latest". Save and Delete are disabled until one is chosen (`:85`, `:142-177`, `:192`).
  - Errors: an alert titled with the server message or "Failed to save instructions." or "Failed to delete instructions.", plus the server detail (`:92-98`, `:179-184`).
  - The dialog cannot be dismissed while saving or deleting (`:40-45`).
- NOT FOUND: a length limit for instructions in the UI. Looked in `ProjectInstructionsDialog.tsx`.

### 7.7 Project skills

Dialog "Project skills" (`AP/components/ProjectPage/ProjectSkillsDialog.tsx`). Endpoints: list `GET /api/experimental/organizations/{organization}/chats/projects/{project}/skills`; one `GET .../skills/{name}`; create `POST .../skills`; update `PATCH .../skills/{name}`; delete `DELETE .../skills/{name}` (`api.ts:376-378`, `api.ts:3350-3404`).

- Description under the title: "Chats use these when relevant, or when you ask.", or at the limit "You have reached the limit of 100 project skills. Delete a skill before creating another one." (`:227-232`, `AP/utils/skills.ts:35`).
- Editors (`permissions.update`) get a "New" button, disabled at 100 skills (`:234-246`). Others see the list read-only.
- Empty: for editors "Add reusable guides for specific tasks, like reviewing PRs, writing release notes, or drafting updates." with "New skill"; for others "No skills added yet" (`:263-284`).
- Table columns "Skill", "Enabled", "Last updated" (`:286-299`). A row shows the name, badges "Action" when `action` is true and "Manual only" when `model_invocable` is false, the description or "No description", an enabled switch (a check or cross icon when read-only), the relative update time, and a menu: "Download", "Edit" or "View", and for editors "Delete…" (`:608-673`, `AP/components/SkillEnabledSwitch.tsx:30-59`).
- Enabled switch: `PATCH .../skills/{name}` with `{enabled}`; failure toast "Failed to update {name}." (`AP/components/SkillEnabledSwitch.tsx:21-28`, `AP/components/SkillEnabledSwitch.tsx:55-57`).
- Editor view (inside the same dialog, with a "Back" button). Title "New skill", "Edit skill" or "View skill"; description "Every chat in this project can use this skill." (`:432-437`, `:563-580`). Fields, in order (`:499-506`):
  - "Import from SKILL.md": paste or upload a full file to fill the fields (9.3 describes the shared import block).
  - "Name": hint "Lowercase letters, numbers, and hyphens."; read-only after creation. Same validation as personal skills (9.3).
  - "Description".
  - "Show as action" switch: "Adds a button above the composer in this project's chats that inserts the skill." When on, a "Display name" field appears, at most 64 characters, helper "Shown on the action button. Uses the name when empty." (`AP/components/SkillEditor.tsx:599-637`, `site/src/api/typesGenerated.ts:7277`).
  - "Agents can use it automatically" switch, default on: "When off, agents use the skill only when someone invokes it." (`AP/components/SkillEditor.tsx:609-617`, `AP/utils/skills.ts:60-65`).
  - "Body", placeholder "Describe when and how the agent should use this skill."
  - Footer button "Save" (`:507-511`).
- Request body: `{content, action, model_invocable, display_name}` where `content` is the generated SKILL.md and `display_name` is sent only when the action switch is on. On edit, `content` is omitted when name, description and body are unchanged (`:194-220`, `:478-490`).
- Toasts: "Project skill created.", "Project skill saved.", "Project skill deleted." (`:204-206`, `:352`). Leaving the editor with unsaved changes asks "Discard unsaved changes?" / "Your unsaved changes will be lost." with "Keep editing" and "Discard" (`:513-521`).
- Delete confirmation is the shared skill delete dialog (9.3).
- Action skills surface above the project composer: up to 3 buttons, sorted by label, then a "More" menu. Tapping one inserts the skill chip into the composer. Only skills with `enabled` and `action` both true are shown (`AP/components/ProjectSkillActions.tsx:19-22`, `AP/components/ProjectSkillActions.tsx:58-67`, `AP/components/ProjectSkillActions.tsx:82-93`, `AP/components/AgentChatInput.tsx:955-985`).

### 7.8 Delete project

- Confirmation dialog (type-to-confirm): title "Delete project", or from the sidebar "Delete "{name}" from {organization}" when the name collides across organizations; description "Deleting this project is irreversible!"; warning "Its memories and instructions will be deleted. Chats in it, including chats started by people it is shared with, will be kept and move back to each owner's chats list."; "Type {name} below to confirm."; field label "Name of the project to delete"; buttons "Cancel" and "Delete" (`AP/components/ProjectPage/ProjectHeaderSection.tsx:130-138`, `AP/components/ChatsSidebar/ChatsSidebar.tsx:335-348`, `site/src/components/Dialog/DeleteDialog/DeleteDialog.tsx:64-67`, `site/src/components/Dialog/DeleteDialog/DeleteDialog.tsx:76-85`).
- Call: `DELETE /api/experimental/organizations/{organization}/chats/projects/{project}` (`api.ts:3341-3348`).
- After the call settles: project list, chat lists, searches and every loaded single chat are invalidated, because deleting a project clears `project_id` on its chats (`Q/chatProjects.ts:66-85`).
- On success: the project's saved composer drafts are removed from `localStorage` (`AP/components/ProjectPage/ProjectHeaderSection.tsx:48-51`, `AP/components/ChatsSidebar/ChatsSidebar.tsx:210-213`). From the project page: toast "Project deleted" and a replace-navigation to `/agents` keeping the query string (`AP/components/ProjectPage/ProjectHeaderSection.tsx:52-60`). From the sidebar: no success toast; if the deleted project's page is open, replace-navigate to `/agents` (`AP/components/ChatsSidebar/ChatsSidebar.tsx:124-137`).
- Failure toast: server message or "Failed to delete project." (`AP/components/ProjectPage/ProjectHeaderSection.tsx:62-64`, `AP/components/ChatsSidebar/ChatsSidebar.tsx:222-224`).

### 7.9 Members and "Manage access"

Gating:

- The server mounts the project ACL routes behind the experiment `chat-project-sharing`. With the experiment off they return 403; development builds bypass the check (`coderd/chat_routes.go:149-153`, `coderd/httpmw/experiments.go:12-40`, `coderd/httpmw/experiments.go:50-61`, `codersdk/deployment.go:5537`).
- The web does not read the experiment list for this. It always requests `GET /api/experimental/organizations/{organization}/chats/projects/{project}/acl`, and hides the whole Members block when that request fails with 403 (`AP/components/ProjectPage/ProjectDetailsPanel.tsx:47`, `AP/components/ProjectPage/ProjectDetailsPanel.tsx:78-79`, `AP/components/ProjectPage/ProjectDetailsPanel.tsx:132-134`). An iOS client should do the same: probe the endpoint, hide on 403.

Members block (`AP/components/ProjectPage/ProjectDetailsPanelView.tsx:252-348`):

- Heading: "Members" while loading, then "1 member" or "{n} members" (the owner counts), followed by ", 1 group" or ", {g} groups" when groups have access (`:269-273`, `AP/components/ProjectPage/projectAccess.ts:38-48`).
- A row of avatar tiles, at most 8 including a "+{k}" overflow tile; order is owner, then users by name, then groups by name (`:19`, `:274-278`, `:302-322`, `AP/components/ProjectPage/projectAccess.ts:53-99`).
- Button "Manage access" when `permissions.share`, else "View access" (`:298-300`). Opening it refetches the ACL (`AP/components/ProjectPage/ProjectDetailsPanel.tsx:141-149`).

Access dialog (`AP/components/ProjectPage/ProjectAccessDialog.tsx`):

- Title "Manage access" or "View access" (`:125-127`). Footer note: "Chats in this project start private. Their creators can still share them individually." Button "Close" (`:208-216`).
- Add form (managers only): the picker from 6.3 scoped to the project's organization, excluding everyone already listed and the current user; a role select; a button "Add" (`:130-139`, `:278-303`).
- Roles (`:54-65`, `:339`): "Member" (wire value `use`, the default): "Can view the project and start chats in it." "Admin" (wire value `admin`): "Can edit the project, its instructions and skills, and manage access."
- Table "User or group" / "Role". The owner row shows an "Owner" badge. Other rows show a role select for managers or a role badge for viewers. The current user's own row is never editable. Each editable row has a menu (accessible name "Open menu for {name}") with "Remove" (`:176-183`, `:376-377`, `:400-448`).
- All three operations are `PATCH .../acl` with `{user_roles: {"<id>": "<role>"}}` or `{group_roles: {"<id>": "<role>"}}`; role `""` removes (`Q/chatProjects.ts:114-132`, `api.ts:3447-3456`, `AP/components/ProjectPage/ProjectDetailsPanel.tsx:196-200`). After it settles, the project list and the ACL are refetched, because a change can revoke the viewer's own admin (`Q/chatProjects.ts:133-144`).
- One change at a time: while one is pending every row control and the Add button are disabled (`:196`, `:247-248`, `:298`).
- Error alert: title is the server message or "Failed to change access."; on 403 the body is "You don't have permission to change access to this project." (`:140-152`).

### 7.10 Creating a chat inside a project

- The project page embeds the same new chat form as `/agents`, with the `project` prop set (`AP/AgentCreatePage/AgentCreatePage.tsx:426-436`, `AP/AgentCreatePage/AgentCreatePage.tsx:503-504`).
- Differences from the plain form (`AP/components/AgentCreateForm.tsx:300-310`):
  - The organization is locked to `project.organization_id`. The organization selector and the project selector are both hidden (`:340`, `:445-448`, `:930-935`).
  - If the user cannot create chats in that organization, the form shows the locked-organization denial from 1.2 instead of falling back to another organization (`:245-260`).
  - Draft text and draft attachments use per-project keys (`agents.empty-input:{projectId}`, `agents.persisted-attachments:{projectId}`) (`:271-278`, `:341`).
  - The organization, workspace and MCP server choices made here are not saved as the user's defaults (`:496-501`, `:508-518`, `:1103-1108`).
  - Project action skills render above the composer (`:1101`).
- The create request carries `project_id: project.id` (`:472`, `:783`, `AP/AgentCreatePage/AgentCreatePage.tsx:321`). Everything else is as in section 8.
- From the plain `/agents` form the user can also pick a project with the project selector (8.3); the request then carries that project's id.
- If creating fails on a project form, the project's skill list is refetched, because the message may have invoked a skill that was removed (`AP/AgentCreatePage/AgentCreatePage.tsx:275-287`).

## 8. New chat page

Route `/agents` (and `/agents/projects/:projectId`, see 7.10). Component `AgentCreatePage` with `AgentCreateForm`.

### 8.1 What loads

From the layout, on every Agents route:

| Data | Request | Citation |
|---|---|---|
| Chat list | `GET /api/v2/chats` (2.1) | `AP/AgentsPageLayout.tsx:190-192` |
| Watch stream | WebSocket `/api/v2/chats/watch` (2.3) | `AP/AgentsPageLayout.tsx:329-332` |
| Models of every organization (for row subtitles) | `GET /api/v2/organizations/{organization}/chats/models`, one per organization, stale after 30 s | `AP/AgentsPageLayout.tsx:194-196`, `Q/chats.ts:2916-2924` |
| Personal model overrides flag | `GET /api/v2/organizations/{organization}/members/me/chats/model-overrides` for the default organization, else the first | `AP/AgentsPageLayout.tsx:165-169`, `AP/AgentsPageLayout.tsx:197-199`, `api.ts:3862-3871` |
| Projects | `GET /api/experimental/chats/projects` | `AP/components/ChatsSidebar/ChatsSidebar.tsx:118-121` |

From the page and form:

| Data | Request | When | Citation |
|---|---|---|---|
| User's workspaces | `GET /api/v2/workspaces?q=owner:me&limit=0` | always | `AP/AgentCreatePage/AgentCreatePage.tsx:137`, `api.ts:1309-1315` |
| Organizations where the user may create chats | `GET /api/v2/organizations`, then `POST /api/v2/authcheck` with one check per organization: `{object: {resource_type: "chat", owner_id: "me", organization_id}, action: "create"}` | only when the deployment shows organizations | `AP/components/AgentCreateForm.tsx:374-381`, `Q/organizations.ts:308-326` |
| MCP servers of the effective organization | `GET /api/v2/organizations/{organization}/mcp-servers` | once an organization is known | `AP/components/AgentCreateForm.tsx:425-428`, `api.ts:386-387` |
| Models of the effective organization | `GET /api/v2/organizations/{organization}/chats/models` | once an organization is known | `AP/components/AgentCreateForm.tsx:519` |
| Personal model overrides of the effective organization | `GET /api/v2/organizations/{organization}/members/me/chats/model-overrides` | once an organization is known | `AP/components/AgentCreateForm.tsx:520-522` |
| Projects (for the project selector) | `GET /api/experimental/chats/projects` | plain form only | `AP/components/AgentCreateForm.tsx:448-452` |
| AI providers (for the admin setup notice) | `GET /api/v2/ai/providers` | only when the user has `editDeploymentConfig` | `AP/components/AgentCreateForm.tsx:535-538`, `AP/AgentCreatePage/AgentCreatePage.tsx:441`, `api.ts:351`, `api.ts:3145` |
| User preferences (send shortcut) | `GET /api/v2/users/me/preferences` | always | `AP/components/AgentChatInput.tsx:383`, `api.ts:1643-1645` |
| Project, in project mode | read from the projects list | project route | `AP/AgentCreatePage/AgentCreatePage.tsx:119-122` |

Whether the AI Gateway is enabled comes from page metadata, defaulting to enabled (`AP/AgentCreatePage/AgentCreatePage.tsx:136`, `site/src/hooks/useEmbeddedMetadata.ts:257-260`).

Each failed query shows its own error alert above the composer (`AP/components/AgentCreateForm.tsx:981-992`).

### 8.2 Organization selector

- Shown only when the deployment shows organizations, permissions have loaded, the form is not locked to a project, and the user may create chats in more than one organization (`AP/components/AgentCreateForm.tsx:930-931`).
- Effective organization, first match wins (`AP/components/AgentCreateForm.tsx:245-253`): the project's organization when locked; the user's selected organization when it is still permitted; the permitted organization flagged `is_default`; the first permitted organization; none.
- The initial selection is read from `localStorage` key `agents.selected-organization-id` and written back whenever it changes (not on a project form). A selection that is no longer permitted is cleared (`AP/components/AgentCreateForm.tsx:357-368`, `AP/components/AgentCreateForm.tsx:409-414`, `AP/components/AgentCreateForm.tsx:496-507`).
- Until permissions load, sending is disabled so a request cannot go to an organization the user may not use (`AP/components/AgentCreateForm.tsx:388-391`, `AP/components/AgentCreateForm.tsx:1050`).
- Control: a compact button showing the organization avatar and display name (accessible name "Organization: {name}"); a searchable list with placeholder "Find organization…" and empty text "No organizations found" (`AP/components/ChatElements/CompactOrgSelector.tsx:50-54`, `AP/components/ChatElements/CompactOrgSelector.tsx:87-92`).
- Changing the organization clears the workspace selection, the in-session MCP selection and the picked project (`AP/components/AgentCreateForm.tsx:479-495`, `AP/components/AgentCreateForm.tsx:671-675`, `AP/components/AgentCreateForm.tsx:1013-1016`).
- If attachments or queued workspace files exist, the change first asks: title "Change organization?", description "Changing organization will remove your current attachments.", buttons "Cancel" and "Continue" (`AP/components/AgentCreateForm.tsx:1006-1012`, `AP/components/AgentCreateForm.tsx:1130-1151`).

### 8.3 Project selector

- Shown on the plain form once the organization is settled and the user is not denied (`AP/components/AgentCreateForm.tsx:934-935`).
- Options: the user's projects whose `organization_id` equals the effective organization, because the server rejects a project from another organization (`AP/components/AgentCreateForm.tsx:457-461`).
- Button label: the project name, or "No project" (accessible name "Project: {label}"). The list has a search field (placeholder "Search…"), a first item "No project", then the projects, then a pinned footer button "New project". States: "Loading projects…", the load error or "Failed to load projects." with "Retry", "No projects found" (`AP/components/ChatElements/CompactProjectSelector.tsx:30`, `AP/components/ChatElements/CompactProjectSelector.tsx:86`, `AP/components/ChatElements/CompactProjectSelector.tsx:116-198`).
- The choice is never persisted, so a remembered choice cannot silently file later chats into a project (`AP/components/AgentCreateForm.tsx:445-447`, `AP/components/AgentCreateForm.tsx:455-456`).
- "New project" opens the dialog from 7.4 with the organization fixed to the effective organization; on success the new project becomes the selection (`AP/components/AgentCreateForm.tsx:1153-1186`).

### 8.4 Workspace attach picker

- Lives in the composer's plus menu as "Attach workspace" (`AP/components/AgentChatInput.tsx:1234-1287`). The other plus-menu rows on this page are "Attach file", the toggle "Plan first", and "MCP servers" when the organization has enabled servers (`AP/components/AgentChatInput.tsx:1206-1233`, `AP/components/AgentChatInput.tsx:258`, `AP/components/AgentChatInput.tsx:1288`).
- Options: the user's own workspaces from the one `owner:me` request, filtered client-side to the effective organization when the deployment shows organizations (`AP/components/AgentCreateForm.tsx:682-694`).
- List UI: search placeholder "Search workspaces...", empty text "No workspaces found", one row per workspace name, a check mark on the selected one. Choosing the selected workspace again deselects it (`AP/components/AgentChatInput.tsx:1515-1548`).
- Same-organization constraint: a workspace from a different organization than the chat is disabled with the tooltip "Chat and workspace must be in the same organization", unless it is the current selection, so a stale selection can still be cleared (`AP/components/AgentChatInput.tsx:1489-1494`, `AP/components/AgentChatInput.tsx:1521-1525`, `AP/components/AgentChatInput.tsx:1551-1561`).
- Persistence: `localStorage` key `agents.selected-workspace-id` (not on a project form). A stored id that is not in the filtered list is ignored for this session but not deleted (`AP/components/AgentCreateForm.tsx:350-356`, `AP/components/AgentCreateForm.tsx:508-518`, `AP/components/AgentCreateForm.tsx:696-701`).
- While the workspace list is still loading and a stored selection exists, Send is disabled, because the selection cannot be validated yet (`AP/components/AgentCreateForm.tsx:702-706`, `AP/components/AgentCreateForm.tsx:1053`).
- The picker itself is disabled while workspaces load, until the organization is settled, and while submitting (`AP/components/AgentChatInput.tsx:521-522`, `AP/components/AgentCreateForm.tsx:1112-1116`).

### 8.5 Default model resolution

Model options are the organization's models that are enabled, whose provider is enabled and available, sorted by provider label and then display name (`AP/utils/modelOptions.ts:229-295`).

Displayed model, first match wins (`AP/components/AgentCreateForm.tsx:546-583`):

1. The model the user picked in this session, if it is still an option.
2. The personal root override when it is set, in mode `model`, and that model is an option.
3. When the personal root override is in mode `chat_default`: the organization default (4), else the first option.
4. The organization's default model: the model with `is_default` in this organization, if it is an option (`AP/utils/modelOptions.ts:124-137`).
5. The first option.

`model_config_id` actually sent (`AP/components/AgentCreateForm.tsx:584-592`): the user's pick; else the root override model; else the displayed model; else the field is omitted.

Persistence of the last selection:

- NOT FOUND: persistence of the picked model on the new chat page. The pick is component state (`AP/components/AgentCreateForm.tsx:574-575`). Searched `AP/` for `localStorage` writes; none stores a model id for this page.
- Reasoning effort is persisted per model in `localStorage` key `agents.reasoning-effort.{modelId}` when the user changes it, including on project forms (`AP/utils/reasoningEffort.ts:1-29`, `AP/components/AgentCreateForm.tsx:731-739`).
- Effective reasoning effort, first valid wins: this session's pick for the model; the stored value when the model offers it; the root override's effort when the displayed model is the root override model; then the model's default effort; then the last effort the model offers. Nothing is sent when the model offers no efforts (`AP/components/AgentCreateForm.tsx:599-619`, `AP/utils/reasoningEffort.ts:31-50`).

Model selector placeholder: "Select model"; "Loading models..."; "Configure API keys" when models exist but need a personal key; "No models available"; "No models configured" (`AP/utils/modelOptions.ts:340-358`). When models exist but all need a personal key, a help line under the composer reads "Configure your API keys in settings to enable models." with "settings" linking to `/agents/settings/api-keys` (`AP/components/ModelSelectorHelp.tsx:16-36`).

Setup notice above the composer (`AP/components/AgentSetupNotice.tsx:18-34`, `AP/components/AgentSetupNotice.tsx:66-167`):

- AI Gateway disabled: "AI Gateway is disabled. Enable it in your deployment config to chat with Coder Agents."
- Non-admin with zero models: "AI models aren't available yet. Your admin is still getting things set up."
- Admin with no provider: "To chat with Coder Agents, set up a provider" plus " then add a model" when there are also no models; admin with a provider but no model: "To chat with Coder Agents, set up a model." (links go to `/ai/settings`).
- Only unsupported providers configured: "{names} is configured but not supported by Coder Agents. Ask your admin to add a supported provider." (or "are configured"; the admin variant ends "Add a supported provider to chat with Coder Agents.").

### 8.6 MCP server selection

- Default selection: enabled servers whose `availability` is `force_on` or `default_on` (`AP/utils/mcpSelection.ts:7-21`).
- A saved selection for the organization (`localStorage` key `agents.selected-mcp-server-ids.{organizationId}`, a JSON array of ids) wins over the default. It is filtered to currently enabled servers, and `force_on` servers are always added (`AP/utils/mcpSelection.ts:23-27`, `AP/utils/mcpSelection.ts:39-91`, `AP/components/AgentCreateForm.tsx:656-669`).
- Changes are saved for the organization, except on a project form (`AP/components/AgentCreateForm.tsx:1103-1108`).
- Send is disabled until the server list has loaded, so default-on servers are never dropped (`AP/components/AgentCreateForm.tsx:430-434`, `AP/components/AgentCreateForm.tsx:1055`).

### 8.7 Composer state and draft

- Placeholder: "Ask Coder to build, fix bugs, or explore your project..." (`AP/components/AgentCreateForm.tsx:1046`).
- The composer is disabled when any of these hold: a submit is running; the user is denied; organization permissions are not settled; attachment state has not been adopted for the organization; a stored workspace is not yet validated; personal overrides have not loaded; the MCP list has not loaded; there are no model options; the AI Gateway is disabled (`AP/components/AgentCreateForm.tsx:1047-1058`).
- Draft text is saved to `localStorage` key `agents.empty-input` on every change as the editor's serialized state (JSON with a `root` node), and removed when the content is blank. A legacy plain-string value is still read as text (`AP/components/AgentCreateForm.tsx:131-170`, `AP/utils/draftStorage.ts:40-58`).
- Uploaded attachment metadata is saved to `agents.persisted-attachments` as a JSON array of `{fileId, fileName, fileType, lastModified, organizationId}`; only entries for the current organization are restored (`AP/hooks/useFileAttachments.ts:22-34`, `AP/hooks/useFileAttachments.ts:37-58`).
- Pressing "New chat" while already on plain `/agents` clears the text draft (1.5).

NOT FOUND: suggested or starter prompts on the new chat page. Searched `AP/AgentCreatePage` and `AP/components/AgentCreateForm.tsx` for "suggest", "starter" and "example prompt".

Prompt deep link: `/agents?prompt=<text>` prefills the composer with the text and shows the warning "Use caution before running this prompt. Malicious content could trick Coder Agents into attempting harmful actions or sharing your data." until the user edits or sends. The parameter is removed from the URL on arrival, and the saved draft is neither read nor overwritten (`AP/AgentCreatePage/AgentCreatePage.tsx:61`, `AP/AgentCreatePage/AgentCreatePage.tsx:193-229`, `AP/AgentCreatePage/AgentCreatePage.tsx:258-266`, `AP/components/AgentCreateForm.tsx:101-115`, `AP/components/AgentCreateForm.tsx:1064-1070`).

### 8.8 Submitting the first prompt

Request: `POST /api/v2/chats` (`api.ts:3534-3539`). The body the UI builds (`AP/AgentCreatePage/AgentCreatePage.tsx:302-322`):

| Field | Value | Present when |
|---|---|---|
| `organization_id` | effective organization id | always |
| `content` | array of input parts in composer order: `{type: "text", text}`, `{type: "skill-invocation", skill_source, skill_name}`, `{type: "file-reference", file_name, start_line, end_line, content}`, then one `{type: "file", file_id}` per uploaded attachment | always; `[]` when workspace files must upload first (below) |
| `workspace_id` | selected workspace id | a workspace is selected |
| `mcp_server_ids` | selected server ids | the selection is not empty |
| `plan_mode` | `"plan"` | "Plan first" is on |
| `client_type` | `"ui"` | always |
| `model_config_id` | see 8.5 | a model resolved |
| `reasoning_effort` | see 8.5 | an effort resolved |
| `project_id` | project id | project form, or a project was picked |

Content building rules: text parts that are blank are skipped; if the composer produced no parts but the message has text, a single text part is sent (`AP/utils/chatInputContent.ts:52-108`). Attachments whose upload failed are skipped, with a warning toast "{n} attachment could not be sent (upload failed)" (plural "attachments") (`AP/components/AgentCreateForm.tsx:869-883`).

Sequence (`AP/components/AgentCreateForm.tsx:769-794`, `AP/components/AgentCreateForm.tsx:857-902`):

1. The saved draft key is removed and draft saving is paused.
2. The composer locks until navigation.
3. `POST /api/v2/chats`.
4. On success: chat lists, chats-by-workspace and searches are invalidated (`Q/chats.ts:2404-2412`), attachments are cleared, and the app navigates to `/agents/{newChat.id}`, keeping the query string without the deep link parameters (`AP/AgentCreatePage/AgentCreatePage.tsx:401-404`).
5. On failure: the composer unlocks with its text and attachments intact, draft saving resumes, and the error shows above the composer. Special cases: a 403 with a hook-denied body shows as an info alert with the server message; a 502 hook dispatch failure shows a titled error with message and detail (`AP/components/AgentCreateForm.tsx:952-980`, `AP/components/AgentCreateForm.tsx:894-899`).

Deferred workspace file uploads. Some file types are uploaded into the chat's workspace instead of as chat attachments. On this page no chat exists yet, so they queue locally (`AP/components/AgentCreateForm.tsx:796-806`). They can only be queued when the selected workspace has a connected root agent; otherwise attaching shows "This file type is uploaded into the chat's workspace. Select a running workspace, then try again." (`AP/components/AgentCreateForm.tsx:74-75`, `AP/components/AgentCreateForm.tsx:748-755`, `AP/components/AgentCreateForm.tsx:861-864`). With queued files the sequence becomes (`AP/AgentCreatePage/AgentCreatePage.tsx:308-399`):

1. `POST /api/v2/chats` with `content: []`.
2. Upload each file with `POST /api/v2/chats/{chat}/workspace-files` (`api.ts:3243-3250`).
3. Any upload failure: archive the empty chat (`PATCH /api/v2/chats/{chat}` `{archived: true}`), toast "Failed to upload files to the workspace." or "{n} file failed to upload to the workspace. Remove or retry the failed files, then send again." (plural "files"), and stay on the composer.
4. Otherwise send the first message with `POST /api/v2/chats/{chat}/messages` (`api.ts:3555-3560`) carrying the content plus one workspace file reference part per upload, and the same `mcp_server_ids`, `plan_mode`, `model_config_id`, `reasoning_effort`.
5. If that send fails, archive the chat. If the archive returns 409, the message did land, so navigate as on success. Otherwise toast "Failed to send the message." and stay.
6. A failed cleanup archive toasts "Failed to clean up the unused chat." (`AP/AgentCreatePage/AgentCreatePage.tsx:143-170`).

### 8.9 Header controls on this page

Desktop: two icon buttons in the page header. Chime: tooltip "Disable completion sound" or "Enable completion sound", stored in `localStorage` key `agents.chime-on-completion`, default off (`AP/components/ChimeButton.tsx:25-39`, `AP/utils/chime.ts:4-23`). Notifications: tooltip "Disable notifications" or "Enable notifications", shown only when web push is available; failure toast "Failed to enable notifications." or "Failed to disable notifications." (`AP/components/WebPushButton.tsx:20-22`, `AP/components/WebPushButton.tsx:32-49`, `AP/AgentCreatePage/AgentCreatePage.tsx:413-424`). Mobile: the same toggles are in the "More options" menu (1.4).

## 9. Settings

Entry: the gear in the sidebar header (desktop) or "Settings" in the mobile "More options" menu. Both navigate to `/agents/settings` and pass the previous location so the back arrow (accessible name "Back to agents") returns there, else to `/agents` (`AP/components/ChatsSidebar/chats/ChatsPanel.tsx:518-523`, `AP/components/AgentPageHeader.tsx:180-188`, `AP/components/ChatsSidebar/settings/SettingsPanel.tsx:51-61`).

The sidebar swaps to a settings navigation titled "Settings" (`AP/components/ChatsSidebar/settings/SettingsPanel.tsx:48-50`). Items, in order (`AP/components/ChatsSidebar/settings/SettingsPanel.tsx:76-131`):

| Item | Route | Shown when |
|---|---|---|
| "General" | `/agents/settings/general` (also the index) | always |
| "Agents" | `/agents/settings/user-agents` | the personal model overrides response has `enabled: true` (`AP/AgentsPageLayout.tsx:563-565`) |
| "Skills" | `/agents/settings/skills` | always |
| "MCP connections" | `/agents/settings/mcp-connections` | always |
| "Compaction" | `/agents/settings/compaction` | always |
| "Secrets (API keys)" | `/agents/settings/api-keys` | the user has `editDeploymentConfig`, or is already on that section, or the user's provider key list is not empty (`AP/components/ChatsSidebar/ChatsSidebar.tsx:235-241`) |
| "Manage agents" (opens `/ai/settings/coder-agents`, outside the app's scope) | external | the user has `editDeploymentConfig` or any model-config permission (`AP/AgentsPageLayout.tsx:171`, `site/src/modules/permissions/index.ts:37-45`) |

### 9.1 General

Page heading "General", description "Personal preferences for your chat experience." (`AP/AgentSettingsPage/AgentSettingsGeneralPage/AgentSettingsGeneralPageView.tsx:54-57`). Controls in order (`AgentSettingsGeneralPageView.tsx:58-78`):

| Control | Label and help text | Values and default | Stored | Read | Write | Validation, feedback |
|---|---|---|---|---|---|---|
| Personal instructions (multi-line text) | "Personal instructions". "Applied to all your conversations. Only visible to you." Placeholder "Additional behavior, style, and tone preferences". | free text, default empty | server | `GET /api/v2/chats/config/user-prompt` | `PUT /api/v2/chats/config/user-prompt` body `{custom_prompt}` | Buttons "Clear" (empties the field, still needs Save) and "Save" appear when the text differs from the saved value. After a save a temporary saved indicator shows for 2.5 s. Loading text "Loading personal instructions...". Failure text "Failed to save personal instructions." NOT FOUND: a length limit in the UI. (`AP/components/PersonalInstructionsSettings.tsx:51-71`, `PersonalInstructionsSettings.tsx:84-146`, `api.ts:3976-3991`, `site/src/components/TemporarySavedState/TemporarySavedState.tsx:4-5`) |
| Chat layout (switch, accessible name "Full-width chat") | "Chat layout". "Use full-width layout for agent chat messages, removing the default max-width constraint." | on or off, default off | `localStorage` `agents.chat-full-width` = `"true"` or `"false"` | local | local | Applies immediately. (`AP/components/ChatFullWidthSettings.tsx:9-21`, `AP/hooks/useChatFullWidth.ts:4`, `AP/hooks/useChatFullWidth.ts:28-30`, `AP/hooks/useChatFullWidth.ts:48-49`) |
| Keyboard shortcuts (switch, accessible name "Require Cmd/Ctrl+Enter to send messages") | "Keyboard shortcuts". "Require Cmd/Ctrl+Enter to send agent messages. When enabled, Enter inserts a newline instead." | `enter` (default) or `modifier_enter` | server, user preferences | `GET /api/v2/users/me/preferences` field `agent_chat_send_shortcut` | `PUT /api/v2/users/me/preferences` body `{agent_chat_send_shortcut}` | Disabled while loading or saving. Failure: "Failed to save your keyboard shortcut preference." On a coarse (touch) pointer plain Enter never sends, whatever the setting. (`AP/components/ChatSendShortcutSettings.tsx:18-53`, `AP/utils/agentChatSendShortcut.ts:3-18`, `api.ts:1643-1652`) |
| Thinking display (select) | "Thinking display". "How thinking blocks should be displayed by default. 'Auto' fully expands during streaming, then auto-collapses when done. 'Preview' auto-expands with a height constraint during streaming. 'Always expanded' shows full content. 'Always collapsed' keeps them collapsed." | "Auto" (`auto`, default), "Preview" (`preview`), "Always expanded" (`always_expanded`), "Always collapsed" (`always_collapsed`) | server, user preferences | same GET, field `thinking_display_mode` | same PUT, body `{thinking_display_mode}` | Failure: "Failed to save your thinking display preference." (`AP/components/DisplayModeSettings.tsx:23-28`, `DisplayModeSettings.tsx:100-115`) |
| Shell output display (select) | "Shell output display". "How shell command output should be displayed by default. 'Auto' opens running commands and completed commands with output, then keeps empty output collapsed. 'Always expanded' opens shell output by default. 'Always collapsed' keeps it collapsed." | "Auto" (`auto`, default), "Always expanded", "Always collapsed" | server, user preferences | field `shell_tool_display_mode` | body `{shell_tool_display_mode}` | Failure: "Failed to save your shell output display preference." (`DisplayModeSettings.tsx:30-34`, `DisplayModeSettings.tsx:117-132`) |
| Code diff display (select) | "Code diff display". "Controls how code edit diffs appear. 'Auto' starts single-file writes collapsed and opens multi-file edits with a height-constrained preview. 'Always expanded' opens diffs by default; 'Always collapsed' keeps them collapsed." | same three, default `auto` | server, user preferences | field `code_diff_display_mode` | body `{code_diff_display_mode}` | Failure: "Failed to save your code diff display preference." (`DisplayModeSettings.tsx:134-149`) |
| Collapse assistant steps (switch) | "Collapse assistant steps". "Collapse each turn's steps into a single row showing how long the agent worked. Answers and questions stay visible." | on or off, default off | server, user preferences | field `collapse_assistant_steps` | body `{collapse_assistant_steps}` | Failure: "Failed to load your collapse assistant steps preference." or "Failed to save your collapse assistant steps preference." (`AP/components/CollapseAssistantStepsSettings.tsx:17-43`) |
| Record debug logs for my chats (switch, accessible name "Enable personal chat debug logging") | "Record debug logs for my chats". "Save a detailed trace of your chats: each turn plus the raw API requests and responses sent to the model provider. Useful for troubleshooting unexpected model behavior." When forced: "An administrator has enabled debug logging for every chat in this deployment, so this toggle is locked on." | on or off | server | `GET /api/v2/chats/config/user-debug-logging` | `PUT /api/v2/chats/config/user-debug-logging` body `{debug_logging_enabled}` | Hidden entirely unless the response has `user_toggle_allowed`. Locked on when `forced_by_deployment`. Failure: "Failed to save your chat debug logging preference." (`AP/components/UserChatDebugLoggingSettings.tsx:25-65`, `api.ts:3848-3861`) |

The preference selects and switches send only the changed field, and refetch preferences on success (`site/src/api/queries/users.ts:425-439`).

### 9.2 Agents (personal model overrides)

Heading "Agents", description "Choose personal model defaults for root agents and delegated agents." (`AP/AgentSettingsPage/AgentSettingsUserAgentsPage/AgentSettingsUserAgentsPageView.tsx:67-70`).

- Organization picker: shown when the user has more than one organization. The choice is kept in the URL as `?org={organization name}`; default is the default organization, else the first (`AgentSettingsUserAgentsPageView.tsx:71-84`, `AP/AgentSettingsPage/AgentSettingsUserAgentsPage/AgentSettingsUserAgentsPage.tsx:54-62`, `site/src/pages/AISettingsPage/ModelsPage/organizationModels.tsx:13`, `organizationModels.tsx:58-77`).
- Read: `GET /api/v2/organizations/{organization}/members/me/chats/model-overrides` and `GET /api/v2/organizations/{organization}/chats/models` (`AgentSettingsUserAgentsPage.tsx:65-68`).
- Three rows, each a model selector plus a "Save" button (`AgentSettingsUserAgentsPageView.tsx:36`, `AP/components/PersonalModelOverrideRow.tsx:51-69`):

| Context | Title | Description | Default mode | Non-model options |
|---|---|---|---|---|
| `root` | "Root agent model" | "Choose the model behavior for new root agents." | `chat_default` | "Chat default: {the organization default model's name, or "Model definition default"}" |
| `general` | "General subagent model" | "Choose the model behavior for delegated agents with write capabilities." | `deployment_default` | "Organization default: {model name, or "Chat default fallback", or "Loading organization default"}" and "Chat default: Your current chat model" |
| `explore` | "Explore subagent model" | "Choose the model behavior for read-only Explore subagents." | `deployment_default` | same as general |

  (`AP/components/PersonalModelOverrideRow.tsx:71-75`, `PersonalModelOverrideRow.tsx:133-166`, `PersonalModelOverrideRow.tsx:210-224`)
- The selector lists those default options under a "Defaults" group, then the organization's model options. Choosing a model also picks a reasoning effort (the model's default, else its last offered effort), which can be changed in the selector (`PersonalModelOverrideRow.tsx:261-305`).
- Save: `PUT /api/v2/organizations/{organization}/members/me/chats/model-overrides/{context}` with `{mode: "model", model_config_id, reasoning_effort?}` or `{mode: "chat_default" | "deployment_default", model_config_id: ""}` (`PersonalModelOverrideRow.tsx:99-112`, `api.ts:3873-3883`).
- Save is enabled only when the row changed, and for mode `model` only when a model that is currently an option is selected (`PersonalModelOverrideRow.tsx:207-209`, `PersonalModelOverrideRow.tsx:251-255`).
- Toasts: "{Title} saved successfully." or "Failed to save {Title}."; with more than one organization: "{Title} for "{organization}" saved successfully." and "Failed to save {Title} for "{organization}"." (`AgentSettingsUserAgentsPage.tsx:23-50`, `AgentSettingsUserAgentsPage.tsx:71-98`).
- Notices: when the response has `enabled: false`: "Personal model overrides are disabled by an administrator. Saved values are shown for reference, but changes cannot be saved." (all rows disabled). No organization: "You do not have access to any organizations. Personal model overrides cannot be changed." No models: "The selected organization has no available chat models. Default options can still be saved. Ask an organization administrator to add and enable a model before you choose a specific model." Saved model no longer available: "The saved model is unavailable and will be ignored until you choose a valid model override." (`AgentSettingsUserAgentsPageView.tsx:55-63`, `AgentSettingsUserAgentsPageView.tsx:99-123`, `PersonalModelOverrideRow.tsx:312-316`).
- Stored on the server. The root override feeds the new chat default (8.5).

### 9.3 Skills

Two parts (`AP/AgentSettingsPage/AgentSettingsSkillsPage/AgentSettingsSkillsPage.tsx:128-207`).

Personal skills. Title "Personal skills". Description: "Reusable instructions your agents can pick when they need specialized guidance. Personal skills hold a single SKILL.md file. For richer skills with supporting files, add them to your repo under `.agents/skills/` or load them from a workspace." (`AgentSettingsSkillsPage.tsx:130-144`).

- Endpoints: list `GET /api/experimental/users/me/skills`; one `GET .../skills/{name}`; create `POST .../skills` with `{content}`; update `PATCH .../skills/{name}` with `{content}` or `{enabled}`; delete `DELETE .../skills/{name}` (`api.ts:359-362`, `api.ts:3993-4035`, `Q/userSkills.ts:10-64`, `AP/components/SkillsTable.tsx:262`, `AP/components/SkillsTable.tsx:296-299`).
- Header buttons: "Export all" (downloads a zip `personal-skills.zip` with `{name}/SKILL.md` per skill; disabled when there are none) and "Add skill" (disabled at the limit) (`AP/components/SkillsTableView.tsx:284-313`, `AP/components/SkillsTable.tsx:73-90`).
- Limit: 100 skills. At the limit a warning shows: "You have reached the limit of 100 personal skills. Delete a skill before creating another one." (`AP/utils/skills.ts:35`, `AP/components/SkillsTableView.tsx:449-456`).
- Table columns "Name", "Description", "Enabled", "Updated" (`SkillsTableView.tsx:460-473`). Empty: "No personal skills yet" with "Create a personal skill to save reusable agent guidance for your workflows." and "Add skill". Load failure: "Failed to load personal skills" with a retry button (`SkillsTableView.tsx:338-358`, `AgentSettingsSkillsPage.tsx:137-138`).
- Row: name, description or "No description", an enabled switch (accessible name "Enable {name}"; `PATCH` `{enabled}`; failure toast "Failed to update {name}."), the update time, and a menu "Download" (saves `{name}.md`), "Edit", "Delete…" (`SkillsTableView.tsx:360-436`, `AP/components/SkillEnabledSwitch.tsx:21-59`, `AP/components/SkillsTable.tsx:61-71`).
- Editor dialog. Title "Create personal skill" or "Edit personal skill". Description: "Personal skills are available to your agents and stored as a single SKILL.md file with frontmatter. For richer skills with supporting files, add them to your repo under `.agents/skills/` or load them from a workspace." Buttons "Cancel" and "Create skill" or "Save skill" (`AP/components/SkillEditor.tsx:725-728`, `SkillEditor.tsx:789-794`, `AgentSettingsSkillsPage.tsx:139-140`). Fields (`SkillEditor.tsx:754-760`):

| Field | Label, placeholder, hint | Validation | Citation |
|---|---|---|---|
| Import | "Import from SKILL.md". "Upload or paste a full SKILL.md file with frontmatter to auto-fill the fields below." Buttons "Upload file", "Clear", "Import". | File at most 64 KiB, else "File is too large". Must start with a `---` frontmatter block with a string `name` and a non-empty body. Errors: "Could not parse SKILL.md", "File is empty", "Could not read file". Success: "Imported SKILL.md". On edit, the name is kept and only description and body are replaced. | `SkillEditor.tsx:268-357`, `SkillEditor.tsx:383-451`, `AP/utils/skills.ts:177-221` |
| Name | "Name", placeholder "review-database-query". Hint: "Use lowercase letters, numbers, and hyphens. Names cannot be changed after creation." Read-only on edit. | Required: "Name is required." Pattern `^[a-z0-9]+(?:-[a-z0-9]+)*$` and at most 256 bytes: "Use kebab-case with lowercase letters, numbers, and single hyphens, up to 256 bytes." Unique among loaded skills on create: "A skill with this name already exists." | `SkillEditor.tsx:115-132`, `SkillEditor.tsx:463-485`, `AP/utils/skills.ts:33`, `AP/utils/skills.ts:37`, `AP/utils/skills.ts:294-296` |
| Description | "Description", placeholder "When to use this skill" | At most 4096 bytes: "Description must be 4096 bytes or smaller." | `SkillEditor.tsx:133-137`, `SkillEditor.tsx:513-520`, `AP/utils/skills.ts:34` |
| Body | "Body", placeholder "Describe when and how agents should use this skill." A meter reads "{size} of {limit} used." | Required: "Body is required." The whole generated SKILL.md must be at most 64 KiB: "Skill content must be {limit} or smaller." | `SkillEditor.tsx:138-159`, `SkillEditor.tsx:544-589`, `AP/utils/skills.ts:32` |

- The request `content` is the generated file: `---`, `name: {name}`, optional `description: "{description}"`, `---`, then the body (`AP/utils/skills.ts:278-289`).
- Toasts: "Personal skill created.", "Personal skill saved.", "Personal skill deleted."; if the skill was deleted elsewhere during an edit: "That personal skill was deleted while you were editing it." (`AP/components/SkillsTable.tsx:145`, `SkillsTable.tsx:161-165`, `SkillsTable.tsx:190`).
- Save error fallbacks by status: 400 "Skill content is invalid."; 403 "You do not have permission to manage personal skills."; 404 "That personal skill was not found."; 409 "A skill with that name already exists."; otherwise "Failed to create personal skill." or "Failed to save personal skill." (`AP/components/SkillsTable.tsx:34-59`, `SkillsTable.tsx:249-253`, `SkillsTable.tsx:280-284`).
- Delete confirmation: title "Delete skill"; text "Delete {name}? Agents will no longer be able to use this skill. This action cannot be undone."; confirm button "Delete skill" (`AP/components/SkillsTableView.tsx:222-247`).

Organization skills. Section "From your organizations": "Organization skills your agents can use in chats that belong to that organization. Members get the skills shared with them. Site owners, organization admins, and auditors get every enabled skill." (`AgentSettingsSkillsPage.tsx:147-149`).

- Shown only for organizations the user is a member of that have at least one enabled skill (or whose list is still loading or failed). An organization picker appears in the header; default is the default organization, else the first shown (`AgentSettingsSkillsPage.tsx:53-84`, `AgentSettingsSkillsPage.tsx:150-163`).
- Endpoints: `GET /api/experimental/organizations/{organization}/skills` and `GET /api/experimental/organizations/{organization}/members/me/skill-preferences` (`api.ts:363-375`, `api.ts:4138-4147`).
- The table is read-only (menu: "Download", "View") and lists enabled skills only (`AgentSettingsSkillsPage.tsx:176-190`, `AP/components/SkillsTableView.tsx:418-420`).
- When the preferences response has `members_can_disable_skills`:
  - A master switch "Use organization skills in my chats": "Turn this off to hide every skill from this organization in your chats, including skills added later. Your choices for individual skills are kept and apply again when you turn this back on." Write: `PATCH .../skill-preferences` with `{all_skills_disabled: bool}`. Failure toast "Failed to update your organization skills." (`AP/components/OrganizationSkillsMasterSwitch.tsx:25-67`).
  - A per-skill switch (accessible name "Use {name} in my chats"), locked while the master switch is off. Write: `PATCH .../skill-preferences` with `{skills: {"<skillId>": bool}}`. Failure toast "Failed to update {name}." (`AP/components/OrganizationSkillPreferenceSwitch.tsx:26-48`).
  - Writes run one at a time, and each response replaces the cached preferences (`Q/organizationSkills.ts:185-202`).
- Table description, by state: "Skills available to you. Turn off the ones you do not want in your chats. Ask an organization admin to change the skill content."; or "Read-only skills available to you. Ask an organization admin to change them."; or, before preferences load, "Skills available to you. Ask an organization admin to change the skill content." (`AgentSettingsSkillsPage.tsx:116-126`).

### 9.4 MCP connections

Heading "MCP connections": "Sign in to the MCP servers your organization offers. Connected servers appear in the chat's + menu under MCP servers, where you turn them on for each chat." (`AP/AgentSettingsPage/AgentSettingsMCPConnectionsPage/AgentSettingsMCPConnectionsPageView.tsx:350-353`).

- Organization picker over the organizations the user is a member of; initial choice is the organization passed in navigation state, else the default, else the first. The choice is not persisted (`AP/AgentSettingsPage/AgentSettingsMCPConnectionsPage/AgentSettingsMCPConnectionsPage.tsx:29-56`).
- Read: `GET /api/v2/organizations/{organization}/mcp-servers` (`AgentSettingsMCPConnectionsPage.tsx:62-65`, `api.ts:386-387`).
- "Added connectors": "Servers you've connected, plus ones that need no sign-in. They appear in the chat's + menu." A table of enabled servers that are either OAuth2 and connected, or not OAuth2. Badge "{added} of {enabled}". Per row: "Disconnect" for OAuth2 servers, or the text "No auth required" (`AgentSettingsMCPConnectionsPageView.tsx:52-74`, `AgentSettingsMCPConnectionsPageView.tsx:209-229`, `AgentSettingsMCPConnectionsPageView.tsx:325-332`).
- "Available connectors": "Servers your organization offers. Connect to one to add it to chat." Cards for enabled OAuth2 servers the user has not signed in to, each with a "Connect" button ("Connecting" while in progress; all Connect buttons are disabled meanwhile) (`AgentSettingsMCPConnectionsPageView.tsx:116-155`, `AgentSettingsMCPConnectionsPageView.tsx:274-279`, `AP/components/mcpMenuServers.ts:3-5`).
- Empty messages: "Connect a server below to add it to chat", "You are not a member of any organization", "No MCP servers in {organization}" (`AgentSettingsMCPConnectionsPageView.tsx:335-340`).
- Connect: the web opens a popup window at `/api/v2/organizations/{organization}/mcp-servers/{server}/oauth2/connect` and waits for a same-origin `postMessage` of `{type: "mcp-oauth2-complete", serverID}` from the callback page. It then refetches the server lists and toasts "Connected {display name}." (`AP/hooks/useMCPOAuthFlow.ts:58-70`, `AP/hooks/useMCPOAuthFlow.ts:92-102`, `api.ts:394-395`, `AgentSettingsMCPConnectionsPage.tsx:68-78`). INFERRED: a native client cannot receive that `postMessage`; it needs an in-app browser session for the connect URL and a refetch of the server list when the session ends. The completion signal for a native client is outside what the web code defines.
- Disconnect: confirmation titled "Disconnect {display name}?" with "This removes your credentials for this MCP server from Coder. You can authenticate again later." and a "Disconnect" button. Call: `DELETE /api/v2/mcp/servers/{server}/oauth2/disconnect`. Success toast "Disconnected {name}." (a warning toast with the same title and the server's `token_revocation_error` as description when present). Failure toast: server message or "Failed to disconnect {name}." (`AgentSettingsMCPConnectionsPageView.tsx:398-407`, `AgentSettingsMCPConnectionsPage.tsx:85-105`, `api.ts:396-397`, `api.ts:4353-4361`).
- Stored on the server.

### 9.5 Compaction

Heading "Compaction": "Customize when conversations with models are automatically compacted." Sub-heading "Context compaction": "Control when conversation context is automatically summarized for each model." followed by either "Setting 100% turns off automatic compaction for that model." or, when an organization override may exist, "Setting 100% turns off that model's own compaction threshold. An organization override may still compact chats with that model." (`AP/AgentSettingsPage/AgentSettingsCompactionPage/AgentSettingsCompactionPageView.tsx:50-51`, `AP/components/UserCompactionThresholdSettings.tsx:110-120`).

- Reads: models of every organization (`GET /api/v2/organizations/{organization}/chats/models`); the user's thresholds (`GET /api/v2/chats/config/user-compaction-thresholds`); the user's provider key list (`GET /api/v2/users/me/ai-provider-keys`, for provider names and icons); and each organization's model overrides (`GET /api/v2/organizations/{organization}/chats/model-overrides`) (`AP/AgentSettingsPage/AgentSettingsCompactionPage/AgentSettingsCompactionPage.tsx:21-30`, `api.ts:3781`, `api.ts:4162-4169`).
- An organization picker appears when more than one organization has enabled models; default is the default organization (`AP/components/UserCompactionThresholdSettings.tsx:540-553`, `UserCompactionThresholdSettings.tsx:686-703`).
- Table "Compaction thresholds", one row per enabled model, columns "Model", "Context", "Default", "Threshold", "Effective" (`UserCompactionThresholdSettings.tsx:705-714`):
  - Context: "{context limit} tokens" or "Unknown", and "Compacts at ~{tokens}" when a trigger point falls inside the window (`UserCompactionThresholdSettings.tsx:142-157`).
  - Default: the model's `compression_threshold` percent (`UserCompactionThresholdSettings.tsx:374-376`).
  - Threshold: a numeric text field with a "%" suffix, placeholder the model default, at most 3 characters. Valid input is a whole number from 0 to 100; otherwise the tooltip and live region say "Enter a whole number between 0 and 100." (`UserCompactionThresholdSettings.tsx:80-92`, `UserCompactionThresholdSettings.tsx:391-424`, `UserCompactionThresholdSettings.tsx:485-489`). Typing 100 shows a warning tooltip, by case: "Setting 100% turns off automatic compaction for this model."; or "Setting 100% turns off this model's own compaction threshold. Chats still compact at about {p}% of this model's window, set by the organization override."; or "Setting 100% turns off this model's own compaction threshold. An organization override may still compact chats with this model." (`UserCompactionThresholdSettings.tsx:316-326`).
  - When the draft differs from the saved override: buttons "Save" and "Cancel". After a save, a temporary saved indicator (`UserCompactionThresholdSettings.tsx:452-482`).
  - A reset icon button, shown only when an override exists, tooltip "Reset to default ({default}%)" (`UserCompactionThresholdSettings.tsx:426-450`).
  - Effective: the percent, or "Off" at 100 or above, or the organization override's value with a help popover titled "Organization override" (`UserCompactionThresholdSettings.tsx:177-250`).
- Save: `PUT /api/v2/chats/config/user-compaction-thresholds/{modelConfigId}` with `{threshold_percent}`. Reset: `DELETE` on the same path. Both refetch the thresholds (`AP/AgentSettingsPage/AgentSettingsCompactionPage/AgentSettingsCompactionPage.tsx:38-45`, `api.ts:4170-4186`, `Q/chats.ts:2878-2899`).
- Row errors: server message or "Failed to save compaction threshold." or "Failed to reset compaction threshold." under the model name (`UserCompactionThresholdSettings.tsx:594-641`).
- Empty table: "No enabled chat models" with "An administrator must configure chat models before compaction thresholds can be set." (`UserCompactionThresholdSettings.tsx:718-722`).
- Leaving the page with unsaved drafts prompts an unsaved-changes dialog (`UserCompactionThresholdSettings.tsx:643-647`, `UserCompactionThresholdSettings.tsx:764-768`).
- Stored on the server.

### 9.6 Secrets (API keys)

Heading "Secrets (API keys)": "Add a personal API key for each provider. Your personal key takes precedence over the shared deployment key when both are available." (`AP/AgentSettingsPage/AgentSettingsAPIKeysPage/AgentSettingsAPIKeysPageView.tsx:276-279`).

- Read: `GET /api/v2/users/me/ai-provider-keys`, plus models of every organization for the "Enabled models" chips (`AP/AgentSettingsPage/AgentSettingsAPIKeysPage/AgentSettingsAPIKeysPage.tsx:8-12`, `api.ts:384-385`, `api.ts:3720-3727`, `Q/chats.ts:2932-2947`).
- Empty: "No providers allow personal API keys." with "Ask your administrator to enable personal API keys for at least one provider." (`AgentSettingsAPIKeysPageView.tsx:284-288`).
- One panel per provider: the provider name, a status badge, an optional note, a password field "API key" (placeholder "sk-..."), a "Save" button, and a "Remove" button when a personal key exists (`AgentSettingsAPIKeysPageView.tsx:178-229`). Status (`AgentSettingsAPIKeysPageView.tsx:30-61`):

| Condition, first match | Badge | Note |
|---|---|---|
| `byok_enabled` is false | "User keys disabled" | "Personal API keys are disabled by your admin." (field and Save disabled) |
| a personal key is saved | "Key saved" | none |
| a shared deployment key exists | "Shared key" | "The shared deployment key is being used. Add a personal key to use your own." |
| otherwise | "No key" | "You must add a personal API key to use this provider." |

- When a key is saved the field shows 16 bullet characters; focusing the field clears them. The saved key is never returned to the client (`AgentSettingsAPIKeysPageView.tsx:22`, `AgentSettingsAPIKeysPageView.tsx:85-88`, `AgentSettingsAPIKeysPageView.tsx:128-132`).
- Save: `PUT /api/v2/users/me/ai-provider-keys/{providerId}` with `{api_key}` (trimmed). Enabled only when the field holds a new non-empty value. Toasts "API key saved." or the server message or "Error saving API key." (`AgentSettingsAPIKeysPageView.tsx:89-124`, `api.ts:3729-3739`).
- Remove: confirmation titled "Remove API key" with "Requests will fall back to the shared deployment key for this provider." or "You will need to add a new key before you can use this provider again.", button "Remove". Call: `DELETE /api/v2/users/me/ai-provider-keys/{providerId}`. Toasts "API key removed." or "Error removing API key." (`AgentSettingsAPIKeysPageView.tsx:134-149`, `AgentSettingsAPIKeysPageView.tsx:241-250`, `api.ts:3741-3746`).
- Both writes refetch the provider key list and all model lists (`Q/chats.ts:2954-2978`).
- "Enabled models": the enabled models of that provider as chips, or "No enabled models configured.", or "Enabled models are temporarily unavailable." (`AgentSettingsAPIKeysPageView.tsx:151-176`, `AgentSettingsAPIKeysPageView.tsx:231-239`).
- Stored on the server.

### 9.7 Settings that live outside the settings pages

- Completion chime and browser notifications: toggles in the page header (8.9). The chime is `localStorage` only.
- Sidebar filters and grouping: URL only (2.7).

### 9.8 Admin sections under `/ai/settings` (out of scope for the iOS app; listed so the maintainer knows they exist)

Sidebar: `site/src/modules/management/AISettingsSidebarView.tsx:134-214`. Routes: `site/src/router.tsx:774-819`.

| Name | Route | One line | Citation |
|---|---|---|---|
| AI Governance | `/ai/settings/governance` | Deployment AI governance settings; shown with `viewDeploymentConfig`. | `AISettingsSidebarView.tsx:137-141`, `site/src/router.tsx:775-777` |
| Spend | `/ai/settings/spend` | "Monitor total and per-user AI Gateway spend for the selected organization." | `AISettingsSidebarView.tsx:142-144`, `site/src/pages/AISettingsPage/SpendPage/SpendPageView.tsx:60-63` |
| AI Gateway keys | `/ai/settings/gateway-keys` | "Keys authenticate standalone AI Gateway replicas to this deployment." | `AISettingsSidebarView.tsx:145-149`, `site/src/pages/AISettingsPage/GatewayKeysPage/GatewayKeysPageView.tsx:57-60` |
| Providers | `/ai/settings/providers` (plus `add`, `:providerId`) | Connect model providers such as OpenAI, Anthropic or Amazon Bedrock. | `AISettingsSidebarView.tsx:150-154`, `site/src/pages/AISettingsPage/ProvidersPage/ProvidersPageView.tsx:86-89` |
| Models | `/ai/settings/models` (plus `add`, `:modelId`) | "Choose which models from your configured providers are available for users to select. You can set a default and adjust context limits." | `AISettingsSidebarView.tsx:155-158`, `site/src/pages/AISettingsPage/ModelsPage/ModelsPageView.tsx:284-287` |
| Coder Agents | `/ai/settings/coder-agents` | "Configure organization model choices and deployment-wide Coder Agents capabilities." Target of "Manage agents". | `AISettingsSidebarView.tsx:159-161`, `site/src/pages/AISettingsPage/CoderAgentsPage/CoderAgentsPageView.tsx:77-81` |
| MCP servers | `/ai/settings/mcp-servers` (plus `add`, `:serverId`) | "Configure external MCP servers that provide additional tools for Coder Agents." | `AISettingsSidebarView.tsx:164`, `site/src/pages/AISettingsPage/MCPServersPage/MCPServersPageView.tsx:100-103` |
| Templates | `/ai/settings/templates` | "Choose which templates Coder Agents can use to create workspaces." | `AISettingsSidebarView.tsx:165-167`, `site/src/pages/AISettingsPage/TemplatesPage/TemplatesPageView.tsx:122-123` |
| Instructions | `/ai/settings/instructions` | "Control the instructions Coder Agents adds to chats." (deployment and per organization) | `AISettingsSidebarView.tsx:168`, `site/src/pages/AISettingsPage/InstructionsPage/InstructionsPageView.tsx:64-67` |
| Skills | `/ai/settings/skills` | Organization skills administration; shown with `viewAnyOrganizationSkills`. | `AISettingsSidebarView.tsx:169-171`, `site/src/pages/AISettingsPage/SkillsPage/SkillsPage.tsx:60` |
| Lifecycle | `/ai/settings/lifecycle` | "Control workspace lifecycle and conversation retention." | `AISettingsSidebarView.tsx:172`, `site/src/pages/AISettingsPage/LifecyclePage/LifecyclePageView.tsx:105-108` |

## 10. Client-only state

`localStorage` is the only browser storage the Agents UI uses. NOT FOUND: any `sessionStorage` use (searched `site/src/pages/AgentsPage` for `sessionStorage`).

Keys used outside the open conversation:

| Key | Value shape | Purpose | Citation |
|---|---|---|---|
| `agents.empty-input` | Serialized editor state JSON (object with a `root` node); legacy plain text is also read | Draft of the new chat composer. Removed when blank, on submit, and on an explicit "New chat" from plain `/agents`. | `AP/components/AgentCreateForm.tsx:65`, `AP/components/AgentCreateForm.tsx:152-179`, `AP/AgentsPageLayout.tsx:288-293` |
| `agents.empty-input:{projectId}` | same | Draft of a project's composer. Removed when the project is deleted. | `AP/components/AgentCreateForm.tsx:272-278`, `AP/components/ProjectPage/ProjectHeaderSection.tsx:49-51` |
| `agents.persisted-attachments` | JSON array of `{fileId, fileName, fileType, lastModified, organizationId}` | Already uploaded attachments of the new chat draft | `AP/hooks/useFileAttachments.ts:22-34` |
| `agents.persisted-attachments:{projectId}` | same | Same, per project | `AP/components/AgentCreateForm.tsx:272-278` |
| `agents.selected-organization-id` | organization id string | Last organization chosen on the new chat page | `AP/components/AgentCreateForm.tsx:67-68`, `AP/components/AgentCreateForm.tsx:496-507` |
| `agents.selected-workspace-id` | workspace id string | Last workspace attached on the new chat page | `AP/components/AgentCreateForm.tsx:70`, `AP/components/AgentCreateForm.tsx:508-518` |
| `agents.selected-mcp-server-ids.{organizationId}` | JSON array of server id strings | Last MCP server selection per organization | `AP/utils/mcpSelection.ts:26-27`, `AP/utils/mcpSelection.ts:93-101` |
| `agents.selected-mcp-server-ids` (legacy) | JSON array of id strings | Read once for the default organization, then migrated to the scoped key and removed | `AP/utils/mcpSelection.ts:23`, `AP/utils/mcpSelection.ts:46-49`, `AP/utils/mcpSelection.ts:83-86` |
| `agents.reasoning-effort.{modelConfigId}` | effort string | Last reasoning effort chosen for a model | `AP/utils/reasoningEffort.ts:1-29` |
| `agents.chime-on-completion` | `"true"` or `"false"`; absent means off | Completion chime preference | `AP/utils/chime.ts:4-23` |
| `agents.chat-full-width` | `"true"` or `"false"`; absent means off | Full-width transcript preference (Settings, General) | `AP/hooks/useChatFullWidth.ts:4`, `AP/hooks/useChatFullWidth.ts:28-30`, `AP/hooks/useChatFullWidth.ts:48-49` |
| `agents.sidebar.projects-collapsed.{userId}` | `"true"` when collapsed; absent when expanded | "Projects" section collapsed, per user | `AP/utils/projectsSectionStorage.ts:2-34` |
| `agents.left-sidebar-width` | integer pixels as a string | Desktop sidebar width (no phone equivalent) | `AP/components/ChatsSidebar/sidebarWidth.ts:1`, `AP/components/ChatsSidebar/sidebarWidth.ts:60-66` |

Keys that belong to the open conversation page (documented in the conversation spec; listed so the inventory is complete, and because archiving a chat from the list deletes three of them):

| Key | Value shape | Purpose | Citation |
|---|---|---|---|
| `agents.draft-input.{chatId}` | serialized editor state JSON or legacy text | Per-chat composer draft | `AP/utils/draftStorage.ts:11`, `AP/hooks/useConversationEditingState.ts:152` |
| `agents.draft-input.{chatId}.queued.{queuedMessageId}` | saved queued-edit record | Text of an open queued-message edit | `AP/hooks/useConversationEditingState.ts:153-158` |
| `agents.chat-draft-attachments.{organizationId}.{chatId}` | attachment draft record | Per-chat draft attachments | `AP/utils/chatDraftAttachmentStorage.ts:32-38` |
| `agents.workspace-upload-draft.{chatId}.{workspaceId}` | JSON array of upload responses `{path, name, size, media_type, workspace_id}` | Per-chat workspace uploads not yet sent | `AP/hooks/useWorkspaceFileUploads.ts:60-67`, `AP/hooks/useWorkspaceFileUploads.ts:176` |
| `agents.last-active-tab.{chatId}` | tab id string | Last active right-panel tab. Removed on archive. | `AP/utils/sidebarTabStorage.ts:1-18` |
| `agents.right-panel-tabs.{chatId}` | JSON array of tab objects | User-opened right-panel tabs. Removed on archive. | `AP/utils/rightPanelTabStorage.ts:9-40`, `AP/utils/rightPanelTabStorage.ts:105-109` |
| `agents.right-panel-singleton-tabs.{chatId}` | JSON array of tab id strings | Visible singleton panels. Removed on archive. | `AP/utils/rightPanelTabStorage.ts:42-81` |
| `agents.default-terminal-hidden.{chatId}` | `"true"` or absent | Default terminal hidden. Removed on archive. | `AP/utils/rightPanelTabStorage.ts:83-103` |
| `agents.right-panel-open` | `"true"` or `"false"` | Right panel open | `AP/components/RightPanel/RightPanel.tsx:7`, `AP/components/RightPanel/useAgentChatPanelPreference.ts:13-15`, `AP/components/RightPanel/useAgentChatPanelPreference.ts:39` |
| `agents.right-panel-width` | integer pixels as a string | Right panel width | `AP/components/RightPanel/RightPanel.tsx:8`, `AP/components/RightPanel/RightPanel.tsx:302` |
| `agents.overview-card-open` | `"false"` after the user hides it; otherwise absent or `"true"` | Overview card visibility, shared by all chats | `AP/utils/overviewCardStorage.ts:1-15` |
| `agents.diff-view-style` | `"split"` or `"unified"` (default) | Diff viewer style | `AP/components/DiffViewer/DiffViewer.tsx:58`, `AP/components/DiffViewer/DiffViewer.tsx:319-329` |

Other client-only state that is not in storage but needs an equivalent:

| State | Where the web keeps it | Citation |
|---|---|---|
| Sidebar filters and group-by | URL query string | `AP/utils/agentSidebarFilters.ts:58-98` |
| Section, folder and sub-agent expansion | Component memory | `AP/components/ChatsSidebar/chats/ChatsPanel.tsx:192-200` |
| Where settings was opened from | Navigation state `{from}` | `AP/AgentsPageLayout.tsx:297-306` |
| Settings organization pickers (Skills, MCP connections, Compaction) | Component memory | `AP/AgentSettingsPage/AgentSettingsSkillsPage/AgentSettingsSkillsPage.tsx:76-77`, `AP/AgentSettingsPage/AgentSettingsMCPConnectionsPage/AgentSettingsMCPConnectionsPage.tsx:54-56`, `AP/components/UserCompactionThresholdSettings.tsx:526-528` |
| Settings organization picker (Agents) | URL parameter `org` | `AP/AgentSettingsPage/AgentSettingsUserAgentsPage/AgentSettingsUserAgentsPage.tsx:54-57` |
| Per-chat error text shown as a row subtitle | Layout memory, set by the open conversation | `AP/AgentsPageLayout.tsx:200-235` |
| Picked model and picked project on the new chat page | Component memory | `AP/components/AgentCreateForm.tsx:455-456`, `AP/components/AgentCreateForm.tsx:574-575` |
