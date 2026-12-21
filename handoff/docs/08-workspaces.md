# 08. Workspaces: list, status, actions, live data, schedule, terminal

Source commit: `5f61a045ab6c50b93603b520fea62f2911ac232a`. Every claim cites `path:line`. `INFERRED:` marks conclusions that were not read directly. `NOT FOUND:` says where I looked.

Scope: what the web dashboard does on `/workspaces` (list) and `/@{owner}/{workspace}` (single workspace), expressed as HTTP requests a native client can repeat. Authentication for every request and socket below is covered in `03-auth-oauth2.md` section 3.

Error bodies are `codersdk.Response`: `message`, `detail`, `validations[]` of `{field, detail}` (`codersdk/client.go:793-816`).

## 1. Workspace list

### 1.1 Endpoint

```http
GET /api/v2/workspaces?q={filter}&limit={n}&offset={n}
```

- Web call: `API.getWorkspaces(req)` builds the URL with `getURLWithSearchParams("/api/v2/workspaces", req)`, which drops `undefined` and empty-string values (`site/src/api/api.ts:1309-1315`, `134-151`).
- Route: `coderd/coderd.go:1895-1899`. Handler: `coderd/workspaces.go:184-259`.
- Request type: `WorkspacesRequest` = `q` plus pagination (`codersdk/workspaces.go:94-97`).
- Response type: `WorkspacesResponse` = `{ "workspaces": Workspace[], "count": number }`. `count` is the total across all pages (`codersdk/workspaces.go:99-102`, `coderd/workspaces.go:212-213`).
- An invalid `q` returns HTTP 400 with `message` `Invalid workspace search query.` and per-field `validations` (`coderd/workspaces.go:195-201`). The web shows the validation message under the filter box instead of a page error (`site/src/pages/WorkspacesPage/filter/WorkspacesFilter.tsx:135-151`).

Each element is a full `Workspace` including `latest_build` with its `resources`, agents and apps (`codersdk/workspaces.go:32-83`).

### 1.2 Paging

| Item | Value | Source |
|---|---|---|
| Page size | `25` (`DEFAULT_RECORDS_PER_PAGE`), fixed | `site/src/components/PaginationWidget/utils.ts:10`, `site/src/hooks/usePagination.ts:21` |
| Parameters sent | `limit=25`, `offset=(page-1)*25` | `site/src/hooks/usePagination.ts:25-28`, `site/src/pages/WorkspacesPage/WorkspacesPage.tsx:106-110` |
| Page number source | URL search param `page`, default `1` | `site/src/hooks/usePagination.ts:3`, `22-23` |
| Server default | `limit` and `offset` default to `0`; a limit of `0` means no limit | `coderd/pagination.go:20-23`, `coderd/database/queries/workspaces.sql:413-417` |
| Reset | Changing the filter jumps to page 1 and clears row selection | `WorkspacesPage.tsx:96-104` |

### 1.3 Sort order

Server side only. NOT FOUND: any sort parameter on the request (`WorkspacesRequest` has only `q` and pagination). Order (`coderd/database/queries/workspaces.sql:399-412`, requester set at `coderd/workspaces.go:208-210`):

1. Workspaces the requester owns and has marked favorite.
2. Workspaces the requester owns.
3. Running workspaces (latest build completed, not canceled, no error, transition `start`).
4. `LOWER(owner_username)` ascending.
5. `LOWER(name)` ascending.

### 1.4 Keeping the list fresh

The list polls. There is no watch stream for the list: "the list has no live updates" (`site/src/pages/WorkspacesPage/WorkspacesTable.tsx:449-452`).

| Condition | Interval | Source |
|---|---|---|
| Before the first response | 5 000 ms | `WorkspacesPage.tsx:23`, `116-117` |
| Any row whose `latest_build.status` is one of `canceling`, `deleting`, `pending`, `starting`, `stopping` | 5 000 ms | `WorkspacesPage.tsx:119-128`, `site/src/modules/workspaces/status.ts:8-14` |
| Otherwise | 30 000 ms | `WorkspacesPage.tsx:24`, `126-128` |
| Last request failed | polling stops | `WorkspacesPage.tsx:114` |
| Window regains focus | always refetch | `WorkspacesPage.tsx:130` |
| After a row or bulk action succeeds | invalidate or refetch the list | `WorkspacesPage.tsx:147-152`, `219-223` |

Extra requests the list page makes:

- `GET /api/v2/templates` for the template filter and the create button (`WorkspacesPage.tsx:75`, `site/src/api/api.ts:979-984`).
- A per-organization permission check for workspace creation (`WorkspacesPage.tsx:76-94`).
- A chats-by-workspace lookup, only when `permissions.createChat` is true and the page has rows. It drives the `Agent` badge that links to `/agents/{chatId}` (`WorkspacesPage.tsx:137-144`, `WorkspacesTable.tsx:243-253`).
- `GET /api/v2/templateversions/{template_active_version_id}` per outdated row, for the update dialog (`WorkspacesTable.tsx:485-488`, `site/src/api/api.ts:1021-1025`).

### 1.5 Default filter

`fallbackFilter: "user:me"` (`WorkspacesPage.tsx:96-97`). The filter string lives in the URL search param `filter`; when absent the fallback is sent as `q` (`site/src/components/Filter/Filter.tsx:54-62`). `user:me` means workspaces the caller owns or that are shared with the caller (`codersdk/workspaces.go:580-581`, `coderd/searchquery/search.go:366`).

### 1.6 The `q` filter grammar

Server parser: `coderd/searchquery/search.go:306-413`. The whole query is lowercased first (`search.go:320-321`). Terms are space separated `key:value` pairs. A bare term is a workspace name substring, and `owner/name` splits into owner and name (`search.go:322-335`). Unknown keys are an error (`search.go:411`).

Keys the web filter UI can emit:

| Chip | Token emitted | Values | Shown when | Source |
|---|---|---|---|---|
| Owner | `owner:{value}` | `me`, or a username. Users without `viewDeploymentConfig` are only offered `me`. | always | `WorkspacesFilter.tsx:57-75`, `site/src/components/Filter/userOptions.tsx:12-17`, `56-64` |
| Owner with "Include shared workspaces" switch on | `user:{value}` | same values. Pill label `include shared`. | always | `WorkspacesFilter.tsx:62-71`, `site/src/components/Filter/FilterCombobox/types.ts:58-69` |
| Status | `status:{value}` | `running`, `stopped`, `failed`, `pending` | always | `WorkspacesFilter.tsx:76-84`, `site/src/pages/WorkspacesPage/filter/categoryOptions.tsx:11-16` |
| Attributes: Outdated | `outdated:true` | | always | `categoryOptions.tsx:86-92`, `130-135` |
| Attributes: Dormant | `dormant:true` | | only when entitlement `advanced_template_scheduling` is enabled | `categoryOptions.tsx:93-98`, `120-123`, `WorkspacesFilter.tsx:48-49` |
| Template | `template:{template.name}` | template `name` (not display name), from `GET /api/v2/templates` | hidden when there is one option | `WorkspacesFilter.tsx:101-110`, `categoryOptions.tsx:47-76` |
| Organization | `organization:{organization.name}` | organization `name` | only when `showOrganizations`, hidden when there is one option | `WorkspacesFilter.tsx:113-130`, `site/src/components/Filter/organizationOptions.tsx:16-18` |
| Free text | typed as is | name substring, or `owner/name` | always | `WorkspacesFilter.tsx:141-145` |

The Attributes options are mutually exclusive in the UI (`inlineOptionsExclusive: true`, `WorkspacesFilter.tsx:96`). Placeholder text: `Search and filter workspaces…` (`WorkspacesFilter.tsx:145`).

All keys the server accepts (the user can type any of them):

| Key | Meaning and accepted values | Source |
|---|---|---|
| `owner` | Username, or `me` | `search.go:342`, `coderd/workspaces.go:203-206` |
| `user` | `me`, username, email or user ID. Owned by or shared with that user. | `search.go:366`, `781-793` |
| `name` | Case-insensitive substring of the workspace name | `search.go:344`, `workspaces.sql:286-291` |
| `template` | Exact template name, case-insensitive | `search.go:343`, `workspaces.sql:266-273` |
| `status` | Parsed as the `database.WorkspaceStatus` enum, the ten values in section 2.1. Statuses without a dedicated SQL branch (`pending`, `failed`, `canceling`, `canceled`) are matched against the raw provisioner job status. | `search.go:345`, `coderd/database/modelmethods.go:26-35`, `workspaces.sql:170-213` |
| `organization` | Organization name or UUID | `search.go:362`, `762-771` |
| `outdated` | `true` or `false` | `search.go:350-357` |
| `dormant` | boolean | `search.go:347` |
| `has-agent` | Agent connection state: `connecting`, `connected`, `disconnected`, `timeout`. Only matches workspaces whose latest transition is `start`. | `search.go:346`, `workspaces.sql:292-330` |
| `healthy` | `true` maps to `has-agent:connected`; `false` maps to `disconnected` and `timeout` | `search.go:367-375` |
| `shared` | boolean, shared with anyone | `search.go:363` |
| `shared_with_user` | `me`, username, email or ID | `search.go:364` |
| `shared_with_group` | group name, ID, or `{org name}/{group name}` | `search.go:365`, `codersdk/workspaces.go:578-579` |
| `id` | workspace UUIDs | `search.go:341` |
| `last_used_after`, `last_used_before` | RFC 3339 timestamp | `search.go:348-349` |
| `has_external_agent` | boolean | `search.go:358` |
| `param` | `param:{name}` or `param:{name}={value}` | `search.go:377-409` |
| `include_agent_metadata` | Expands the response with named agent metadata keys; does not filter | `search.go:359-361` |

NOT FOUND: a UI chip for `shared`, `has-agent`, `healthy` or `param`. Looked in `site/src/pages/WorkspacesPage/filter/WorkspacesFilter.tsx` and `categoryOptions.tsx`. Sharing is reachable in the UI only through the Owner chip's `user:` switch.

### 1.7 List columns

Columns: `Name`, `Template`, `Status`, and a visually hidden `Actions` column (`WorkspacesTable.tsx:155-166`).

| Cell | Content | Source |
|---|---|---|
| Name | Workspace name (link to `/@{owner}/{name}`), a star icon if `favorite`, the Outdated info icon if `outdated`, the `Agent` badge if a chat exists. Subtitle: `owner_name` plus a sharing indicator when `shared_with` is non-empty. Avatar: `owner_avatar_url`. | `WorkspacesTable.tsx:228-278` |
| Template | `template_display_name` or `template_name`, `template_icon`. Subtitle is the organization display name when organizations are shown. | `WorkspacesTable.tsx:282-300`, `site/src/utils/workspace.tsx:172-178` |
| Status | Status indicator (section 2), Dormant badge, and a relative last-used time | `site/src/modules/workspaces/WorkspaceStatus/WorkspaceStatus.tsx:13-27` |
| Actions | Section 3 | `WorkspacesTable.tsx:529-643` |

Last-used text (`site/src/utils/workspace.tsx:336-354`): within the last hour `Now`; within 100 years a relative time; otherwise `Never`.

Rows in `deleting` or `pending` cannot be selected for bulk actions (`WorkspacesTable.tsx:404-406`).

### 1.8 Bulk actions

Menu label `Bulk actions` with items `Start`, `Stop`, `Update…`, `Delete…` (`site/src/pages/WorkspacesPage/WorkspacesPageView.tsx:130-172`). Each bulk action is a client-side fan-out of the single-workspace requests (`site/src/pages/WorkspacesPage/batchActions.ts`):

| Bulk action | Applied to | Per-workspace call | Source |
|---|---|---|---|
| Start | checked rows with status `stopped` | `API.startWorkspace(w.id, w.latest_build.template_version_id)` | `batchActions.ts:32-41` |
| Stop | checked rows with status `running`, after a dialog titled `Stop {n workspace(s)}` with text `Are you sure you want to stop {n workspace(s)}? This will terminate all running processes and disconnect any active sessions.` and button `Stop` | `API.stopWorkspace(w.id)` | `batchActions.ts:50-57`, `site/src/pages/WorkspacesPage/BatchStopConfirmation.tsx:20-32`, `WorkspacesPage.tsx:157-162` |
| Update | checked rows that are `outdated` and not dormant, after a multi-step form | `API.updateWorkspace(w)` (section 3.3) | `batchActions.ts:78-86`, `site/src/pages/WorkspacesPage/BatchUpdateModalForm.tsx` |
| Delete | all checked rows, after a multi-step confirmation | `API.deleteWorkspace(w.id)` | `batchActions.ts:66-69`, `site/src/pages/WorkspacesPage/BatchDeleteConfirmation.tsx` |
| Favorite, Unfavorite | rows not yet, or already, favorite | `PUT` or `DELETE /api/v2/workspaces/{id}/favorite` | `batchActions.ts:100-123` |

Failure toasts: `Failed to start workspaces.`, `Failed to stop workspaces.`, `Failed to delete some workspaces.`, `Failed to update some workspaces.`, `Failed to favorite some workspaces.`, `Failed to unfavorite some workspaces.` (`batchActions.ts:44`, `60`, `72`, `89`, `110`, `126`). On success the list is refetched and selection cleared (`WorkspacesPage.tsx:147-152`).

## 2. Status model

### 2.1 `WorkspaceStatus` values and display

Enum (`codersdk/workspacebuilds.go:28-37`): `pending`, `starting`, `running`, `stopping`, `stopped`, `failed`, `canceling`, `canceled`, `deleting`, `deleted`. The value is `workspace.latest_build.status`.

Label, type and icon come from `getDisplayWorkspaceStatus` (`site/src/utils/workspace.tsx:194-266`). The type maps to a `StatusIndicator` variant (`site/src/modules/workspaces/WorkspaceStatusIndicator/WorkspaceStatusIndicator.tsx:18-28`) and the variant to colour tokens (`site/src/components/StatusIndicator/StatusIndicator.tsx:14-19`, `58-63`).

| Status | Label | Type | Variant | Text colour token | Icon in `getDisplayWorkspaceStatus` |
|---|---|---|---|---|---|
| `running` | `Running` | `success` | `success` | `text-content-success` | `PlayIcon` |
| `starting` | `Starting` | `active` | `pending` | `text-highlight-sky` | spinner |
| `stopping` | `Stopping` | `inactive` | `inactive` | `text-content-secondary` | spinner |
| `stopped` | `Stopped` | `inactive` | `inactive` | `text-content-secondary` | `SquareIcon` |
| `deleting` | `Deleting` | `danger` | `warning` | `text-content-warning` | spinner |
| `deleted` | `Deleted` | `danger` | `warning` | `text-content-warning` | `CircleAlertIcon` |
| `canceling` | `Canceling` | `inactive` | `inactive` | `text-content-secondary` | spinner |
| `canceled` | `Canceled` | `inactive` | `inactive` | `text-content-secondary` | `CircleAlertIcon` |
| `failed` | `Failed` | `error` | `failed` | `text-content-destructive` | `CircleAlertIcon` |
| `pending` | `Pending`, or `Position in queue: {queue_position}` when `job.queue_size` is not 0 | `active` | `pending` | `text-highlight-sky` | `HourglassIcon` |
| (undefined) | `Loading` | `active` | `pending` | `text-highlight-sky` | spinner |

Pending label source: `site/src/utils/provisionerJob.ts:3-10`.

On the list and in the workspace top bar the indicator is a coloured dot plus the label, not the icon (`WorkspaceStatusIndicator.tsx:47-53`). Dot colours: `success` `bg-content-success`, `failed` `bg-content-destructive`, `inactive` `bg-content-secondary`, `warning` `bg-border-warning`, `pending` `bg-highlight-sky` (`StatusIndicator.tsx:58-63`). The icons are consumed by `site/src/modules/dashboard/DeploymentBanner/DeploymentBannerView.tsx` and `site/src/pages/AgentsPage/components/StatusIcon.tsx`.

### 2.2 Derived badges and their fields

| Badge | Condition | Display | Source |
|---|---|---|---|
| Unhealthy | `workspace.health.healthy === false` | The status type is forced to `warning` whatever the status, with tooltip `One or more workspace agents need attention. Expand an agent's logs for details.` `health.failing_agents` lists agent IDs. | `WorkspaceStatusIndicator.tsx:43-45`, `59-72`, `codersdk/workspaces.go:89-92` |
| Favorite | `workspace.favorite` | Star icon beside the name in the list. On the workspace page the button reads `Unfavorite` instead of `Favorite`. | `WorkspacesTable.tsx:237-239`, `site/src/pages/WorkspacePage/WorkspaceActions/Buttons.tsx:188-198` |
| Outdated | `workspace.outdated` | Info icon with popover title `Outdated` and text `This workspace version is outdated and a newer version is available.` | `WorkspacesTable.tsx:240-242`, `site/src/modules/workspaces/WorkspaceOutdatedTooltip/WorkspaceOutdatedTooltip.tsx:103-105` |
| Dormant | `workspace.dormant_at` set and `deleting_at` not set | Badge `Dormant`, variant `warning`. Tooltip: `This workspace has not been used for {duration} and has been marked dormant. It is not scheduled for auto-deletion but will become a candidate if auto-deletion is enabled on this template.` | `site/src/modules/workspaces/WorkspaceDormantBadge/WorkspaceDormantBadge.tsx:35-48`, `WorkspaceStatus.tsx:16-18` |
| Deletion pending | `dormant_at` set and `deleting_at` set | Badge `Deletion pending`, variant `destructive`. Tooltip: `This workspace has not been used for {duration} and has been marked dormant. It is scheduled to be deleted on {date}.` | `WorkspaceDormantBadge.tsx:21-34` |
| Shared | `workspace.shared_with` non-empty | Sharing indicator next to the owner name | `WorkspacesTable.tsx:261-267`, `codersdk/workspaces.go:82` |
| Agent | a chat is linked to the workspace | Badge `Agent` | `WorkspacesTable.tsx:243-253` |

Field definitions: `dormant_at`, `deleting_at`, `outdated`, `favorite`, `health`, `shared_with` (`codersdk/workspaces.go:52-82`).

Workspace page notifications that repeat these states (`site/src/pages/WorkspacePage/WorkspaceNotifications/WorkspaceNotifications.tsx`): `An update is available for your workspace` (line 77), `A startup script has failed` (98), `One or more workspace agents need attention` with action `Restart` (113-121), `Workspace is dormant` (157), `Workspace build is pending` (218), `This workspace uses a deprecated template` (237). The unhealthy notifications only appear when status is `running` (lines 88-91).

## 3. Actions

### 3.1 Abilities by status

Single source of truth: `abilitiesByWorkspaceStatus(workspace, { canDebug, isOwner })` in `site/src/modules/workspaces/actions.ts:51-195`. It returns `actions`, `canCancel` and `canAcceptJobs`.

Checked before the status switch:

- `workspace.dormant_at` set: `actions: ["activate"]`, `canCancel: false`, `canAcceptJobs: true` (`actions.ts:58-64`).
- `workspace.latest_build.has_external_agent`: no actions, `canAcceptJobs: true` (`actions.ts:66-72`).

`hasPermissionToCancel = workspace.template_allow_user_cancel_workspace_jobs || permissions.isOwner` (`actions.ts:55-56`). `isOwner` means the user holds the site role named `owner` (`site/src/pages/WorkspacePage/WorkspaceActions/WorkspaceActions.tsx:69`).

| Status | `actions` | `canCancel` | `canAcceptJobs` | Source |
|---|---|---|---|---|
| `starting` | `starting` (disabled Start showing `Starting…`) | `hasPermissionToCancel` | false | `actions.ts:77-83` |
| `running` | see below | false | true | `actions.ts:84-106` |
| `stopping` | `stopping` (disabled `Stopping…`) | `hasPermissionToCancel` | false | `actions.ts:107-113` |
| `stopped` | see below | false | true | `actions.ts:114-136` |
| `canceled` | `start`, `stop` | false | true | `actions.ts:137-143` |
| `failed` | `retry`; plus `debug` when `canDebug`; `updateAndStart` first when `outdated` | false | true | `actions.ts:144-160` |
| `pending` | `pending` (disabled `Pending...`) | true | false | `actions.ts:163-169` |
| `canceling` | `canceling` (disabled `Canceling...`) | false | false | `actions.ts:170-176` |
| `deleting` | `deleting` (disabled `Deleting`) | true | false | `actions.ts:177-183` |
| `deleted` | `deleted` (disabled `Deleted`) | false | false | `actions.ts:184-190` |

`running` (`actions.ts:85-99`):

- `template_require_active_version && outdated`: `stop`, `updateAndRestartRequireActiveVersion`.
- else `automatic_updates === "always" && outdated`: `updateAndRestart`, `stop`.
- else: `updateAndRestart` (only if `outdated`), `stop`, `restart`.

`stopped` (`actions.ts:115-129`):

- `template_require_active_version && outdated`: `updateAndStartRequireActiveVersion`.
- else `automatic_updates === "always" && outdated`: `updateAndStart`.
- else: `updateAndStart` (only if `outdated`), `start`.

`canDebug` is `deployment.config.enable_terraform_debug_mode`, read from `GET /api/v2/deployment/config`, which the page only requests when the user has `viewDeploymentConfig` (`WorkspaceActions.tsx:57-71`, `site/src/api/api.ts:2519-2520`). The list always passes `canDebug: false` (`WorkspacesTable.tsx:422-425`).

### 3.2 Primary versus overflow

Workspace page top bar (`WorkspaceActions.tsx:165-199`). Order: status-derived buttons, then `Cancel`, `Favorite`, `Share`, then the overflow menu.

| Element | Shown when | Label | Source |
|---|---|---|---|
| Status-derived buttons | each entry of `actions`, in order. Replaced by a single `Updating…` button while an update mutation runs, or `Restarting…` while a restart runs. | `Start`, `Stop`, `Restart…`, `Update and start…`, `Update and restart…`, `Retry`, `Activate`, plus the disabled labels above | `WorkspaceActions.tsx:79-163`, `171-177`, `Buttons.tsx:43-49`, `70`, `93`, `131`, `149`, `site/src/pages/WorkspacePage/WorkspaceActions/RetryButton.tsx:17-22` |
| Cancel | `canCancel` | `Cancel` | `WorkspaceActions.tsx:179`, `Buttons.tsx:160-166` |
| Favorite | `user.id === workspace.owner_id` ("Only the owner can favorite a workspace.") | `Favorite` or `Unfavorite` | `WorkspaceActions.tsx:181-188` |
| Share | `permissions.shareWorkspace` | | `WorkspaceActions.tsx:190-195` |
| Overflow (`Workspace actions`) | always rendered, disabled when `canAcceptJobs` is false | `Settings`, `Change version…` (only with `updateWorkspaceVersion`), `Duplicate…`, `Download logs…`, separator, `Delete…` | `WorkspaceActions.tsx:197`, `site/src/modules/workspaces/WorkspaceMoreActions/WorkspaceMoreActions.tsx:130-204` |

`Start`, `Restart…` and `Retry` each carry a small popover button (`Restart with build parameters`, `Retry with build parameters`) that lists ephemeral parameters and links to `/@{owner}/{name}/settings/parameters` (`Buttons.tsx:109-116`, `151-152`, `RetryButton.tsx:31-34`, `site/src/pages/WorkspacePage/WorkspaceActions/BuildParametersPopover.tsx:38-39`, `125`).

Workspace list row (`WorkspacesTable.tsx:536-643`). Icon-only primary buttons with tooltips; `Stop` and `Restart` move into the overflow menu.

| Element | Shown when | Tooltip label | Source |
|---|---|---|---|
| App shortcuts | status `running` | `Open VSCode`, `Open VSCode Insiders`, `Open terminal`, app links | `WorkspacesTable.tsx:537-542`, `765`, `779`, `813` |
| Start | `actions` includes `start` | `Start workspace` | `WorkspacesTable.tsx:544-552` |
| Update and start | includes `updateAndStart` | `Update and start workspace` | `WorkspacesTable.tsx:554-565` |
| Update (required) | includes `updateAndStartRequireActiveVersion` | `This template requires automatic updates on workspace startup. Contact your administrator if you want to preserve the template version.` | `WorkspacesTable.tsx:567-578` |
| Update and restart | includes `updateAndRestart` | `Update and restart workspace` | `WorkspacesTable.tsx:580-591` |
| Update (required, running) | includes `updateAndRestartRequireActiveVersion` | `This template requires automatic updates on workspace restart. Contact your administrator if you want to preserve the template version.` | `WorkspacesTable.tsx:593-604` |
| Cancel | `canCancel` | `Cancel build` | `WorkspacesTable.tsx:606-614` |
| Retry | includes `retry` | `Retry build` | `WorkspacesTable.tsx:616-624` |
| Overflow | disabled when `canAcceptJobs` is false | `Stop…` (if `actions` includes `stop`), `Restart…` (if includes `restart`), then the same items as on the workspace page | `WorkspacesTable.tsx:626-642`, `WorkspaceMoreActions.tsx:145-157` |

NOT FOUND: `activate` or `debug` rendered in the list row. `WorkspaceActionsCell` (`WorkspacesTable.tsx:414-683`) has no branch for either, so a dormant workspace shows only the overflow menu there.

### 3.3 Requests per action

All build transitions are the same endpoint:

```http
POST /api/v2/workspaces/{workspaceId}/builds
Content-Type: application/json
```

- Web function: `API.postWorkspaceBuild` (`site/src/api/api.ts:1391-1400`). Route `coderd/coderd.go:1906-1909`. Returns HTTP 201 with a `WorkspaceBuild` (`coderd/workspacebuilds.go:334-335`).
- Body type `CreateWorkspaceBuildRequest` (`codersdk/workspaces.go:121-149`): `transition` (`start`, `stop`, `delete`, required), `template_version_id`, `rich_parameter_values[]` of `{name, value}`, `orphan`, `log_level` (only `debug`), `reason` (one of `dashboard`, `cli`, `ssh_connection`, `vscode_connection`, `jetbrains_connection`), `template_version_preset_id`, `dry_run`, `state`, `secrets`, `on_success`.

| Action | Request the web sends | Confirmation | After |
|---|---|---|---|
| Start | `POST .../builds` `{"transition":"start","template_version_id":"{workspace.latest_build.template_version_id}","reason":"dashboard"}`, plus `rich_parameter_values` when build parameters were supplied and `"log_level":"debug"` only for Debug (`api.ts:1411-1424`, `site/src/api/queries/workspaces.ts:399-422`) | None on the workspace page (`WorkspaceReadyPage.tsx:326-339`) or the list row (`WorkspacesTable.tsx:546`). Exception: ephemeral parameters dialog, below. | The returned build replaces `latest_build` in the cached workspace if it is newer, and the builds list is invalidated (`workspaces.ts:456-483`). The list also refetches (`WorkspacesTable.tsx:430-433`). |
| Stop | `POST .../builds` `{"transition":"stop"}` (`api.ts:1426-1434`). No `reason` is sent. | Workspace page: none (`WorkspaceReadyPage.tsx:340-342`). List: title `Stop workspace`, text `Are you sure you want to stop the workspace "{name}"? This will terminate all running processes and disconnect any active sessions.`, button `Stop` (`WorkspacesTable.tsx:645-656`). | Same cache update as Start. |
| Restart | Two builds orchestrated by the client (`api.ts:1485-1505`): 1) stop build; 2) poll `GET /api/v2/users/{owner}/workspace/{name}/builds/{build_number}` every 1 000 ms until `job.status` contains `succeeded` or `canceled`, rejecting on `failed` (`api.ts:1362-1389`); 3) if the stop was canceled, abort; 4) start build with `workspace.latest_build.template_version_id` and optional parameters; 5) poll again. | Workspace page: title `Restart your workspace?`, text `Restarting your workspace will stop all running processes and delete non-persistent data.`, button `Restart` (`WorkspaceReadyPage.tsx:381-399`). List: title `Restart workspace`, text `Are you sure you want to restart the workspace "{name}"? This will stop all running processes and delete non-persistent data.`, button `Restart` (`WorkspacesTable.tsx:659-670`). | Workspace page shows `Restarting…` for the whole sequence (`WorkspaceActions.tsx:173-174`). The list optimistically sets the row to status `stopping`, transition `stop`, which switches the list to the 5 s poll, and rolls back on error (`WorkspacesTable.tsx:447-473`, `workspaces.ts:266-298`). |
| Update and start, Update and restart | `API.updateWorkspace(workspace, [])` (`api.ts:2785-2797`): 1) `GET /api/v2/templates/{workspace.template_id}` and read `active_version_id` (`api.ts:971-973`); 2) if status is `running`, stop build and poll until done, throwing `Workspace stop was canceled.` if canceled (`api.ts:2740-2752`); 3) `POST .../builds` `{"transition":"start","template_version_id":"{active_version_id}","rich_parameter_values":[]}` (`api.ts:2754-2766`). | Title `Update workspace?`, text `Updating your workspace will start the workspace on the latest template version. This can delete non-persistent data.` followed by the new version's `message` rendered as markdown, button `Update` (`site/src/modules/workspaces/WorkspaceUpdateDialogs.tsx:116-143`). The version comes from `GET /api/v2/templateversions/{template_active_version_id}`, fetched only when `outdated` (`WorkspaceReadyPage.tsx:128-131`). | Button shows `Updating…` (`WorkspaceActions.tsx:171-172`). Same cache update as Start. Parameter failure handling below. |
| Change version | `API.changeWorkspaceVersion(workspace, versionId)`: same as steps 2 and 3 of update with the chosen version (`api.ts:2754-2783`, `workspaces.ts:333-351`). | Version picker dialog (`WorkspaceMoreActions.tsx:223-233`). | Same as update. |
| Cancel build | `PATCH /api/v2/workspacebuilds/{latest_build.id}/cancel?expect_status={pending or running}`. The query parameter is sent only when the status is `pending` or `running`. Body is `null` (`api.ts:1443-1454`, `workspaces.ts:424-433`). | Title `Cancel workspace build`, text `Are you sure you want to cancel the build for workspace "{name}"? This will remove the current build from the build queue.` (status `pending`) or `... This will stop the current build process.` (otherwise). Buttons `Confirm`, `Cancel` (`site/src/modules/workspaces/WorkspaceBuildCancelDialog/WorkspaceBuildCancelDialog.tsx:14-28`). | Builds list invalidated (`workspaces.ts:434-438`). Status moves to `canceling` then `canceled` through the watch stream or the list poll. |
| Retry build (workspace page) | Depends on `latest_build.transition` (`WorkspaceReadyPage.tsx:274-287`). `start`: `API.retryWorkspace`, which, when the last build is a failed start, first runs a stop build and waits (throwing `Cleanup stop was canceled` if canceled), then starts with `workspace.latest_build.template_version_id` (`api.ts:1512-1534`). `stop`: stop build. `delete`: delete build. | None. Ephemeral parameters dialog may appear. | Same cache update as Start. |
| Retry build (list row) | Re-sends the same transition directly: start, stop or delete build, with no cleanup stop (`WorkspacesTable.tsx:515-527`). | None. | List refetch. |
| Debug | Same as Retry with `log_level: "debug"` (`WorkspaceReadyPage.tsx:258-262`, `297-301`). | None. | Same as Retry. |
| Favorite | `PUT /api/v2/workspaces/{id}/favorite`, no body (`api.ts:2895-2897`, route `coderd/coderd.go:1921`). | None. | Cached workspace is patched with `favorite` flipped, then refetched (`workspaces.ts:485-508`). |
| Unfavorite | `DELETE /api/v2/workspaces/{id}/favorite` (`api.ts:2899-2901`, route `coderd/coderd.go:1922`). | None. | Same. |
| Extend deadline | `PUT /api/v2/workspaces/{id}/extend` `{"deadline":"{ISO 8601}"}` (`api.ts:1897-1904`, `codersdk/workspaces.go:378-380`). See section 5. | None. | Toast `Shutdown time for "{name}" updated successfully.` |
| Change autostop | `PUT /api/v2/workspaces/{id}/ttl` `{"ttl_ms": {number or null}}` (`api.ts:1609-1617`, `codersdk/workspaces.go:357-362`). See section 5. | Settings form. | |
| Activate dormant | `PUT /api/v2/workspaces/{id}/dormant` `{"dormant":false}` (`api.ts:1456-1467`, `codersdk/workspaces.go:521-523`, route `coderd/coderd.go:1920`). | None (`WorkspaceReadyPage.tsx:361-375`). | The response is a `Workspace` and replaces the cached one (`workspaces.ts:442-454`). Error toast `Error activating workspace "{name}".` |
| Delete | `POST .../builds` `{"transition":"delete","orphan":{bool}}` (`api.ts:1436-1441`, `322-325`, `WorkspaceMoreActions.tsx:242-245`). | Title `Delete workspace`. Body shows the name and `created` age, `Deleting this workspace is irreversible!`, then `Type "{name}" below to confirm:` with a text field labelled `Workspace name`. The confirm button (default label `Delete`) stays disabled until the name matches. Optional checkbox `Orphan resources` with text `As a Template Admin, you may skip resource cleanup to delete a failed workspace. Resources such as volumes and virtual machines will not be destroyed.`, shown only when the user has `deleteFailedWorkspace` and status is `failed` or `canceled`. (`site/src/modules/workspaces/WorkspaceMoreActions/WorkspaceDeleteDialog.tsx:66-152`, `site/src/components/Dialog/ConfirmDialog/ConfirmDialog.tsx:22-25`) | Same cache update as Start; list refetch (`WorkspaceMoreActions.tsx:103-112`). Status goes `deleting` then `deleted`. A deleted workspace page shows a banner linking to create a new workspace from the same template (`site/src/pages/WorkspacePage/Workspace.tsx:172-177`). |

The API also accepts `on_success` on a stop build to queue the follow-up start server side (`codersdk/workspaces.go:145-155`). NOT FOUND: any use of `on_success` in `site/src/api/api.ts`; the web restart is the client-side two-build sequence above.

Cancel server rules (`coderd/workspacebuilds.go:851-918`): `expect_status` must be `running` or `pending` or the server answers 400 `Invalid expect_status "...". Only 'running' or 'pending' are allowed.`; a user who may not cancel gets 403 `User is not allowed to cancel workspace builds. Owner role is required.`; a finished job gets 400 `Job has already completed!`; an already canceled job gets 400 `Job has already been marked as canceled!`; a status mismatch gets 412 `Job is not in the expected state.`

### 3.4 Parameters and build errors

When an update needs new or changed parameters, the server rejects the start build with HTTP 400 and a non-empty `validations` array. `changeWorkspaceVersion` turns that into `ParameterValidationError(versionId, validations)` (`api.ts:2767-2782`, `446-453`). The UI then shows (`WorkspaceUpdateDialogs.tsx:152-190`):

- Title `Update workspace parameters`.
- `This workspace has {n} parameter(s) that must be configured to complete the update.`
- `Would you like to go to the workspace parameters page to review and update these parameters before continuing?`
- Buttons `Cancel` and `Go to workspace parameters`, which navigates to `/@{owner}/{name}/settings/parameters?templateVersionId={versionId}`.

The web does not collect the parameters inline in this dialog. Note that when the workspace was running, the stop build has already happened by the time the start fails (`api.ts:2759-2766`). INFERRED: after a parameter failure during "Update and restart" the workspace is left stopped.

Ephemeral parameters (workspace page start, restart, retry): before the build the page calls `API.getDynamicParameters(latest_build.template_version_id, owner_id, buildParameters)`, which wraps `POST /api/v2/templateversions/{versionId}/dynamic-parameters/evaluate` with body `{"id":1,"owner_id":"...","inputs":{name:value}}` (`WorkspaceReadyPage.tsx:235-256`, `api.ts:2704-2734`, `1126-1131`). If any returned parameter has `ephemeral: true`, a dialog titled `Ephemeral parameters detected` appears with `This workspace template has {n} ephemeral parameters that will be reset to their default values`, the same "Would you like to go to the workspace parameters page..." question, and a `Continue` button that proceeds with the build (`site/src/modules/workspaces/EphemeralParametersDialog/EphemeralParametersDialog.tsx:47-80`, `WorkspaceReadyPage.tsx:411-439`). If the evaluate call fails, the page proceeds as if there were none (`WorkspaceReadyPage.tsx:253-255`).

Other build errors: an HTTP 400 on any of these mutations opens a dialog titled `Error building workspace` (or `Error deleting workspace`) that shows `message`, `detail`, the joined validation details and a button `Review workspace settings`. Other statuses show a toast `Failed to build workspace "{name}".` (`WorkspaceReadyPage.tsx:69-86`, `site/src/modules/workspaces/ErrorDialog/WorkspaceErrorDialog.tsx:43-82`).

### 3.5 Per-workspace permission checks

`POST /api/v2/authcheck` with these five checks (`site/src/modules/workspaces/permissions.ts:3-45`, `site/src/api/queries/workspaces.ts:579-588`):

| Key | `object` | `action` | Used for |
|---|---|---|---|
| `readWorkspace` | `{resource_type:"workspace", resource_id: workspace.id, owner_id: workspace.owner_id}` | `read` | |
| `shareWorkspace` | same object | `share` | Share button |
| `updateWorkspace` | same object | `update` | schedule controls, Restart in the unhealthy notification |
| `updateWorkspaceVersion` | `{resource_type:"template", resource_id: workspace.template_id}` | `update` | `Change version…` |
| `deleteFailedWorkspace` | `{resource_type:"template", resource_id: workspace.template_id}` | `update` | `Orphan resources` checkbox |

The result is cached forever for the page (`staleTime: Infinity`, `workspaces.ts:586`).

## 4. Single workspace live data

### 4.1 Initial load

| Step | Request | Source |
|---|---|---|
| Workspace | `GET /api/v2/users/{username}/workspace/{workspaceName}?include_deleted=true`. `username` is the route segment with `@` removed. | `site/src/pages/WorkspacePage/WorkspacePage.tsx:24-32`, `site/src/api/queries/workspaces.ts:57-65`, `site/src/api/api.ts:1317-1328`, route `coderd/coderd.go:1754-1757` |
| Template | `GET /api/v2/templates/{workspace.template_id}` | `WorkspacePage.tsx:36-39`, `api.ts:971-973` |
| Permissions | `POST /api/v2/authcheck` (section 3.5) | `WorkspacePage.tsx:43` |

The page renders once all three are present (`WorkspacePage.tsx:104-106`). `GET /api/v2/workspaces/{id}` also exists (`api.ts:1297-1307`, `coderd/coderd.go:1904`).

### 4.2 Watch stream

```text
WebSocket GET /api/v2/workspaces/{workspaceId}/watch-ws
```

- Web: `watchWorkspace(workspaceId)` (`site/src/api/api.ts:63-69`, opened at `WorkspacePage.tsx:72-101`). Route `coderd/coderd.go:1917`. The SSE variant `GET .../watch` is deprecated: "Use /workspaces/{workspace}/watch-ws instead" (`coderd/workspaces.go:2184-2186`).
- One-way: the server sends JSON text frames, the client sends nothing (`site/src/utils/OneWayWebSocket.ts:93-120`, `163-173`).
- Frame shape is `ServerSentEvent`: `{"type": "ping" | "data" | "error", "data": ...}` (`codersdk/serversentevents.go:15-26`).
- `type: "data"`: `data` is a complete `Workspace` object, the same shape as the REST response (`coderd/workspaces.go:2263-2285`). The web replaces its cached workspace with it (`WorkspacePage.tsx:55-58`, `90-92`).
- `type: "error"`: `data` is a `codersdk.Response` (`coderd/workspaces.go:2228-2251`).
- The server pushes on workspace events for the owner and on template changes (`coderd/workspaces.go:2288-2312`).
- When the new workspace has a different `latest_build.id` or `latest_build.status`, the web also invalidates the builds list (`WorkspacePage.tsx:60-69`).
- Error handling: a frame that cannot be parsed shows toast `Unable to process latest data for workspace "{name}".` with `Please try refreshing the page.`; a socket error shows `Unable to get changes for workspace "{name}".` with `Connection has been closed.` (`WorkspacePage.tsx:80-98`).

NOT FOUND: automatic reconnect of this socket. The effect opens it once per workspace ID and only closes it on cleanup (`WorkspacePage.tsx:73-101`).

### 4.3 Build progress

Shown only while status is `starting`, `stopping` or `deleting`, using the template's historical build times: `template.build_time_stats.start`, `.stop` or `.delete`, each with `P50` and `P95` in milliseconds (`site/src/pages/WorkspacePage/WorkspaceBuildProgress.tsx:16-32`, `site/src/pages/WorkspacePage/Workspace.tsx:73-76`, `195-200`).

- Elapsed is `now - latest_build.job.started_at` (`WorkspaceBuildProgress.tsx:39`, `97-101`).
- Bar value is `elapsed * 100 / P50`; determinate while under 100, otherwise indeterminate (`WorkspaceBuildProgress.tsx:56`, `120-129`).
- Right-hand text is `Up to {n} seconds remaining...` based on `P95`, or `Any moment now...` once past it. Initial text `Finding ETA...` (`WorkspaceBuildProgress.tsx:48-61`, `75-77`).
- Left-hand text is `{Capitalized status} workspace...`, for example `Starting workspace...` (`WorkspaceBuildProgress.tsx:133`).
- Nothing is shown when `P50` is null (new template) (`WorkspaceBuildProgress.tsx:113-115`). No text or value when the job is not `running` (`WorkspaceBuildProgress.tsx:84-95`).

While status is `pending` with no logs and `latest_build.matched_provisioners.available` is 0, a provisioner alert is shown instead (`Workspace.tsx:100-103`, `179-189`). When `latest_build.job.error` is set, a build-failed alert is shown (`Workspace.tsx:191-193`).

### 4.4 Build log streaming

```text
WebSocket GET /api/v2/workspacebuilds/{buildId}/logs?follow=true&after=-1
```

- Web: `watchBuildLogsByBuildId(buildId, { after: -1, ... })`. `follow=true` is always set; `after` is appended when provided (`site/src/api/api.ts:250-282`). The hook passes `after: -1` to "Retrieve all the logs" (`site/src/hooks/useWorkspaceBuildLogs.ts:23-25`).
- Stream is active only while `latest_build.status !== "running"`, and restarts whenever `latest_build.id` changes (`WorkspaceReadyPage.tsx:51-56`, `useWorkspaceBuildLogs.ts:14-42`).
- Each text frame is one JSON `ProvisionerJobLog` (`api.ts:264-266`): `id` (int64), `created_at`, `log_source`, `log_level`, `stage`, `output` (`codersdk/provisionerdaemons.go:218-225`).
- The server closes the socket when the job finishes; the web treats close as "logs have finished streaming" (`api.ts:276-279`).
- Error toast: `Error on getting "{buildId}" build logs.` (`useWorkspaceBuildLogs.ts:34-36`).
- Server parameters: `before`, `after` (log ID, integer), `follow` (presence means true), `format` (`json` default, or `text`; `text` is "Not supported with follow=true") (`coderd/workspacebuilds.go:1032-1037`, `coderd/provisionerjobs.go:158-201`).
- Without `follow`, the same path is a plain `GET` returning `ProvisionerJobLog[]` (`api.ts:1877-1885`).
- The log panel is visible when there is at least one log and status is not `running` (`Workspace.tsx:98-99`, `202-204`).

Stage grouping (`site/src/modules/workspaces/WorkspaceBuildLogs/WorkspaceBuildLogs.tsx:12-24`, `69-99`): logs are grouped by the `stage` string in arrival order. Each group gets a header with the stage name and, when the group has at least two lines, `{n} second(s)` computed from the first and last `created_at` (`WorkspaceBuildLogs.tsx:26-34`, `82-88`). A group whose lines all have empty `output` shows only the header (`WorkspaceBuildLogs.tsx:70`, `90`). Line fields used: `id`, `created_at` as time, `output`, `log_level`, `log_source` (`WorkspaceBuildLogs.tsx:71-77`). The view auto-scrolls to the end as logs arrive (`WorkspaceBuildLogs.tsx:56-61`).

Build history: `GET /api/v2/workspaces/{id}/builds?limit=25&offset={n}`, loaded page by page (`site/src/api/queries/workspaceBuilds.ts:64-90`, `api.ts:1866-1875`).

### 4.5 Resources and agents

Resources come from `workspace.latest_build.resources`, sorted by agent count descending; resources with `hide: true` are left out of navigation (`Workspace.tsx:87-91`). Agents with a non-null `parent_id` are rendered as children of their parent (`Workspace.tsx:208-225`). A resource with no agents shows `No agents are currently assigned to this resource.` (`Workspace.tsx:227-236`). Resource metadata for the selected resource comes from the workspace payload (`Workspace.tsx:165-170`, `site/src/pages/WorkspacePage/ResourceMetadata.tsx`).

Agent connection states (`codersdk/workspaceagents.go:24-27`) and lifecycle states (`codersdk/workspaceagents.go:39-47`), and how `AgentStatus` displays them (`site/src/modules/resources/AgentStatus.tsx:250-261`, `179-209`):

| `agent.status` | `agent.lifecycle_state` | Label | Dot | Source |
|---|---|---|---|---|
| `connecting` | any | `Connecting...` | `bg-content-link animate-pulse` | `AgentStatus.tsx:226-237`, `24-25` |
| `disconnected` | any | `Disconnected` | `bg-content-secondary` | `AgentStatus.tsx:211-222`, `23` |
| `timeout` | any | warning icon, aria label `Timeout`, title `Agent is taking longer than expected to connect` | | `AgentStatus.tsx:241-248`, `site/src/modules/workspaces/health.ts:43` |
| `connected` | agent has no scripts (legacy) | `Ready` | `bg-content-success` with glow shadow | `AgentStatus.tsx:180-184`, `90-98`, `21-22` |
| `connected` | `ready` | `Ready` | `bg-content-success` | `AgentStatus.tsx:185-187` |
| `connected` | `start_timeout`, `start_error` | `Ready` ("Script errors and timeouts do not affect agent connectivity") | `bg-content-success` | `AgentStatus.tsx:188-195` |
| `connected` | `created`, `starting` | `Starting...` | `bg-content-link animate-pulse` | `AgentStatus.tsx:101-112`, `208` |
| `connected` | `shutting_down` | `Stopping...` | `bg-content-link animate-pulse` | `AgentStatus.tsx:130-141`, `196-198` |
| `connected` | `shutdown_timeout` | warning icon, aria label `Shutdown script timeout`, title `Shutdown script is taking longer than expected` | | `AgentStatus.tsx:145-152`, `health.ts:26` |
| `connected` | `shutdown_error` | warning icon, aria label `Shutdown script failed`, title `Shutdown script failed` | | `AgentStatus.tsx:154-162`, `health.ts:21` |
| `connected` | `off` | `Stopped` | `bg-content-secondary` | `AgentStatus.tsx:164-175`, `205-207` |

Other health strings: `Startup script failed`, `Startup script is taking longer than expected`, `Workspace agent is connecting`, `Workspace agent has disconnected`, `Workspace agent is shutting down` (`site/src/modules/workspaces/health.ts:11-49`, `103`).

Agent logs: `WebSocket GET /api/v2/workspaceagents/{agentId}/logs?follow=true&after=0`. Each frame is a JSON array of `WorkspaceAgentLog` = `{id, created_at, output, level, source_id}`. Safari adds `no_compression` (`site/src/api/api.ts:216-238`, `site/src/modules/resources/useAgentLogs.ts:38`, `codersdk/workspaceagents.go:266-272`, parameters `coderd/workspaceagents.go:384-391`). The socket is opened only while the logs panel is shown (`site/src/modules/resources/AgentRow.tsx:186`).

### 4.6 Agent metadata

```text
WebSocket GET /api/v2/workspaceagents/{agentId}/watch-metadata-ws
```

- Web: `watchAgentMetadata(agentId)` (`site/src/api/api.ts:52-58`). Route `coderd/coderd.go:1881`; the SSE variant is `.../watch-metadata` (`coderd/coderd.go:1880`).
- Frames are `ServerSentEvent`. For `type: "data"`, `data` is `WorkspaceAgentMetadata[]` (`site/src/modules/resources/AgentMetadata.tsx:101-111`).
- Element shape (`codersdk/workspaceagents.go:104-127`): `result` = `{collected_at, age, value, error}` where `age` is "the number of seconds since the metadata was collected"; `description` = `{display_name, key, script, interval, timeout}`.
- Items are keyed by `description.key` (`AgentMetadata.tsx:34`). An item is rendered as loading, valid or stale (`AgentMetadata.tsx:19`).
- On socket error the view resets to a skeleton, shows a toast, and retries on a timer (`AgentMetadata.tsx:71-96`). Parse failures toast `Unable to process newest response from server.` (`AgentMetadata.tsx:102-103`).
- The component is rendered for every agent row (`site/src/modules/resources/AgentRow.tsx:537`).

### 4.7 Apps

Apps are part of the workspace payload at `resources[].agents[].apps[]` (`WorkspaceApp`, `codersdk/workspaceapps.go:62-98`): `id`, `url`, `external`, `slug`, `display_name`, `command`, `icon`, `subdomain`, `subdomain_name`, `sharing_level`, `healthcheck`, `health`, `group`, `hidden`, `open_in`, `tooltip`, `statuses`. Health values: `disabled`, `initializing`, `healthy`, `unhealthy` (`codersdk/workspaceapps.go:12-15`). Built-in buttons are driven by `agent.display_apps`: `vscode`, `vscode_insiders`, `web_terminal`, `port_forwarding_helper`, `ssh_helper` (`codersdk/workspaceagents.go:132-136`, `AgentRow.tsx:448`, `496`).

The apps section is shown when the agent is `connected` and has apps, or is `connecting` and is not an external agent (`AgentRow.tsx:156-158`). The list row shows app shortcuts only for apps with health `healthy` or `disabled` that are not `hidden` (`WorkspacesTable.tsx:754`).

How the web builds an app URL, `getAppHref(app, { path, host, workspace, agent, token })` (`site/src/modules/apps/apps.ts:131-168`), first match wins:

1. External app (`app.external` and `app.url` set): use `app.url`. If the URL contains `$SESSION_TOKEN`, is not `http`, and the link is trusted, the placeholder is replaced with a session token (`apps.ts:135-143`, `181-188`, `12`).
2. Command app (`app.command` set): `/@{owner_name}/{workspace.name}.{agent.name}/terminal?app={slug}` (`apps.ts:145-154`).
3. Subdomain app (`host` set, `app.subdomain`, `app.subdomain_name`): `{location.protocol}//{host with "*" replaced by app.subdomain_name}/` (`apps.ts:156-161`).
4. Path app: `{path}/@{owner_name}/{workspace.name}.{agent.name}/apps/{encodeURIComponent(slug)}/`, with the trailing slash "to avoid extra roundtrips" (`apps.ts:163-167`).

`host` is the selected proxy's `wildcard_hostname` and `path` is its `path_app_url` without a trailing slash, both from `GET /api/v2/regions` (`site/src/contexts/ProxyContext.tsx:282-292`, `site/src/api/api.ts:2549-2558`, route `coderd/coderd.go:1484`). `GET /api/v2/applications/host` also exists (`api.ts:2210-2213`).

Apps do their own authentication, separate from the API middleware: "Workspace apps do their own auth and CORS" (`coderd/coderd.go:1203-1208`). The token lookup for app requests prefers the app session cookie, then falls back to the standard extraction, so `Coder-Session-Token` and `Authorization: Bearer` headers are honoured (`coderd/workspaceapps/cookies.go:76-97`). INFERRED: a native client that loads a path app in a web view must attach the header to every request, because the browser cookie flow the dashboard relies on is not available to it. NOT FOUND: a documented native flow for subdomain apps; looked in `coderd/workspaceapps/cookies.go` and `coderd/workspaceapps/db.go`.

### 4.8 Listening ports

```http
GET /api/v2/workspaceagents/{agentId}/listening-ports
```

- Web: `API.getAgentListeningPorts` (`site/src/api/api.ts:2462-2469`). Route `coderd/coderd.go:1884`.
- Response: `{"ports":[{"process_name": string, "network": "tcp", "port": number}]}`. "If there are no ports in the list, nothing should be displayed in the UI" (`codersdk/workspaceagents.go:441-453`).
- Polled every 5 000 ms while the port forward menu is enabled (`site/src/modules/resources/usePortsData.ts:46-52`).
- Shared ports: `GET /api/v2/workspaces/{id}/port-share`, filtered client side by `agent_name` (`usePortsData.ts:54-59`, `api.ts:2471-2475`).
- The button is shown only when port forwarding is available for the agent and proxy wildcard host (`AgentRow.tsx:451-458`).

Port URL, `portForwardURL(host, port, agentName, workspaceName, username, protocol)` (`site/src/utils/portForward.ts:25-55`):

```text
{location.protocol}//{host with "*" replaced by "{port}{s if https}--{agentName}--{workspaceName}--{username}"}
```

The `s` suffix is added when the port share protocol is `https` (`portForward.ts:36-38`). Without a wildcard host the function returns `#` (`portForward.ts:50-54`).

### 4.9 Timings

```http
GET /api/v2/workspacebuilds/{latest_build.id}/timings
```

- Web: `API.workspaceBuildTimings` (`site/src/api/api.ts:2996-3001`). Route `coderd/coderd.go:1954`.
- Fetched only when `latest_build.job.completed_at` is set (`WorkspaceReadyPage.tsx:210-214`).
- Refetched every 1 000 ms until the number of `agent_script_timings` equals the number of agent scripts with `run_on_start` (`WorkspaceReadyPage.tsx:221-232`).
- Response `WorkspaceBuildTimings` (`codersdk/workspacebuilds.go:282-317`): `provisioner_timings[]` = `{job_id, started_at, ended_at, stage, source, action, resource}`; `agent_script_timings[]` = `{started_at, ended_at, exit_code, stage, status, display_name, workspace_agent_id, workspace_agent_name}`; `agent_connection_timings[]` = `{started_at, ended_at, stage, workspace_agent_id, workspace_agent_name}`.
- Rendered by `WorkspaceTimings` at the bottom of the page (`Workspace.tsx:240-244`).

`GET /api/v2/workspaces/{id}/timings` also exists (`coderd/coderd.go:1930`). NOT FOUND: a call to it from `WorkspaceReadyPage.tsx`.

## 5. Schedule

The schedule block in the top bar is shown when the workspace will auto stop (it is on and `latest_build.deadline` is set) or will auto start (it is off and `autostart_schedule` is set) (`site/src/pages/WorkspacePage/WorkspaceScheduleControls.tsx:292-308`). "On" means `latest_build.transition === "start"` and `latest_build.job.status === "succeeded"` (`site/src/utils/workspace.tsx:155-159`). The whole right side of the top bar (schedule, notifications, status, actions) is hidden when status is `deleted` or `deleting` (`site/src/pages/WorkspacePage/WorkspaceTopbar.tsx:112-114`, `218-224`).

### 5.1 Autostop display

`autostopDisplay(workspace, activityStatus, template)` (`site/src/utils/schedule.tsx:81-175`):

| Condition | Message |
|---|---|
| On, deadline set, activity `connected`, and `latest_build.max_deadline` is within 2 hours | `Required to stop soon` (`danger`, rendered with class `text-content-destructive`, `WorkspaceScheduleControls.tsx:205`), tooltip title `Upcoming stop required` |
| On, deadline already passed | `Workspace is shutting down` |
| On, deadline in the future | `Stop {relative time}`, for example `Stop in 3 hours`. `danger` when less than one hour remains (`schedule.tsx:177-187`). Tooltip `This workspace will be stopped on {MMMM D [at] h:mm A}` plus the reason. |
| Not on, `ttl_ms` empty or below 1 | `Manual` |
| Not on, `ttl_ms` set | `Stop {humanized duration} after start` |

Fields: `latest_build.deadline`, `latest_build.max_deadline`, `ttl_ms` (`codersdk/workspaces.go:55`).

Activity status (`site/src/modules/workspaces/activity.ts:11-45`): `notRunning` unless status is `running`; `ready` when recently built, used within 2 minutes and healthy; `connected` when `last_used_at` is within 2 minutes; otherwise `inactive`. When the status is `connected`, the autostop text and controls are hidden behind the clock icon unless the user taps it or a required stop is within 2 hours (`WorkspaceScheduleControls.tsx:185-200`).

### 5.2 Extending or shortening the deadline

- Controls: two buttons, `Subtract 1 hour from deadline` and `Add 1 hour to deadline`. Shown only with permission `updateWorkspace`, and only when the workspace is on and has a deadline (`WorkspaceScheduleControls.tsx:211-248`, `300-302`).
- Each press changes the deadline by exactly one hour, updates the cached workspace optimistically, and sends the request after a 500 ms debounce (`WorkspaceScheduleControls.tsx:169-176`, `219-221`, `237-239`).
- Request: `PUT /api/v2/workspaces/{id}/extend` with `{"deadline": "{ISO 8601}"}` (`site/src/api/api.ts:1897-1904`, `site/src/api/queries/workspaces.ts:323-331`). Route `coderd/coderd.go:1918`.
- Success toast: `Shutdown time for "{name}" updated successfully.` Failure toast: server message or `Failed to update shutdown time for "{name}". Please try again.`, and the optimistic value is rolled back (`WorkspaceScheduleControls.tsx:147-167`).

Client limits (`site/src/utils/schedule.tsx:189-229`):

- Minimum deadline: now + 30 minutes (`deadlineExtensionMin`).
- Maximum deadline: `latest_build.updated_at` + 24 hours (`deadlineExtensionMax`).
- The minus button is disabled when fewer than 1 whole hour separates the deadline from the minimum; the plus button likewise against the maximum (`WorkspaceScheduleControls.tsx:124-130`).

Server limits (`coderd/workspaces.go:1725-1799`, `3198-3210`, `59-60`):

- The new deadline must be at least 29 minutes in the future: `new deadline must be at least 30 minutes in the future`.
- It must not be before the job completion time.
- It must not be after `max_deadline` when the template imposes one: `Cannot extend workspace beyond max deadline.`
- Rejected with a message when: the workspace is a prebuild (`Deadline extension is not supported for prebuilt workspaces`), the latest transition is not start (`Workspace must be started, current status: ...`), the build is still running (`Workspace is still building!`), or there is no deadline (`Workspace shutdown is manual.`).

NOT FOUND: a server-side 24 hour cap. The 24 hour maximum is client only (`schedule.tsx:190`, `197-207`).

### 5.3 Autostart and autostop settings

Autostart display when the workspace is off: `Starts at {text}`, where the text is `cronstrue` output of `autostart_schedule` with the timezone prefix stripped and the word `At` removed, or `Manual` when there is no schedule (`WorkspaceScheduleControls.tsx:101-105`, `site/src/utils/schedule.tsx:56-68`). The text links to `settings/schedule` (`WorkspaceScheduleControls.tsx:272-290`).

Editing happens on `/@{owner}/{name}/settings/schedule`, which sends only what changed (`site/src/pages/WorkspaceSettingsPage/WorkspaceSchedulePage/WorkspaceSchedulePage.tsx:199-212`):

| Setting | Request | Body | Source |
|---|---|---|---|
| Autostart | `PUT /api/v2/workspaces/{id}/autostart` | `{"schedule": "CRON_TZ={IANA zone} {min} {hour} * * {dow}"}`. Example from the SDK: `CRON_TZ=US/Central 30 9 * * 1-5`. `CRON_TZ` defaults to UTC. Omitting `schedule` disables autostart. | `site/src/api/api.ts:1597-1607`, `codersdk/workspaces.go:334-339`, route `coderd/coderd.go:1910-1912` |
| Autostop | `PUT /api/v2/workspaces/{id}/ttl` | `{"ttl_ms": {milliseconds}}`. `null` disables autostop. | `api.ts:1609-1617`, `codersdk/workspaces.go:357-362`, route `coderd/coderd.go:1913-1915` |

Related fields on `Workspace`: `autostart_schedule`, `ttl_ms`, `next_start_at` (`codersdk/workspaces.go:54-55`, `75`). `GET /api/v2/workspaces/{id}/resolve-autostart` exists (`api.ts:2799-2806`). The notification `Autostart has been disabled for your workspace.` is defined at `WorkspaceNotifications.tsx:68`.

## 6. Terminal (reconnecting PTY)

### 6.1 URL

```text
WebSocket GET {base}/api/v2/workspaceagents/{agentId}/pty
  ?reconnect={uuid v4}
  &client_session_id={session id}
  &height={rows}
  &width={cols}
  &command={optional}
  &container={optional}
  &container_user={optional, only with container}
```

Built by `terminalWebsocketUrl` (`site/src/utils/terminal.ts:3-54`). Route: `coderd/workspaceapps/proxy.go:181`, handler `proxy.go:773-880`. The route is part of the workspace app server, not the regular agent routes (`coderd/coderd.go:1892`).

| Parameter | Web behaviour | Server behaviour | Source |
|---|---|---|---|
| `reconnect` | A UUID v4 generated by the client and kept in the page URL so a reload reattaches to the same session | Required, must be a UUID | `site/src/pages/TerminalPage/TerminalPage.tsx:42-45`, `140-154`, `proxy.go:812` |
| `client_session_id` | New ID per page load, for log correlation | Read for tracing and passed to the agent | `TerminalPage.tsx:46-49`, `terminal.ts:15`, `proxy.go:802`, `863-868` |
| `height`, `width` | Current terminal rows and columns, or `24` and `80` if not yet measured | Unsigned ints, default `80` each | `site/src/modules/terminal/WorkspaceTerminal.tsx:445-448`, `terminal.ts:19-20`, `proxy.go:813-814` |
| `command` | Optional. From an app's `command` (trusted) or from the `?command=` page parameter after a consent dialog | Passed to the agent | `TerminalPage.tsx:65-86`, `233-244`, `terminal.ts:16-18`, `proxy.go:871` |
| `container`, `container_user` | Optional, for devcontainers | Passed to the agent | `terminal.ts:21-26`, `proxy.go:815-816`, `872-873` |
| `backend_type` | Not sent by the web | Optional. "Supported values are "screen" and "buffered"." | `proxy.go:817`, `874`, `codersdk/workspacesdk/workspacesdk.go:417-420` |

`base` is the page origin, or the selected workspace proxy's path app URL (`TerminalPage.tsx:128-132`, `211`, `terminal.ts:28-33`). When a proxy base URL is used the web first calls `POST /api/v2/applications/reconnecting-pty-signed-token` with `{"url": "{full ws url}", "agentID": "{agentId}"}` and header `baggage: client_session_id={sessionId}`, then appends `coder_signed_app_token_23db1dde={signed_token}` to the query (`terminal.ts:36-51`, `site/src/api/api.ts:2808-2815`, `codersdk/client.go:78`). That route is registered in the enterprise router (`enterprise/coderd/coderd.go:416`). Against the primary URL no signed token is needed (`terminal.ts:36-40`).

The agent is chosen from the workspace page URL `/@{owner}/{workspace}[.{agent}]/terminal`: the named agent, or the first agent when no name is given (`TerminalPage.tsx:55-63`, `site/src/utils/workspace.tsx:283-292`, `site/src/modules/apps/apps.ts:85-99`).

### 6.2 Messages

Client to server: binary frames containing UTF-8 JSON, produced by `new TextEncoder().encode(JSON.stringify(payload))` (`WorkspaceTerminal.tsx:75-77`). The server type is `ReconnectingPTYRequest` = `{"data": string, "height": uint16, "width": uint16}`, all `omitempty` (`codersdk/workspacesdk/agentconn.go:246-253`).

| Purpose | Payload | Source |
|---|---|---|
| Keyboard input | `{"data": "{typed characters}"}` | `WorkspaceTerminal.tsx:452-454` |
| Resize | `{"height": {rows}, "width": {cols}}`. Non-positive sizes are not sent. | `WorkspaceTerminal.tsx:455-468` |
| Initial size after open and after each reconnect | same resize payload | `WorkspaceTerminal.tsx:491-509`, `554-571` |

Server to client: raw terminal output bytes as binary frames, written straight into the terminal emulator (`WorkspaceTerminal.tsx:510`, `542-553`). The server accepts the socket with compression disabled and pipes it as a binary stream (`proxy.go:826-843`). "Raw terminal output will be read from the returned net.Conn" (`agentconn.go:256-257`).

Connection lifecycle in the web: exponential backoff reconnect `new ExponentialBackoff(1000, 6)`; status becomes `connected` on open and `disconnected` on error or close, with input disabled while disconnected (`WorkspaceTerminal.tsx:488-490`, `512-541`). While connected the page reports usage every 60 s with `POST /api/v2/workspaces/{id}/usage` body `{"agent_id": "...", "app_name": "reconnecting-pty"}` (`TerminalPage.tsx:92-100`, `site/src/api/queries/workspaces.ts:549-577`, `site/src/api/api.ts:2903-2913`).

Server errors: missing or invalid parameters give HTTP 400 `Invalid query parameters.` before the upgrade (`proxy.go:818-824`); an unreachable agent closes the socket with an internal error status and reason `dial workspace agent: ...` (`proxy.go:848-859`); a PTY failure closes with `dial: ...` (`proxy.go:876-880`).

### 6.3 Auth for a non-browser client

- The browser relies on its session cookie. A non-browser client must send the token as a header on the upgrade request. The Go SDK does exactly this: it clears the cookie jar and sets `Coder-Session-Token` unless a signed token is used (`codersdk/workspacesdk/workspacesdk.go:427-467`).
- Token lookup for this route: app session cookie first, then the standard order (session cookie, `coder_session_token` query, `Coder-Session-Token` header, `Authorization: Bearer`) (`coderd/workspaceapps/cookies.go:76-97`, `coderd/workspaceapps/provider.go:62`).
- The key is then validated by the same `ExtractAPIKey` logic as the API (`coderd/workspaceapps/db.go:132-146`), so an OAuth2 access token sent only as `?coder_session_token=` is refused here too (`coderd/httpmw/apikey.go:613-638`).
- Origin: the socket is accepted with `OriginPatterns` set to the dashboard URL host and the access URL host: "Always allow websockets from the primary dashboard URL" (`proxy.go:826-834`). NOT FOUND: the exact rule for a request with no `Origin` header, which lives in the `github.com/coder/websocket` dependency outside this repository. INFERRED: send no `Origin` header, or one that matches the deployment host.

## 7. Index

| Feature | Method | Path | `api.ts` function |
|---|---|---|---|
| List workspaces | GET | `/api/v2/workspaces?q=&limit=&offset=` | `getWorkspaces` (`api.ts:1309`) |
| Workspace by ID | GET | `/api/v2/workspaces/{workspaceId}` | `getWorkspace` (`api.ts:1297`) |
| Workspace by owner and name | GET | `/api/v2/users/{username}/workspace/{workspaceName}?include_deleted=true` | `getWorkspaceByOwnerAndName` (`api.ts:1317`) |
| Watch workspace | WebSocket | `/api/v2/workspaces/{workspaceId}/watch-ws` | `watchWorkspace` (`api.ts:63`) |
| Create build (start, stop, delete) | POST | `/api/v2/workspaces/{workspaceId}/builds` | `postWorkspaceBuild` (`api.ts:1391`) |
| Start | POST | `/api/v2/workspaces/{workspaceId}/builds` | `startWorkspace` (`api.ts:1411`) |
| Stop | POST | `/api/v2/workspaces/{workspaceId}/builds` | `stopWorkspace` (`api.ts:1426`) |
| Delete | POST | `/api/v2/workspaces/{workspaceId}/builds` | `deleteWorkspace` (`api.ts:1436`) |
| Restart (stop, wait, start) | POST x2 plus polling | `/api/v2/workspaces/{workspaceId}/builds` | `restartWorkspace` (`api.ts:1485`) |
| Retry (cleanup stop, start) | POST | `/api/v2/workspaces/{workspaceId}/builds` | `retryWorkspace` (`api.ts:1512`) |
| Update to active version | GET then POST | `/api/v2/templates/{templateId}`, `/api/v2/workspaces/{workspaceId}/builds` | `updateWorkspace` (`api.ts:2785`) |
| Change version | POST | `/api/v2/workspaces/{workspaceId}/builds` | `changeWorkspaceVersion` (`api.ts:2754`) |
| Poll a build | GET | `/api/v2/users/{username}/workspace/{workspaceName}/builds/{buildNumber}` | `getWorkspaceBuildByNumber` (`api.ts:1330`), `waitForBuild` (`api.ts:1362`) |
| Build by ID | GET | `/api/v2/workspacebuilds/{buildId}` | `getWorkspaceBuild` (`api.ts:1342`) |
| Cancel build | PATCH | `/api/v2/workspacebuilds/{buildId}/cancel?expect_status=` | `cancelWorkspaceBuild` (`api.ts:1443`) |
| Build history | GET | `/api/v2/workspaces/{workspaceId}/builds?limit=&offset=` | `getWorkspaceBuilds` (`api.ts:1866`) |
| Build logs (snapshot) | GET | `/api/v2/workspacebuilds/{buildId}/logs` | `getWorkspaceBuildLogs` (`api.ts:1877`) |
| Build logs (stream) | WebSocket | `/api/v2/workspacebuilds/{buildId}/logs?follow=true&after=-1` | `watchBuildLogsByBuildId` (`api.ts:250`) |
| Build parameters | GET | `/api/v2/workspacebuilds/{buildId}/parameters` | `getWorkspaceBuildParameters` (`api.ts:2671`) |
| Build timings | GET | `/api/v2/workspacebuilds/{buildId}/timings` | `workspaceBuildTimings` (`api.ts:2996`) |
| Evaluate parameters | POST | `/api/v2/templateversions/{versionId}/dynamic-parameters/evaluate` | `getTemplateVersionDynamicParameters` (`api.ts:1126`), `getDynamicParameters` (`api.ts:2704`) |
| Favorite | PUT | `/api/v2/workspaces/{workspaceId}/favorite` | `putFavoriteWorkspace` (`api.ts:2895`) |
| Unfavorite | DELETE | `/api/v2/workspaces/{workspaceId}/favorite` | `deleteFavoriteWorkspace` (`api.ts:2899`) |
| Extend deadline | PUT | `/api/v2/workspaces/{workspaceId}/extend` | `putWorkspaceExtension` (`api.ts:1897`) |
| Set autostop | PUT | `/api/v2/workspaces/{workspaceId}/ttl` | `putWorkspaceAutostop` (`api.ts:1609`) |
| Set autostart | PUT | `/api/v2/workspaces/{workspaceId}/autostart` | `putWorkspaceAutostart` (`api.ts:1597`) |
| Resolve autostart | GET | `/api/v2/workspaces/{workspaceId}/resolve-autostart` | `getWorkspaceResolveAutostart` (`api.ts:2799`) |
| Automatic updates policy | PUT | `/api/v2/workspaces/{workspaceId}/autoupdates` | `updateWorkspaceAutomaticUpdates` (`api.ts:1469`) |
| Activate or mark dormant | PUT | `/api/v2/workspaces/{workspaceId}/dormant` | `updateWorkspaceDormancy` (`api.ts:1456`) |
| Rename and other patches | PATCH | `/api/v2/workspaces/{workspaceId}` | `patchWorkspace` (`api.ts:1580`) |
| Report usage | POST | `/api/v2/workspaces/{workspaceId}/usage` | `postWorkspaceUsage` (`api.ts:2903`) |
| Permission checks | POST | `/api/v2/authcheck` | `checkAuthorization` (`api.ts:566`) |
| Template | GET | `/api/v2/templates/{templateId}` | `getTemplate` (`api.ts:971`) |
| Templates list (filter options) | GET | `/api/v2/templates` | `getTemplates` (`api.ts:979`) |
| Template version | GET | `/api/v2/templateversions/{versionId}` | `getTemplateVersion` (`api.ts:1021`) |
| Deployment config (debug mode flag) | GET | `/api/v2/deployment/config` | `getDeploymentConfig` (`api.ts:2519`) |
| Agent metadata stream | WebSocket | `/api/v2/workspaceagents/{agentId}/watch-metadata-ws` | `watchAgentMetadata` (`api.ts:52`) |
| Agent logs (snapshot) | GET | `/api/v2/workspaceagents/{agentId}/logs` | `getWorkspaceAgentLogs` (`api.ts:1887`) |
| Agent logs (stream) | WebSocket | `/api/v2/workspaceagents/{agentId}/logs?follow=true&after=0` | `watchWorkspaceAgentLogs` (`api.ts:216`) |
| Agent containers stream | WebSocket | `/api/v2/workspaceagents/{agentId}/containers/watch` | `watchAgentContainers` (`api.ts:113`) |
| Listening ports | GET | `/api/v2/workspaceagents/{agentId}/listening-ports` | `getAgentListeningPorts` (`api.ts:2462`) |
| Shared ports | GET | `/api/v2/workspaces/{workspaceId}/port-share` | `getWorkspaceAgentSharedPorts` (`api.ts:2471`) |
| Proxy regions (app host and path) | GET | `/api/v2/regions` | `getWorkspaceProxyRegions` (`api.ts:2549`) |
| Applications host | GET | `/api/v2/applications/host` | `getApplicationsHost` (`api.ts:2210`) |
| Terminal | WebSocket | `/api/v2/workspaceagents/{agentId}/pty?reconnect=&height=&width=...` | none in `api.ts`; `terminalWebsocketUrl` in `site/src/utils/terminal.ts:3` |
| Terminal signed token (proxies) | POST | `/api/v2/applications/reconnecting-pty-signed-token` | `issueReconnectingPTYSignedToken` (`api.ts:2808`) |
