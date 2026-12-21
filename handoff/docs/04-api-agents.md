# 04. Coder Agents HTTP API contract (chats)

This document lists every HTTP call the web frontend makes for Coder Agents, read from the source at commit `5f61a045ab6c50b93603b520fea62f2911ac232a`. Streaming endpoints are in `05-realtime.md`.

Markers used in this document:

- `INFERRED:` the statement is deduced from code that was read, but is not stated by that code directly.
- `NOT FOUND:` the item was looked for and not located. The places searched are named.

Citation shorthand. All paths are relative to the repository root.

| Shorthand            | Full path                         |
|----------------------|-----------------------------------|
| `api.ts`             | `site/src/api/api.ts`             |
| `queries/chats.ts`   | `site/src/api/queries/chats.ts`   |
| `exp_chats.go`       | `coderd/exp_chats.go`             |
| `chat_routes.go`     | `coderd/chat_routes.go`           |
| `ARCHITECTURE.md`    | `coderd/x/chatd/ARCHITECTURE.md`  |
| `chatProjects.ts`    | `site/src/api/queries/chatProjects.ts` |
| `chatProjectSkills.ts` | `site/src/api/queries/chatProjectSkills.ts` |
| `aiProviders.ts`     | `site/src/api/queries/aiProviders.ts` |

Inside a table, a bare `:N` cite refers to the file named in that column's header. Every other file is cited with its full path. Type names refer to `site/src/api/typesGenerated.ts` (TypeScript) and `codersdk/chats.go` (Go). They have the same names in both.

All chat methods in `api.ts` live on `API.experimental` (`api.ts:489-492`, class at `api.ts:3229`), even when the route is under `/api/v2`. The class comment says the methods "span stable and experimental endpoints" (`api.ts:3224-3225`).

## 1. Conventions

### 1.1 Base URL

- The web client uses same-origin relative paths such as `/api/v2/chats` (`api.ts:3306`). An external host can be set with `API.setHost`, which sets the axios `baseURL` (`api.ts:4473-4475`).
- Stable chat routes are mounted under `/api/v2` (`coderd/coderd.go:1466`, `coderd/coderd.go:1502`). Routes that were not promoted are under `/api/experimental` (`coderd/coderd.go:1345`, `coderd/coderd.go:1398-1404`).
- `/api/v2/chats/model-configs`, `/api/v2/chats/projects` and `/api/experimental/chats/config` are reserved and always return 404 (`chat_routes.go:26-35`, `chat_routes.go:119-126`).

### 1.2 Authentication accepted by coderd

`APITokenFromRequest` reads the token from these places, in this priority order (`coderd/httpmw/apikey.go:1015-1058`):

1. Cookie `coder_session_token` (`codersdk/client.go:35`).
2. Query parameter `coder_session_token`.
3. Header `Coder-Session-Token` (`codersdk/client.go:39`).
4. Header `Authorization: Bearer <token>` (prefix compared case-insensitively, `coderd/httpmw/apikey.go:1060-1068`).
5. Query parameter `access_token`.

Facts that follow from the code:

- A token has the form `<id>-<secret>` with exactly one `-` (`coderd/httpmw/apikey.go:1092-1099`).
- OAuth2 provider app tokens (`LoginTypeOAuth2ProviderApp`) are refused with 401 when the token is found only in the URL query string, with message "OAuth2 access token in the URL query string was ignored." (`coderd/httpmw/apikey.go:613-638`, `coderd/httpmw/apikey.go:158-160`). Ordinary Coder session tokens still work in the query string (`coderd/httpmw/apikey.go:613-615`).
- OAuth2 provider app tokens are also checked for audience (RFC 8707). The expected audience is the deployment access URL (`coderd/httpmw/apikey.go:735-748`, `coderd/httpmw/apikey.go:962-981`). A token with no stored audience is allowed (`coderd/httpmw/apikey.go:790-793`). A mismatch returns 403 with message "Token audience validation failed" (`coderd/httpmw/apikey.go:744-746`).
- Missing token returns 401 with message "You are signed out or your session has expired. Please sign in again to continue." (`coderd/httpmw/apikey.go:149`, `coderd/httpmw/apikey.go:557-565`). Expired key returns 401 (`coderd/httpmw/apikey.go:308-316`). Non-active user returns 401 (`coderd/httpmw/apikey.go:767-771`).
- 401 and 403 responses from the auth middleware carry a `WWW-Authenticate` header (`coderd/httpmw/apikey.go:662-665`).
- Interactive login sessions get a sliding expiry refresh on use. Tokens with login type `token` do not (`coderd/httpmw/apikey.go:471-481`).

What the web client sends:

- In a normal browser session it relies on the cookie. The axios instance has no token header unless `API.setSessionToken` was called (`api.ts:4463-4471`).
- In embedded mode (VS Code webview) the page calls `API.setSessionToken(token)`, which sets the `Coder-Session-Token` default header on every axios request (`api.ts:4463-4465`, `site/src/pages/AgentsPage/components/EmbedContext.tsx:52-56`).
- The Go SDK authenticates with the `Coder-Session-Token` header, including on WebSocket dials (`codersdk/credentials.go:44-55`, `codersdk/client.go:375-402`).

### 1.3 CSRF

- The web client attaches `X-CSRF-TOKEN` to every axios request when the page has a `csrf-token` meta tag (`api.ts:4372-4401`).
- coderd's CSRF middleware runs on every route (`coderd/coderd.go:1220`). It exempts a request when no `coder_session_token` cookie is present (`coderd/httpmw/csrf.go:76-81`), when the `Coder-Session-Token` header equals the cookie (`coderd/httpmw/csrf.go:83-88`), when the `coder_session_token` query parameter equals the cookie (`coderd/httpmw/csrf.go:90-94`), or when the request has an `Authorization: Bearer` header (`coderd/httpmw/csrf.go:110-114`). GET requests are exempt by default (`coderd/httpmw/csrf.go:44`).
- If a cookie and a `Coder-Session-Token` header are both sent and differ, non-GET requests fail with a plain-text 400 "CSRF error encountered..." (`coderd/httpmw/csrf.go:23-38`). The body is not JSON.

### 1.4 Errors

- Error bodies are `codersdk.Response`: `{ "message": string, "detail"?: string, "validations"?: [{ "field": string, "detail": string }] }` (`codersdk/client.go:793-816`).
- The frontend type is `ApiErrorResponse` (`site/src/api/errors.ts:10-14`). Helpers: `isApiError` (`site/src/api/errors.ts:20-26`), `getErrorMessage` returns `message` or a caller default (`site/src/api/errors.ts:74-91`), `getErrorDetail` returns `detail`, else joined validation details (`site/src/api/errors.ts:107-137`), `getErrorStatus` (`site/src/api/errors.ts:139-145`).
- axios treats 2xx and 304 as success (`api.ts:4385-4387`).
- Any 401 response signs the user out through a global axios interceptor (`site/src/contexts/auth/RequireAuth.tsx:38-48`).
- Chat lifecycle hook failures add a `kind` field to the body: `ChatHookDeniedResponse` (403, `kind: "hook_denied"`) and `ChatHookDispatchFailedResponse` (502, `kind: "hook_dispatch_failed"`) (`codersdk/chats.go:2459-2473`, `exp_chats.go:125-150`, `exp_chats.go:161-183`). The create form renders these two cases specially (`site/src/pages/AgentsPage/components/AgentCreateForm.tsx:952-976`). The chat page maps them to a client error with that kind (`site/src/pages/AgentsPage/AgentChatPage/AgentChatPage.tsx:530-551`).
- When the chat daemon is not running (AI Gateway disabled), operations that create, mutate or stream a chat return 503 with message "AI Gateway must be enabled for Coder Agents functionality. Please contact your deployment administrator." (`exp_chats.go:240-258`). Pure reads such as `getChat` do not check this (`exp_chats.go:244-248`).
- Usage-limit failures in synchronous generation are returned as 409 (`exp_chats.go:189-200`).
- Rate limiting returns 429 with message "You've been rate limited for sending more than N requests in D." (`coderd/httpmw/ratelimit.go:76-95`).
- An invalid UUID path segment returns 400 "Invalid UUID ..." (`coderd/httpmw/httpmw.go:28-29`). A chat that does not exist or that the caller cannot read returns 404 (`coderd/httpmw/chatparam.go:26-33`).

### 1.5 Pagination

- Chat list: `limit`, `offset` (non-negative int32) and `after_id` (UUID) are parsed by `ParsePagination` (`coderd/pagination.go:14-34`). `limit=0` or omitted means the server default of 50 (`coderd/database/queries/chats.sql:849-852`). The web client uses `limit` plus `offset` only, with a page size of 50 (`queries/chats.ts:1234`, `queries/chats.ts:1343-1352`). It decides there is no next page when a page has fewer than `limit` rows (`queries/chats.ts:1336-1341`).
- Chat list ordering: pinned chats first by ascending `pin_order`, then `updated_at` descending, then `id` descending. Only root chats are returned at the top level (`coderd/database/queries/chats.sql:836-847`).
- Messages: integer cursors `before_id` and `after_id`, plus `limit` (1 to 200, default 50). See section 3.1.
- `getURLWithSearchParams` drops keys whose value is `undefined` or `""` (`api.ts:134-151`).

### 1.6 Time and ID formats

- Timestamps are JSON strings in RFC 3339 `date-time` format (for example `Chat.created_at`, `codersdk/chats.go:194-195`). The frontend compares `updated_at` values down to nanosecond fractions, so fractional seconds of up to 9 digits must be parsed (`queries/chats.ts:640-668`).
- Chat, organization, user, workspace, project, model and file IDs are UUID strings (`codersdk/chats.go:159-170`).
- Message IDs and queued message IDs are 64-bit integers (`codersdk/chats.go:495`, `codersdk/chats.go:2161`).
- The nil UUID `00000000-0000-0000-0000-000000000000` is a wire value that clears `workspace_id` or `project_id` in `PATCH /api/v2/chats/{chat}` (`queries/chats.ts:1866-1869`, `queries/chats.ts:1953-1956`).
- An empty string is the wire value that clears `plan_mode` (`api.ts:3208`, `queries/chats.ts:1252-1259`).
- `Chat.pin_order` is an int32. `0` means not pinned (`codersdk/chats.go:1021-1030`).
- Inline file bytes (`ChatFilePart.data`) are base64 strings (`codersdk/chats.go:633-634`).

### 1.7 Middleware, gates and limits

- `/api/v2` and `/api/experimental` both apply the API rate limiter and CLI telemetry middleware (`coderd/coderd.go:1349-1352`, `coderd/coderd.go:1470-1473`). The rate limiter keys by user when a valid key is present (`coderd/httpmw/ratelimit.go:98-109`).
- All `/chats` routes require an API key (`chat_routes.go:25`, `chat_routes.go:117`). The one exception is `GET /api/v2/chats/files/{file}/download`, which is authenticated by a signed token (`chat_routes.go:18-23`).
- `/api/v2/chats/files/*` has an extra files rate limit per endpoint (`chat_routes.go:40-41`). `POST /api/v2/chats/{chat}/workspace-files` has a per-caller files rate limit (`chat_routes.go:94-97`).
- Project ACL routes require experiment `chat-project-sharing`, except on dev builds (`chat_routes.go:149-150`, `coderd/httpmw/experiments.go:50-61`, `codersdk/deployment.go:5537`). When the experiment is off the route returns 403 (`coderd/httpmw/experiments.go:36`).
- Chat ACL routes return 403 "Chat sharing is disabled for this deployment." when chat sharing is disabled (`coderd/exp_chats_acl.go:275-287`).
- NOT FOUND: a route-level experiment gate for the other chat routes. Looked in `chat_routes.go` (whole file) and the mount points in `coderd/coderd.go:1345-1415` and `coderd/coderd.go:1466-1508`.
- Chat creation and tool-result bodies are limited to 256 KiB (`exp_chats.go:80-82`, `exp_chats.go:1309`). Chat file uploads are limited to 10 MiB (`codersdk/chats.go:55-57`, `exp_chats.go:7189`).
- Title length limit: 200 Unicode code points after trimming (`codersdk/chats.go:937-939`, `exp_chats.go:2616-2627`).

### 1.8 React Query key families

These are the cache keys the web client uses. They matter because mutations below are described in terms of them.

| Key                                              | Meaning                                         | Source                          |
|--------------------------------------------------|-------------------------------------------------|---------------------------------|
| `["chats","collections","list", params]`         | Sidebar chat list (infinite)                    | `queries/chats.ts:24`, `:1323`  |
| `["chats","collections","search", {q}]`          | Search results                                  | `queries/chats.ts:26`, `:1425`  |
| `["chats","collections","project-list", id, ...]`| Chats of one project                            | `queries/chats.ts:33-36`, `:1376-1383` |
| `["chats","collections","by-workspace", ids]`    | Workspace to chat map                           | `queries/chats.ts:38-41`, `:111` |
| `["chats","entities", chatId]`                   | One chat                                        | `queries/chats.ts:43-46`        |
| `["chats","entities", chatId, "acl"]`            | Chat ACL                                        | `queries/chats.ts:1456-1457`    |
| `["chats","entities", chatId, "prompts"]`        | Prompt history                                  | `queries/chats.ts:1540-1541`    |
| `["chats","entities", chatId, "attachments", beforeId]` | Attachments                              | `queries/chats.ts:1551-1557`    |
| `["chats","entities", chatId, "diff-contents", origin, branch]` | Diff text                        | `queries/chats.ts:1096-1097`, `:2581-2589` |
| `["chats","entities", chatId, "debug-runs", ...]`| Debug runs                                      | `queries/chats.ts:2333-2337`    |
| `["chatStore", chatId]`                          | Message store (messages, queue, stream state)   | `queries/chats.ts:1525`         |
| `["chats","files", fileId, "text"]`              | File text                                       | `queries/chats.ts:48`, `:3147-3148` |
| `["chats","analytics","cost","tree", rootChatId]`| Chat cost                                       | `queries/chats.ts:50`, `:3163-3164` |
| `["chats","config", ...]`                        | Config endpoints                                | `queries/chats.ts:52`           |
| `["chat-projects"]`                              | Project list                                    | `site/src/api/queries/chatProjects.ts:10` |
| `["chat-project-skills", projectId]`             | Project skills                                  | `site/src/api/queries/chatProjectSkills.ts:11-12` |
| `["mcp","servers", org]`                         | MCP server configs                              | `queries/chats.ts:3227-3229`    |

Helper names used below: `invalidateChatListQueries` invalidates both the list and project-list families (`queries/chats.ts:1046-1050`). `invalidateChatEntity` invalidates one chat exactly (`queries/chats.ts:1037-1044`). `invalidateChatSearches` (`queries/chats.ts:1081-1084`). `invalidateChatsByWorkspace` (`queries/chats.ts:1061-1064`). `invalidateChatDebugRuns` (`queries/chats.ts:1086-1092`). `invalidateChatPrompts` (`queries/chats.ts:1107-1114`).

## 2. Chats

### 2.1 List chats

`GET /api/v2/chats`

- Server: `listChats` (`exp_chats.go:467`), route `chat_routes.go:37`.
- Frontend: `getChats` (`api.ts:3295-3310`). Used by `infiniteChats` (`queries/chats.ts:1371-1374`), `infiniteProjectFolderChats` (`queries/chats.ts:1386-1396`), `projectChats` (`queries/chats.ts:1399-1423`) and `chatSearch` (`queries/chats.ts:1428-1436`).
- Query parameters (`exp_chats.go:459-464`):

| Name         | Type            | Default | Notes |
|--------------|-----------------|---------|-------|
| `q`          | string          | none    | Search query, see below. |
| `limit`      | int             | server default 50 | Web sends `50`. |
| `offset`     | int             | 0       | Web sends `(page-1)*50`. |
| `after_id`   | UUID            | none    | Accepted by the server. The `api.ts` type lists it (`api.ts:3297`) but no query in `queries/chats.ts` sends it. |
| `project_id` | UUID            | none    | Only chats in this project. Nil UUID or invalid value returns 400 (`exp_chats.go:529-537`). |
| `label`      | repeated string | none    | `key:value`, AND logic (`exp_chats.go:486-511`). NOT FOUND in the web client: no caller in `api.ts` or `queries/chats.ts` sends `label`. |

- `q` syntax accepted by the server: `title:`, `archived:bool`, `has_unread:bool`, `status:` (values `waiting`, `running`, `error`, `requires_action`, `interrupting`, `paused`, comma-separated or repeated), `pr_status:` (`draft`, `open`, `merged`, `closed`, `none`), `source:` (`created_by_me`, `shared_with_me`), `diff_url:`, `pr:`, `repo:`, `pr_title:`, `search:`. Bare terms are not supported (`exp_chats.go:459`).
- `q` as built by the sidebar (`queries/chats.ts:1297-1321`): always `archived:<true|false>`. Then optionally `pr_status:<csv>`, `has_unread:<true|false>`, `status:<csv>` (selecting `running` also adds `interrupting`), `source:<csv>`. Parts are joined with a single space. The project page sends `q=archived:false` (`queries/chats.ts:1416`). Search sends the user's `q` with `limit=50` and no offset (`queries/chats.ts:1235`, `queries/chats.ts:1432-1435`).
- Response: 200, `Chat[]`. Each root chat embeds its child (subagent) chats in `children`, filtered by the same archived filter (`exp_chats.go:579-594`, `codersdk/chats.go:220-225`). List responses leave `queued_for_capacity` false (`codersdk/chats.go:211-213`).
- Frontend options: `refetchOnWindowFocus: true`, `retry: 3` for sidebar lists (`queries/chats.ts:1366-1367`). When the read filter is `read` or `unread`, rows are also filtered client-side by `has_unread` (`queries/chats.ts:1355-1365`).
- Errors: 400 "Invalid chat search query." with `validations` (`exp_chats.go:478-484`).

### 2.2 Get one chat

`GET /api/v2/chats/{chat}`

- Server: `getChat` (`exp_chats.go:1836`), route `chat_routes.go:79`.
- Frontend: `getChat` (`api.ts:3458-3467`). Queries: `chat(chatId)` (`queries/chats.ts:1438-1442`) and `openChat(chatId)` (`queries/chats.ts:1449-1454`).
- Response: 200, `Chat`. Only this endpoint sets `inline_mcp_servers` (`codersdk/chats.go:216-219`). It derives `queued_for_capacity` (`codersdk/chats.go:211-213`).
- Polling: `openChat` refetches every 5000 ms while `status === "running"` and the chat is not archived, foreground only (`queries/chats.ts:1444-1454`). The chat page also polls every 30000 ms while the chat's agent binding is unresolved (`site/src/pages/AgentsPage/AgentChatPage/AgentChatPage.tsx:114`, `site/src/pages/AgentsPage/AgentChatPage/AgentChatPage.tsx:158-181`).
- Errors: 404 is rendered as a "not found" view (`site/src/pages/AgentsPage/AgentChatPage/AgentChatPage.tsx:836`).

### 2.3 Create chat

`POST /api/v2/chats`

- Server: `postChats` (`exp_chats.go:1299`), route `chat_routes.go:38`.
- Frontend: `createChat` (`api.ts:3534-3539`). Mutation `createChat` (`queries/chats.ts:2404-2412`).
- Body: `CreateChatRequest` (`codersdk/chats.go:942-975`). Fields: `organization_id` (required UUID), `owner_id?`, `content` (`ChatInputPart[]`, may be empty), `title?`, `system_prompt?`, `workspace_id?`, `project_id?`, `model_config_id?`, `reasoning_effort?`, `mcp_server_ids?`, `labels?`, `unsafe_dynamic_tools?`, `inline_mcp_servers?`, `plan_mode?`, `client_type?`.
- What the web sends (`site/src/pages/AgentsPage/AgentCreatePage/AgentCreatePage.tsx:308-322`): `organization_id`, `content`, `workspace_id`, `mcp_server_ids`, `plan_mode` (`"plan"` or omitted), `client_type: "ui"`, and when set `model_config_id`, `reasoning_effort`, `project_id`. When the user attached workspace files, the web sends `content: []`, uploads the files, and then sends the first message with `POST /api/v2/chats/{chat}/messages` (`site/src/pages/AgentsPage/AgentCreatePage/AgentCreatePage.tsx:313`, `site/src/pages/AgentsPage/AgentCreatePage/AgentCreatePage.tsx:323-384`).
- Response: 201, `Chat` (`exp_chats.go:1295`, `exp_chats.go:1328`). With empty `content` the chat starts in `waiting`. With content it starts in `running` (`ARCHITECTURE.md:580-587`).
- Cache: on success, invalidate chat lists, by-workspace and searches (`queries/chats.ts:2407-2411`).
- Errors: 400 "Invalid model config ID." (`exp_chats.go:1803-1811`), 404 "Chat project not found." (`exp_chats.go:1814-1815`), 403 (`exp_chats.go:1817-1818`), 413 for bodies over 256 KiB (`exp_chats.go:1297`), 403 hook denied and 502 hook dispatch failed with `kind` (section 1.4), 503 without chat daemon (`exp_chats.go:1303-1305`).

### 2.4 Update chat (PATCH)

`PATCH /api/v2/chats/{chat}`

- Server: `patchChat` (`exp_chats.go:2713`), logic in `updateChat` (`exp_chats.go:2756`), route `chat_routes.go:80`.
- Frontend: `updateChat` (`api.ts:3541-3546`). The request type is `UpdateChatRequest` with `plan_mode` widened to `"plan" | ""` (`api.ts:3217-3222`).
- Body: `UpdateChatRequest` (`codersdk/chats.go:1006-1044`). Every field is optional. Omitted means no change.
- Response: 204, no body (`exp_chats.go:2710`, `exp_chats.go:2743`).

Patchable fields and the web mutation for each:

| Field          | Wire value                                      | Web mutation (`queries/chats.ts`)                          | Optimistic update and invalidation |
|----------------|-------------------------------------------------|------------------------------------------------------------|------------------------------------|
| `title`        | string, trimmed, 1 to 200 code points           | `updateChatTitle` (`:2315-2331`)                           | No optimistic write. On settle: invalidate lists, entity, searches. Reason: the server assigns `title_updated_at` (`:2319-2321`). |
| `archived`     | `true`                                          | `archiveChat` (`:1612-1677`)                               | Cancel list and entity queries, set `archived: true` and `pin_order: 0` in lists and entity, remove from parent `children`. Roll back on error. On settle: invalidate lists, entity, by-workspace, searches. |
| `archived`     | `false`                                         | `unarchiveChat` (`:1679-1734`)                             | Mirror of archive. |
| `archived` then workspace delete | `true`, then `API.deleteWorkspace` | `archiveAndDeleteChat` (`:1763-1809`)                   | Archive first. If it fails the workspace is not deleted. A 404 or 410 from the workspace delete is treated as success (`:1778-1781`). |
| `workspace_id` | UUID, or nil UUID to clear                      | `updateChatWorkspace` (`:1863-1926`)                       | Optimistic `workspace_id`. Roll back on error. On settle: invalidate lists, entity, by-workspace. |
| `project_id`   | UUID, or nil UUID to remove from project        | `moveChatToProject` (`:1950-1986`)                         | Optimistic `project_id`. Roll back restores only `project_id`. On settle: invalidate lists and entity. |
| `pin_order`    | `1` to pin (server assigns the real position)   | `pinChat` (`:2195-2224`)                                   | Optimistic `pin_order = max + 1`. On settle: invalidate lists and entity. |
| `pin_order`    | `0` to unpin                                    | `unpinChat` (`:2226-2253`)                                 | Optimistic `pin_order = 0`. |
| `pin_order`    | target position (1-based)                       | `reorderPinnedChat` (`:2255-2296`)                         | Optimistically renumbers all pinned chats. |
| `read`         | `true` or `false`                               | `markChatRead`, `markChatUnread` (`:2112-2163`)            | Optimistic `has_unread = !read` in lists and entity. Lists are only refetched when no other read-state mutation is pending (`:2147-2156`). |
| `plan_mode`    | `"plan"` or `""` (clear)                        | `updateChatPlanMode` (`:1811-1861`)                        | Optimistic `plan_mode`. On error: invalidate lists and restore. |
| `labels`       | object of string to string                      | NOT FOUND: no mutation in `queries/chats.ts` sends `labels`. | |

Server rules (all in `exp_chats.go`):

- `read` and `workspace_id` are owner-only. Others get 403 (`:2777-2790`).
- `archived` can only be changed on a root chat, and must differ from the current state. Both return 400 (`:2820-2843`). Archive of a family that cannot transition returns 409 "Cannot archive an active chat. Interrupt or wait for the chat to finish first." (`:2940-2951`).
- `pin_order` must be non-negative. Archived chats and child chats cannot be pinned. All return 400 (`:2846-2864`).
- `project_id`: moving an active chat returns 409 "Cannot move an active chat. Interrupt or wait for the chat to finish first." (`:3059-3060`). Missing project returns 404 (`:3066-3067`).
- `plan_mode` other than `"plan"` or `""` returns 400 "Invalid plan_mode value." (`:2765-2769`).
- Opening the chat stream marks the chat read, so marking the currently viewed chat unread does not persist (`codersdk/chats.go:1038-1039`).

### 2.5 Chats by workspace

`GET /api/v2/chats/by-workspace?workspace_ids=<id>,<id>`

- Server: `chatsByWorkspace` (`exp_chats.go:393-452`), route `chat_routes.go:36`.
- Frontend: `getChatsByWorkspace` (`api.ts:3232-3241`). Query `chatsByWorkspace` (`queries/chats.ts:171-179`). IDs are de-duplicated and sorted first, and the query is disabled for an empty list (`queries/chats.ts:165-178`).
- Query parameter: `workspace_ids`, comma-separated UUIDs, at most 25 (`exp_chats.go:404-413`).
- Response: 200, JSON object mapping workspace ID to the ID of the latest non-archived chat the caller can read (`exp_chats.go:375-383`, `exp_chats.go:439-451`). The frontend type is `Record<string, string>` (`api.ts:3235`).
- Errors: 400 for more than 25 IDs or an invalid ID (`exp_chats.go:408-423`).

## 3. Messages

### 3.1 List messages

`GET /api/v2/chats/{chat}/messages`

- Server: `getChatMessages` (`exp_chats.go:1956-2070`), route `chat_routes.go:82`.
- Frontend: `getChatMessages` (`api.ts:3478-3499`). Used by `fetchMessagesPage` (`queries/chats.ts:1472-1522`), exported as `fetchNewestChatMessages` and `fetchOlderChatMessages` (`queries/chats.ts:1528-1533`). The result seeds the per-chat store (`site/src/pages/AgentsPage/components/ChatConversation/useChatStore.ts:80-91`).
- Query parameters (`exp_chats.go:1949-1951`, `exp_chats.go:1964-1987`):

| Name        | Type  | Default | Notes |
|-------------|-------|---------|-------|
| `before_id` | int64 | none    | Return messages with `id < before_id`. |
| `after_id`  | int64 | none    | Return messages with `id > after_id`. |
| `limit`     | int   | 50      | 1 to 200, else 400 "Invalid limit parameter (1-200)." |

  The web client only adds a parameter when its value is truthy (`api.ts:3484-3492`).
- Ordering: descending by ID (newest first), except when only `after_id` is set, which returns ascending (`exp_chats.go:1989-2010`). `after_id >= before_id` returns 400 (`exp_chats.go:1982-1987`).
- Response: 200, `ChatMessagesResponse` (`codersdk/chats.go:1160-1179`): `messages`, `queued_messages`, `has_more`, `turn_start_id?`, `snapshot_version?`.
  - `queued_messages` and `snapshot_version` are only populated when neither cursor is set (`exp_chats.go:2042-2061`).
  - `turn_start_id` is the ID of the user prompt that starts the turn containing the page's oldest message. It is omitted for ascending polls (`exp_chats.go:2024-2040`, `codersdk/chats.go:1166-1169`).
- Web paging algorithm (`queries/chats.ts:1464-1522`):
  1. Request `limit=50`, with `before_id` for older pages.
  2. If `turn_start_id` is present and the oldest loaded ID is greater than it, request `after_id=turn_start_id-1`, `before_id=<oldest loaded id>`, `limit=min(200, 1000-loaded)` and append, until the turn start is reached, 1000 messages are loaded, `has_more` is false, or a page is empty.
  3. Keep `has_more` from the first response.
  4. A failed fill request is swallowed and the page ends mid-turn.
- Older pages are merged by dropping IDs already in the store (`site/src/pages/AgentsPage/components/ChatConversation/chatStore.ts:457-479`).

### 3.2 List user prompts (composer history)

`GET /api/v2/chats/{chat}/prompts`

- Server: `getChatUserPrompts` (`exp_chats.go:2149`), route `chat_routes.go:85`.
- Frontend: `getChatPrompts` (`api.ts:3505-3512`). Query `chatPromptsQuery` (`queries/chats.ts:1543-1549`), stale time 30000 ms.
- Query parameter: `limit`, 0 to 2000. 0, the default, means the server default of 500 (`exp_chats.go:2138`). A larger value returns 400 "Invalid limit parameter (0-2000)." (`exp_chats.go:2173`). The web sends `limit=500` (`queries/chats.ts:1536`, `queries/chats.ts:1546`).
- Response: 200, `ChatPromptsResponse { prompts: ChatPrompt[] }` with `ChatPrompt { id, text }`, newest first (`codersdk/chats.go:1181-1196`).

### 3.3 Send message

`POST /api/v2/chats/{chat}/messages`

- Server: `postChatMessages` (`exp_chats.go:3160`), logic in `sendChatMessage` (`exp_chats.go:3216`), route `chat_routes.go:83`.
- Frontend: `createChatMessage` (`api.ts:3555-3564`). Mutations `createChatMessage` (`queries/chats.ts:2421-2433`) and `createChatMessageByChatId` (`queries/chats.ts:2438-2454`).
- Body: `CreateChatMessageRequest` (`codersdk/chats.go:1067-1083`): `content` (`ChatInputPart[]`), `model_config_id?`, `mcp_server_ids?`, `inline_mcp_servers?`, `busy_behavior?` (`"steer"` default, or `"queue"`), `plan_mode?` (`"plan"` or `""`), `reasoning_effort?`.
- `ChatInputPart.type` values: `text`, `file`, `file-reference`, `workspace-file-reference`, `skill-invocation` (`codersdk/chats.go:877-883`). Fields per type are at `codersdk/chats.go:896-922`.
- Response: 200, `CreateChatMessageResponse` (`codersdk/chats.go:1100-1112`): `message?`, `messages?`, `queued_message?`, `queued` (bool), `warnings?`. Clients must upsert the whole `messages` batch (`codersdk/chats.go:1102-1107`).
- Ordering: send, edit and queue mutations of one chat share the React Query scope `chat-messages-<chatId>`, so they run one at a time in call order (`queries/chats.ts:2414-2419`).
- Cache: on success, invalidate debug runs, the chat entity and prompts (`queries/chats.ts:2428-2432`).
- Errors (all `exp_chats.go`): 403 "Only the chat owner may send messages." (`:3201-3202`), 400 "Cannot send messages to an archived chat." (`:3207-3208`), 400 "Invalid busy_behavior value." (`:3280-3281`), 400 "Invalid plan_mode value." (`:3261-3262`), 400 "Invalid model config ID." (`:3392-3393`), 429 "Message queue is full." (`:3386-3387`), 409 "Chat is not in a state that accepts new messages." (`:3406-3407`), plus the hook and usage-limit errors of section 1.4. The default queue cap is 20 messages per chat (`codersdk/chats.go:39-41`).
- Web error handling: any API error from a send, edit or queue action becomes a client error shown in the conversation (`site/src/pages/AgentsPage/AgentChatPage/AgentChatPage.tsx:530-551`).

### 3.4 Edit a user message

`PATCH /api/v2/chats/{chat}/messages/{message}`

- Server: `patchChatMessage` (`exp_chats.go:3428`), route `chat_routes.go:84`.
- Frontend: `editChatMessage` (`api.ts:3566-3576`). Mutation `editChatMessage` (`queries/chats.ts:2461-2471`).
- Path: `{message}` is the int64 message ID.
- Body: `EditChatMessageRequest` (`codersdk/chats.go:1085-1097`): `content`, `model_config_id?`, `reasoning_effort?`, `mcp_server_ids?`.
- Response: 200, `EditChatMessageResponse` (`codersdk/chats.go:1114-1126`): `message`, `messages?`, `deleted_message_ids?`, `warnings?`.
- Semantics: the edit deletes the edited message and every later one, clears the queue, and starts a new turn (`ARCHITECTURE.md:654-673`).
- Cache: on settle, invalidate the chat entity, prompts, debug runs and searches (`queries/chats.ts:2465-2470`).
- Errors (all `exp_chats.go`): 403 owner-only (`:3445-3446`), 400 archived (`:3452-3453`), 400 "Invalid chat message ID." (`:3461-3462`), 404 "Chat message not found." (`:3529-3530`), 400 "Only user messages can be edited." (`:3534-3535`), 409 "Chat is not in a state that accepts message edits." (`:3548-3549`).

## 4. Turn control

All four endpoints return the updated `Chat` with status 200.

| Action   | Method and path                          | Server handler            | `api.ts` function                 | Mutation (`queries/chats.ts`) | After success |
|----------|------------------------------------------|---------------------------|-----------------------------------|-------------------------------|---------------|
| Interrupt| `POST /api/v2/chats/{chat}/interrupt`    | `exp_chats.go:4160`       | `interruptChat` (`api.ts:3577-3582`) | `interruptChat` (`:2473-2478`) | Invalidate debug runs. |
| Compact  | `POST /api/v2/chats/{chat}/compact`      | `exp_chats.go:4213`       | `compactChat` (`api.ts:3589-3594`)   | `compactChat` (`:2480-2488`)   | Invalidate chat entity and debug runs. |
| Clear    | `POST /api/v2/chats/{chat}/clear`        | `exp_chats.go:4284`       | `clearChat` (`api.ts:3596-3601`)     | `clearChat` (`:2490-2495`)     | Invalidate chat entity. |
| Refresh context | `PUT /api/v2/chats/{chat}/context` | `exp_chats.go:2655`       | `refreshChatContext` (`api.ts:3607-3612`) | `refreshChatContext` (`:2504-2528`) | Write `context` from the response into the entity and list caches. |

None of the four sends a request body (`api.ts:3578-3580`, `api.ts:3590-3592`, `api.ts:3597-3599`, `api.ts:3608-3610`).

Notes:

- Interrupt returns the chat unchanged when there is nothing to interrupt (`exp_chats.go:4158-4159`). 409 "Chat is not in an interruptible state." is possible (`exp_chats.go:4186-4187`).
- Compact is owner-only (403, `exp_chats.go:4235-4236`). 409 "Nothing to compact." or "Cannot compact the chat in its current state." (`exp_chats.go:4248-4254`). It runs asynchronously and the result arrives over the stream (`queries/chats.ts:2483-2484`).
- Clear is owner-only (403, `exp_chats.go:4304-4305`). 409 "Nothing to clear." or "Cannot clear the chat in its current state." (`exp_chats.go:4317-4323`). It commits synchronously with no model call and keeps the transcript (`exp_chats.go:4279-4283`).
- Context refresh re-pins the chat to its agent's latest context snapshot and clears the dirty marker (`api.ts:3603-3606`).

## 5. Queue

`{queuedMessage}` is the int64 `ChatQueuedMessage.id`. All three are owner-only (403) and reject archived chats (400).

### 5.1 Delete queued message

`DELETE /api/v2/chats/{chat}/queue/{queuedMessage}`

- Server: `deleteChatQueuedMessage` (`exp_chats.go:3584`), route `chat_routes.go:101`.
- Frontend: `deleteChatQueuedMessage` (`api.ts:3614-3619`). Mutation (`queries/chats.ts:2530-2548`).
- Response: 204.
- The mutation swallows a 404, because delivery or deletion can race the request (`queries/chats.ts:2535-2542`). On success it invalidates the chat entity.
- Errors: 404 "Queued message not found." (`exp_chats.go:3626-3627`), 409 "Cannot delete this queued message in the chat's current state." (`exp_chats.go:3636-3637`).

### 5.2 Promote queued message ("Send now")

`POST /api/v2/chats/{chat}/queue/{queuedMessage}/promote`

- Server: `promoteChatQueuedMessage` (`exp_chats.go:3661`), route `chat_routes.go:102`.
- Frontend: `promoteChatQueuedMessage` (`api.ts:3621-3628`). Mutation (`queries/chats.ts:2550-2560`).
- No body. Response: 202 with `codersdk.Response { message: "Queued message promotion accepted." }` (`exp_chats.go:3659`, `exp_chats.go:3739-3740`). The frontend ignores the body.
- It moves the message to the steer lane and never interrupts (`ARCHITECTURE.md:705-719`).
- On success: invalidate debug runs.
- Errors: 404 (`exp_chats.go:3716-3717`), 409 "Cannot promote this queued message in the chat's current state." (`exp_chats.go:3726-3727`).

### 5.3 Edit queued message

`PATCH /api/v2/chats/{chat}/queue/{queuedMessage}`

- Server: `patchChatQueuedMessage` (`exp_chats.go:3754`), route `chat_routes.go:100`.
- Frontend: `editChatQueuedMessage` (`api.ts:3630-3639`). Mutation (`queries/chats.ts:2567-2579`).
- Body: `EditChatQueuedMessageRequest` (`codersdk/chats.go:2178-2193`): `content?`, `model_config_id?`, `reasoning_effort?`, `editing?`. At least one of `content` or `editing` is required. `model_config_id` and `reasoning_effort` require `content`.
- Protocol: begin an edit with `{"editing": true}`, save with `{"content": [...], "editing": false}`, cancel with `{"editing": false}` (`ARCHITECTURE.md:743`).
- Response: 204. The outcome arrives through the stream as `queue_update` and, when the status changes, `status` (`ARCHITECTURE.md:729`).
- On settle: invalidate the chat entity (`queries/chats.ts:2574-2578`).
- Errors: 400 "Nothing to edit." (`exp_chats.go:3801-3802`), 400 "model_config_id and reasoning_effort require content." (`exp_chats.go:3808-3809`), 404 (`exp_chats.go:3862-3863`), 409 (`exp_chats.go:3876-3882`).
- Web handling: a 404 from a queued edit shows the toast "Queued message was already sent or removed." (`site/src/pages/AgentsPage/AgentChatPage/AgentChatPage.tsx:116-130`).

## 6. Title proposal

`POST /api/v2/chats/{chat}/title/propose`

- Server: `proposeChatTitle` (`exp_chats.go:4398`), route `chat_routes.go:92`.
- Frontend: `proposeChatTitle` (`api.ts:3548-3553`). Mutation (`queries/chats.ts:2298-2308`).
- No body. Response: 200, `ProposeChatTitleResponse { title: string }` (`codersdk/chats.go:3451-3453`).
- The proposal is not saved. The web saves it with `PATCH /api/v2/chats/{chat}` and `title` (section 2.4). INFERRED from the separate `updateChatTitle` mutation (`queries/chats.ts:2315-2331`) and the rename dialog (`site/src/pages/AgentsPage/components/ChatsSidebar/dialogs/RenameChatDialog.tsx:198`).
- On settle: invalidate debug runs (`queries/chats.ts:2301-2307`).
- Errors: 403 "Only the chat owner may propose a title." (`exp_chats.go:4415-4416`), 500 "Failed to generate chat title." (`exp_chats.go:4437-4438`).

## 7. Diff

`GET /api/v2/chats/{chat}/diff`

- Server: `getChatDiffContents` (`exp_chats.go:4459`), route `chat_routes.go:93`.
- Frontend: `getChatDiffContents` (`api.ts:3641-3656`). Query `chatDiffContents` (`queries/chats.ts:2591-2599`).
- Query parameters: `origin` (remote origin) and `branch` (git branch). Send both or neither (`exp_chats.go:4453-4454`, `exp_chats.go:4468-4469`). The web fills them from a `DiffStatusRef { remote_origin, git_branch }` (`api.ts:3649-3651`, `codersdk/chats.go:2100-2105`).
- Response: 200, `ChatDiffContents { chat_id, provider?, remote_origin?, branch?, pull_request_url?, diff? }` (`codersdk/chats.go:2114-2122`).
- Errors: 400 for only one of the two parameters, 404 "The chat does not track that ref." (`exp_chats.go:4477-4478`).
- Invalidated by the watch stream on `diff_status_change` and on reconnect (`site/src/pages/AgentsPage/AgentsPageLayout.tsx:364-369`, `site/src/pages/AgentsPage/AgentsPageLayout.tsx:472-476`).

## 8. Cost and usage

### 8.1 Chat cost

`GET /api/v2/chats/{chat}/cost`

- Server: `getChatCost` (`exp_chats.go:2092`), route `chat_routes.go:81`.
- Frontend: `getChatCost` (`api.ts:3468-3477`). Query `chatCost(rootChatId)` (`queries/chats.ts:3166-3171`), stale time 30000 ms.
- Response: 200, `ChatCost { chat_id, total_cost_micros, request_count, unpriced_request_count }` for the whole chat tree (`codersdk/chats.go:2445-2457`).
- Invalidated from the watch stream when a turn ends or a summary or title event arrives (`site/src/pages/AgentsPage/AgentsPageLayout.tsx:133-152`, `site/src/pages/AgentsPage/AgentsPageLayout.tsx:433-439`).

### 8.2 Model prices and organization spend (not used by the Agents pages)

- `GET /api/experimental/ai/model-prices?provider=&model=`: `getAIModelPrices` (`api.ts:3677-3686`), query `aiModelPrices` (`site/src/api/queries/aiProviders.ts:15-18`). Route in `enterprise/coderd/coderd.go:352`.
- `GET /api/experimental/organizations/{organization}/ai/spend/users`: `getOrganizationAISpendUsers` (`api.ts:3658-3675`), used by the AI settings spend page (`site/src/pages/AISettingsPage/SpendPage/SpendPage.tsx:171`). Handler annotation at `enterprise/coderd/aibridge.go:1605`.
- NOT FOUND: a caller of either endpoint under `site/src/pages/AgentsPage`. Searched with grep for `aiBridge` and `aiModelPrices` imports in that directory.

## 9. Files and attachments

### 9.1 Upload a chat file

`POST /api/v2/chats/files?organization=<organization UUID>`

- Server: `postChatFile` (`exp_chats.go:7141`), route `chat_routes.go:42`.
- Frontend: `uploadChatFile` (`api.ts:3259-3271`). Called directly from hooks, not through a `queries/chats.ts` mutation: `site/src/pages/AgentsPage/hooks/useFileAttachments.ts:256` and `site/src/pages/AgentsPage/hooks/useChatDraftAttachments.ts:261`.
- Request: the raw file bytes as the body. Headers (`api.ts:399-407`):
  - `Content-Type: <file MIME type>` or `application/octet-stream`.
  - `Content-Disposition: attachment; filename="file"; filename*=UTF-8''<percent-encoded name>`.
- Allowed types: `application/json`, `application/pdf`, `image/gif`, `image/jpeg`, `image/png`, `image/svg+xml`, `image/webp`, `text/csv`, `text/markdown`, `text/plain` (`codersdk/chats.go:83-94`).
- Response: 201, `UploadChatFileResponse { id }` (`codersdk/chats.go:1128-1131`). The `id` is then sent as a `file` input part with `file_id` (`codersdk/chats.go:896-899`).
- Errors: 400 "Missing organization query parameter." (`exp_chats.go:7147-7148`), 400 "Unsupported file type." (`exp_chats.go:7179-7180`), 413 "File too large." over 10 MiB (`exp_chats.go:7195-7196`), 400 "Filename is required." (`exp_chats.go:7214-7216`), 400 "File content type does not match Content-Type header." (`exp_chats.go:7241-7242`).
- Web error text is built from `message` plus `detail` (`site/src/pages/AgentsPage/utils/fileAttachmentLimits.ts:19-27`).
- Default limit of files linked to one chat: 50 (`codersdk/chats.go:42-44`).

### 9.2 Fetch a chat file

`GET /api/v2/chats/files/{file}`

- Server: `chatFileByID` (`exp_chats.go:7408`), route `chat_routes.go:44`. The response sets `Content-Type` to the stored MIME type and a `Content-Disposition` header (`exp_chats.go:7440-7452`).
- Frontend, text: `getChatFileText` with `responseType: "text"` (`api.ts:3273-3278`). Query `chatFileText` is created disabled and is fetched on demand (`queries/chats.ts:3150-3159`), for example by the plan tool (`site/src/pages/AgentsPage/components/ChatElements/tools/ProposePlanTool.tsx:41`).
- Frontend, binary: the URL `/api/v2/chats/files/<id>` is used directly as the attachment URL (`site/src/pages/AgentsPage/utils/chatAttachments.ts:14-28`). A 404 is classified as an expired attachment (`site/src/pages/AgentsPage/utils/chatAttachments.ts:43-48`).
- Inline files carry `data` (base64) and no `file_id`. The web turns them into a `data:` URL (`site/src/pages/AgentsPage/utils/chatAttachments.ts:24-26`).

### 9.3 List attachments of a chat

`GET /api/v2/chats/{chat}/attachments`

- Server: `getChatAttachments` (`exp_chats.go:2215`), route `chat_routes.go:86`.
- Frontend: `getChatAttachments` (`api.ts:3518-3532`). Query `chatAttachments` (`queries/chats.ts:1564-1607`).
- Query parameter: `before_id` (int64), return attachments from messages with `id < before_id` (`exp_chats.go:2209`). The web only runs the query when `before_id` is defined (`queries/chats.ts:1571-1579`).
- Response: 200, `ChatAttachmentsResponse { attachments: ChatAttachment[] }`, newest first. `ChatAttachment { message_id, part_index, role, file }` (`codersdk/chats.go:1198-1241`).
- Cache: `staleTime` is infinite, and a cached list for a later boundary seeds an earlier one (`queries/chats.ts:1580-1606`).

### 9.4 Upload a file into the chat's workspace

`POST /api/v2/chats/{chat}/workspace-files`

- Server: `postChatWorkspaceFile` (`exp_chats.go:7526`), route `chat_routes.go:94-97`.
- Frontend: `uploadChatWorkspaceFile` (`api.ts:3243-3257`), called from `site/src/pages/AgentsPage/hooks/useWorkspaceFileUploads.ts:217`. Supports cancellation through an `AbortSignal`.
- Request: raw bytes, same two headers as 9.1. Any content type is accepted and there is no server size cap (`exp_chats.go:7506`, `exp_chats.go:7521-7525`).
- Response: 201, `UploadChatWorkspaceFileResponse { path, name, size, media_type, workspace_id }` (`codersdk/chats.go:1143-1157`). The values are sent back in a `workspace-file-reference` input part: `workspace_file_path`, `workspace_file_name`, `workspace_file_size`, `workspace_file_media_type`, `workspace_file_workspace_id` (`codersdk/chats.go:907-916`).
- Errors: 403 owner-only and 400 archived from the middleware (`exp_chats.go:7474-7494`), 400 missing or unusable filename (`exp_chats.go:7593-7600`), 409 when the workspace is deleted, not running, or has no usable agent (`exp_chats.go:7615-7616`, `exp_chats.go:7648-7649`, `exp_chats.go:7664-7674`), 429, 500, 502 (`exp_chats.go:7514-7519`).

## 10. Chat ACL (sharing)

### 10.1 Get ACL

`GET /api/v2/chats/{chat}/acl`

- Server: `getChatACL` (`coderd/exp_chats_acl.go:39`), route `chat_routes.go:76`.
- Frontend: `getChatACL` (`api.ts:3281-3286`). Query `chatACL` (`queries/chats.ts:1459-1462`).
- Response: 200, `ChatACL { users: ChatUser[], groups: ChatGroup[] }`. Each entry has `role: "read"` (`codersdk/chats.go:2474-2494`).

### 10.2 Update ACL

`PATCH /api/v2/chats/{chat}/acl`

- Server: `patchChatACL` (`coderd/exp_chats_acl.go:92`), route `chat_routes.go:77`.
- Frontend: `updateChatACL` (`api.ts:3288-3293`). Mutations `setChatUserRole` and `setChatGroupRole` (`queries/chats.ts:3384-3402`).
- Body: `UpdateChatACL { user_roles?: { [userId]: role }, group_roles?: { [groupId]: role } }`. Role is `"read"` to grant or `""` to remove (`codersdk/chats.go:2474-2499`). The web sends one principal per request.
- Response: 204. On success: invalidate the ACL query (`queries/chats.ts:3389-3391`).
- Errors: 403 when sharing is disabled (`coderd/exp_chats_acl.go:275-283`), 400 "Chat ACLs can only be set on root chats." (`coderd/exp_chats_acl.go:47`, `coderd/exp_chats_acl.go:110`), 400 "Cannot change your own chat sharing role." (`coderd/exp_chats_acl.go:132`), 400 "Invalid request to update chat ACL." with `validations` (`coderd/exp_chats_acl.go:146`).

## 11. Projects (experimental)

All project routes are under `/api/experimental`. The organization segment is the organization UUID as sent by the web (`project.organization_id`, `site/src/api/queries/chatProjects.ts:57-61`).

| Feature | Method and path | Server handler | `api.ts` function | Query or mutation | Body, response, status | Cache effect |
|---------|-----------------|----------------|-------------------|-------------------|------------------------|--------------|
| List projects (all orgs) | `GET /api/experimental/chats/projects` | `coderd/chat_projects.go:37` | `getChatProjects` (`api.ts:3311-3316`) | `chatProjects` (`site/src/api/queries/chatProjects.ts:17-21`). `chatProject(id)` selects one from the list (`:28-33`). | 200, `ChatProject[]` | |
| Create | `POST /api/experimental/organizations/{organization}/chats/projects` | `coderd/chat_projects.go:71` | `createChatProject` (`api.ts:3318-3327`) | `createChatProject` (`chatProjects.ts:35-46`) | `CreateChatProjectRequest`. 201, `ChatProject`. 409 possible (`coderd/chat_projects.go:166`). | On settle: invalidate `["chat-projects"]`. |
| Update | `PATCH /api/experimental/organizations/{organization}/chats/projects/{project}` | `coderd/chat_projects.go:221` | `updateChatProject` (`api.ts:3329-3339`) | `updateChatProject` (`chatProjects.ts:48-64`) | `UpdateChatProjectRequest`. 200, `ChatProject`. | On settle: invalidate `["chat-projects"]`. |
| Delete | `DELETE /api/experimental/organizations/{organization}/chats/projects/{project}` | `coderd/chat_projects.go:318` | `deleteChatProject` (`api.ts:3341-3348`) | `deleteChatProject` (`chatProjects.ts:66-85`) | 204. | On settle: invalidate projects, chat lists, searches, and every single-chat entity query (not nested ones). |
| Get instructions | `GET .../chats/projects/{project}/instructions` | `coderd/chat_project_instructions.go:34` | `getChatProjectInstructions` (`api.ts:3406-3414`) | `chatProjectInstructions` (`chatProjects.ts:90-101`), refetch on window focus | 200, `ChatProjectInstructions`. | |
| Set instructions | `PUT .../chats/projects/{project}/instructions` | `coderd/chat_project_instructions.go:70` | `updateChatProjectInstructions` (`api.ts:3416-3426`) | `updateChatProjectInstructions` (`chatProjects.ts:147-169`) | `UpdateChatProjectInstructionsRequest { instructions }`. 200, `ChatProjectInstructions`. | Cancel the query and write the response into it. |
| Clear instructions | `DELETE .../chats/projects/{project}/instructions` | `coderd/chat_project_instructions.go:186` | `deleteChatProjectInstructions` (`api.ts:3428-3435`) | `deleteChatProjectInstructions` (`chatProjects.ts:171-195`) | 204. | Write an empty instructions object into the cache. |
| Get project ACL | `GET .../chats/projects/{project}/acl` | `coderd/chat_project_acl.go:38` | `getChatProjectACL` (`api.ts:3437-3445`) | `chatProjectACL` (`chatProjects.ts:107-112`) | 200, `ChatProjectACL { owner, users, groups }`. | A 403 is read as "sharing disabled" (`site/src/pages/AgentsPage/components/ProjectPage/ProjectDetailsPanel.tsx:79`). |
| Update project ACL | `PATCH .../chats/projects/{project}/acl` | `coderd/chat_project_acl.go:89` | `updateChatProjectACL` (`api.ts:3447-3456`) | `setChatProjectRole` (`chatProjects.ts:121-145`) | `UpdateChatProjectACL { user_roles?, group_roles? }`, role `"use"`, `"admin"` or `""` (`codersdk/chats.go:316-353`). 204. | On settle: invalidate the project list and this ACL. |
| List project skills | `GET .../chats/projects/{project}/skills` | `coderd/chat_project_skills.go:44` | `getChatProjectSkills` (`api.ts:3350-3358`) | `chatProjectSkills` (`site/src/api/queries/chatProjectSkills.ts:19-30`), retried up to 3 times except on 403 or 404 | 200, `SkillMetadata[]`. | |
| Get project skill | `GET .../chats/projects/{project}/skills/{skillName}` | `coderd/chat_project_skills.go:111` | `getChatProjectSkill` (`api.ts:3360-3369`) | `chatProjectSkill` (`chatProjectSkills.ts:33-41`) | 200, `Skill`. | |
| Create project skill | `POST .../chats/projects/{project}/skills` | `coderd/chat_project_skills.go:71` | `createChatProjectSkill` (`api.ts:3371-3381`) | `createChatProjectSkill` (`chatProjectSkills.ts:53-62`) | `CreateSkillRequest`. 201, `Skill`. | On settle (including 409): invalidate the list. |
| Update project skill | `PATCH .../chats/projects/{project}/skills/{skillName}` | `coderd/chat_project_skills.go:146` | `updateChatProjectSkill` (`api.ts:3383-3394`) | `updateChatProjectSkill` (`chatProjectSkills.ts:70-92`) | `UpdateSkillRequest`. 200, `Skill`. | Write the response into the detail cache, then invalidate the list. |
| Delete project skill | `DELETE .../chats/projects/{project}/skills/{skillName}` | `coderd/chat_project_skills.go:205` | `deleteChatProjectSkill` (`api.ts:3396-3404`) | `deleteChatProjectSkill` (`chatProjectSkills.ts:95-117`) | 204. | Remove the detail query on success or 404, then invalidate the list. |

`...` stands for `/api/experimental/organizations/{organization}`.

Notes:

- `ChatProject` fields: `id`, `organization_id`, `owner_id`, `name`, `description`, `icon`, `limit_templates`, `templates`, `hidden_template_count`, `default_template?`, `created_at`, `updated_at`, `permissions { update, delete, share }` (`codersdk/chats.go:229-262`).
- `{skillName}` is URL-encoded by the client. `{organization}` and `{project}` are not encoded in the project paths (`api.ts:376-383`).
- The single-project `GET` exists on the server (`chat_routes.go:146`) but the web reads projects from the list (`site/src/api/queries/chatProjects.ts:23-33`).
- Chats of a project are listed with `GET /api/v2/chats?project_id=...` (section 2.1).

## 12. Models, providers, model overrides

### 12.1 Chat models (organization-scoped)

Base path `M = /api/v2/organizations/{organization}/chats/models` (`api.ts:353-358`). Route block: `chat_routes.go:225-239`.

| Feature | Method and path | Server handler | `api.ts` function | Query or mutation (`queries/chats.ts`) | Body, response, status | Cache effect |
|---------|-----------------|----------------|-------------------|----------------------------------------|------------------------|--------------|
| List models | `GET M` | `exp_chats.go:8475` | `getChatModels` (`api.ts:4188-4199`) | `chatModels(orgId)` (`:2918-2924`), stale 30000 ms | 200, `OrganizationChatModelsResponse { models, providers, unsupported_providers }` (`codersdk/chats.go:2871-2875`). The client throws if `models` is not an array. | |
| Get model | `GET M/{model}` | `exp_chats.go:8656` | `getChatModel` (`api.ts:4201-4209`) | `chatModel` (`:2909-2914`) | 200, `ChatModel`. | |
| Create model | `POST M` | `exp_chats.go:8782` | `createChatModel` (`api.ts:4211-4220`) | `createChatModel` (`:3006-3018`) | `CreateChatModelRequest`. 201, `ChatModel`. | Invalidate that organization's models. |
| Update model | `PATCH M/{model}` | `exp_chats.go:8978` | `updateChatModel` (`api.ts:4222-4232`) | `updateChatModel` (`:3026-3059`) | `UpdateChatModelRequest`. 200, `ChatModel`. | Write the result into the list (and unset the previous default), then invalidate. |
| Delete model | `DELETE M/{model}` | `exp_chats.go:9204` | `deleteChatModel` (`api.ts:4265-4270`) | `deleteChatModel` (`:3136-3145`) | 204. | Invalidate that organization's models. |
| Get model ACL | `GET M/{model}/acl` | `coderd/exp_chats_model_acl.go:33` | `getChatModelACL` (`api.ts:4234-4242`) | `chatModelACL` (`:3064-3069`) | 200, `ChatModelACL`. | |
| ACL candidates | `GET M/{model}/acl/available` | `coderd/exp_chats_model_acl.go:72` | `getChatModelACLAvailable` (`api.ts:4244-4255`) | `chatModelACLAvailable` (`:3078-3087`) | Query: `UsersRequest` fields. 200, `ACLAvailable`. | |
| Update model ACL | `PATCH M/{model}/acl` | `coderd/exp_chats_model_acl.go:101` | `updateChatModelACL` (`api.ts:4257-4263`) | `updateChatModelACL` (`:3095-3129`) | `UpdateChatModelACLRequest`. 204. | Invalidate the ACL, the model, the model list, the authorization key and organization permissions. |

`ChatModelProviderDescriptor` fields used to explain availability: `id`, `type`, `display_name`, `icon`, `enabled`, `has_api_key`, `has_user_api_key`, `has_effective_api_key`, `allow_user_api_key`, `available`, `unavailable_reason?` with values `missing_api_key`, `fetch_failed`, `user_api_key_required` (`codersdk/chats.go:1243-1251`, `codersdk/chats.go:2854-2866`).

### 12.2 AI providers (deployment-scoped)

Base path `/api/v2/ai/providers`. Routes: `coderd/ai_providers.go:35-46`, mounted at `coderd/coderd.go:2141`.

| Feature | Method and path | Server handler annotation | `api.ts` function | Query or mutation |
|---------|-----------------|---------------------------|-------------------|-------------------|
| List | `GET /api/v2/ai/providers` | `coderd/ai_providers.go:53-55` | `getAIProviders` (`api.ts:3145-3150`). A duplicate `listAIProviders` exists on `API.experimental` (`api.ts:3688-3693`). | `aiProvidersList`, `chatProviderConfigs` (`site/src/api/queries/aiProviders.ts:24-53`) |
| Get | `GET /api/v2/ai/providers/{idOrName}` | `coderd/ai_providers.go:109-110` | `getAIProvider` (`api.ts:3152-3157`) | `aiProvider` (`aiProviders.ts:55-58`) |
| Create | `POST /api/v2/ai/providers` | `coderd/ai_providers.go:150-151` (201) | `createAIProvider` (`api.ts:3159-3167`, also `api.ts:3695-3703`) | `createAIProviderMutation` (`aiProviders.ts:60`) |
| Update | `PATCH /api/v2/ai/providers/{idOrName}` | `coderd/ai_providers.go:291-292` | `updateAIProvider` (`api.ts:3169-3178`, also `api.ts:3705-3714`) | `updateAIProviderMutation` (`aiProviders.ts:71`) |
| Delete | `DELETE /api/v2/ai/providers/{idOrName}` | `coderd/ai_providers.go:511-512` (204) | `deleteAIProvider` (`api.ts:3180-3184`, also `api.ts:3716-3718`) | `deleteAIProviderMutation` (`aiProviders.ts:88`) |

After any provider mutation the web also invalidates chat models and the user's provider key list (`queries/chats.ts:2991-2999`).

### 12.3 User API keys for providers (bring your own key)

Base path `K = /api/v2/users/{user}/ai-provider-keys` with `user = "me"` by default (`api.ts:384-385`). Routes: `chat_routes.go:185-191`, mounted at `coderd/coderd.go:1763`.

| Feature | Method and path | Server handler | `api.ts` function | Query or mutation (`queries/chats.ts`) | Body, response, status |
|---------|-----------------|----------------|-------------------|----------------------------------------|------------------------|
| List | `GET K` | `exp_chats.go:8229` | `getUserAIProviderKeyConfigs` (`api.ts:3720-3727`) | `userChatProviderConfigs` (`:2932-2947`). The query maps each row to `UserChatProviderConfig`. | 200, `UserAIProviderKeyConfig[]` (`codersdk/chats.go:1755-1760`). |
| Set key | `PUT K/{aiProvider}` | `exp_chats.go:8302` | `upsertUserAIProviderKey` (`api.ts:3729-3739`) | `upsertUserChatProviderKey` (`:2954-2965`) | `CreateUserAIProviderKeyRequest { api_key }`. 200, `UserAIProviderKeyConfig`. |
| Delete key | `DELETE K/{aiProvider}` | `exp_chats.go:8386` | `deleteUserAIProviderKey` (`api.ts:3741-3746`) | `deleteUserChatProviderKey` (`:2967-2978`) | 204. |

Both mutations invalidate `["ai","provider-keys","me"]` and all chat model lists (`queries/chats.ts:2957-2976`).

### 12.4 Organization model overrides

| Feature | Method and path | Server handler | `api.ts` function | Query or mutation (`queries/chats.ts`) | Body, response, status |
|---------|-----------------|----------------|-------------------|----------------------------------------|------------------------|
| List | `GET /api/v2/organizations/{organization}/chats/model-overrides` | `exp_chats.go:5832` | `getOrganizationChatModelOverrides` (`api.ts:3777-3784`) | `organizationChatModelOverrides` (`:3176-3181`) | 200, `ChatModelOverridesResponse { overrides: ChatModelOverrideResponse[] }`. |
| Set | `PUT /api/v2/organizations/{organization}/chats/model-overrides/{context}` | `exp_chats.go:5868` | `updateOrganizationChatModelOverride` (`api.ts:3786-3796`) | `updateOrganizationChatModelOverride` (`:3183-3200`) | `UpdateChatModelOverrideRequest { model_config_id, reasoning_effort? }`. 200, `ChatModelOverrideResponse`. Invalidates the list. |

`{context}` values: `general`, `explore`, `title_generation`, `compaction`, `advisor`, `computer_use` (`codersdk/chats.go:1302-1311`).

### 12.5 Personal model overrides

| Feature | Method and path | Server handler | `api.ts` function | Query or mutation (`queries/chats.ts`) | Body, response, status |
|---------|-----------------|----------------|-------------------|----------------------------------------|------------------------|
| Get | `GET /api/v2/organizations/{organization}/members/{user}/chats/model-overrides` | `exp_chats.go:6193` | `getUserChatPersonalModelOverrides` (`api.ts:3863-3872`) | `userChatPersonalModelOverrides(orgId, user = "me")` (`:2817-2825`) | 200, `UserChatPersonalModelOverridesResponse { enabled, root, general, explore, deployment_defaults }` (`codersdk/chats.go:1397-1403`). |
| Set | `PUT /api/v2/organizations/{organization}/members/{user}/chats/model-overrides/{context}` | `exp_chats.go:6270` | `updateUserChatPersonalModelOverride` (`api.ts:3874-3884`) | `updateUserChatPersonalModelOverride` (`:2833-2865`) | `UpdateUserChatPersonalModelOverrideRequest { mode, model_config_id, reasoning_effort? }`. 204. After success the cache entry for that context is patched with `is_set: true` and then invalidated. |

`{context}` values: `root`, `general`, `explore` (`codersdk/chats.go:1361-1367`). `mode` values: `deployment_default`, `chat_default`, `model` (`codersdk/chats.go:1371-1377`).

## 13. MCP servers

Base path `S = /api/v2/organizations/{organization}/mcp-servers` (`api.ts:386-393`). Route block: `chat_routes.go:197-216`.

| Feature | Method and path | Server handler | `api.ts` function | Query or mutation (`queries/chats.ts`) | Body, response, status |
|---------|-----------------|----------------|-------------------|----------------------------------------|------------------------|
| List | `GET S` | `coderd/mcp.go:159` | `getMCPServerConfigs` (`api.ts:4272-4279`) | `mcpServerConfigs(org)` (`:3231-3235`) | 200, `MCPServerConfig[]`. |
| Get | `GET S/{id}` | `coderd/mcp.go:475` | `getMCPServerConfig` (`api.ts:4281-4289`) | `mcpServerConfig` (`:3240-3244`) | 200, `MCPServerConfig`. |
| Create | `POST S` | `coderd/mcp.go:300` | `createMCPServerConfig` (`api.ts:4323-4332`) | `createMCPServerConfig` (`:3281-3290`) | `CreateMCPServerConfigRequest`. 201. 409 possible (`coderd/mcp.go:368`). |
| Update | `PATCH S/{id}` | `coderd/mcp.go:572` | `updateMCPServerConfig` (`api.ts:4334-4344`) | `updateMCPServerConfig` (`:3297-3306`) | `UpdateMCPServerConfigRequest`. 200. |
| Delete | `DELETE S/{id}` | `coderd/mcp.go:1139` | `deleteMCPServerConfig` (`api.ts:4346-4351`) | `deleteMCPServerConfig` (`:3308-3317`) | 204. |
| Get ACL | `GET S/{id}/acl` | `coderd/mcp_acl.go:36` | `getMCPServerConfigACL` (`api.ts:4291-4299`) | `mcpServerConfigACL` (`:3249-3254`) | 200, `MCPServerConfigACL`. |
| ACL candidates | `GET S/{id}/acl/available` | `coderd/mcp_acl.go:81` | `getMCPServerConfigACLAvailable` (`api.ts:4301-4313`) | `mcpServerConfigACLAvailable` (`:3263-3272`) | Query: `UsersRequest` fields. 200, `ACLAvailable`. |
| Update ACL | `PATCH S/{id}/acl` | `coderd/mcp_acl.go:187` | `updateMCPServerConfigACL` (`api.ts:4315-4321`) | `updateMCPServerConfigACL` (`:3325-3363`) | `UpdateMCPServerConfigACLRequest`. 204. |
| OAuth2 connect | `GET S/{id}/oauth2/connect` | `coderd/mcp.go:1200` | Path helper `mcpServerOAuth2ConnectPath` (`api.ts:394-395`). Not an XHR. | Hook `useMCPOAuthFlow` (`site/src/pages/AgentsPage/hooks/useMCPOAuthFlow.ts:92-102`) | 307 redirect to the provider. |
| OAuth2 callback | `GET /api/experimental/mcp/servers/{mcpServer}/oauth2/callback` | `coderd/mcp.go:1307`, route `coderd/coderd.go:1421` | None. The provider redirects the browser here. | | 200, HTML page. |
| OAuth2 disconnect | `DELETE /api/v2/mcp/servers/{mcpServer}/oauth2/disconnect` | `coderd/mcp.go:1541`, route `coderd/coderd.go:1503-1508` | `disconnectMCPServerOAuth2` (`api.ts:4353-4361`) | `disconnectMCPServerOAuth2` (`:3365-3370`) | 200, `MCPServerOAuth2DisconnectResponse { token_revoked, token_revocation_error? }` (`codersdk/mcp.go:24-27`). |

All MCP mutations invalidate every `["mcp","servers", ...]` query (`queries/chats.ts:3274-3279`). The ACL mutation also invalidates the authorization key and organization permissions (`queries/chats.ts:3340-3361`).

A chat selects MCP servers by ID in `mcp_server_ids` on create, send and edit (`codersdk/chats.go:964`, `codersdk/chats.go:1071`, `codersdk/chats.go:1096`). Invalid or disabled IDs return 400 "One or more MCP server IDs are invalid or disabled." (`exp_chats.go:1277-1286`).

### 13.1 OAuth2 connect flow as the web performs it

1. The page opens a popup window at `S/{id}/oauth2/connect` (`site/src/pages/AgentsPage/hooks/useMCPOAuthFlow.ts:96-97`). The request is a normal browser navigation, so it is authenticated by the session cookie.
2. coderd checks the config (400 if disabled, not `oauth2`, or no auth URL: `coderd/mcp.go:1204-1223`) and sets three HttpOnly cookies scoped to the callback path, each with a 10 minute lifetime: `mcp_oauth2_state_<id>`, `mcp_oauth2_verifier_<id>` (PKCE), `mcp_oauth2_resource_<id>` (`coderd/mcp.go:1234-1266`).
3. coderd redirects with 307 to the provider's authorization URL. The redirect URI is `<access URL>/api/experimental/mcp/servers/<id>/oauth2/callback` (`coderd/mcp.go:1268-1287`, `coderd/mcp.go:1772-1774`).
4. The provider redirects to the callback. The callback requires an API key (`coderd/coderd.go:1421`), compares the `state` query parameter with the state cookie (400 "Invalid or missing OAuth2 state parameter." on mismatch, `coderd/mcp.go:1369-1380`), reads the verifier cookie (`coderd/mcp.go:1392-1396`), exchanges the code and stores the token.
5. The callback returns an HTML page that runs `window.opener.postMessage({type: "mcp-oauth2-complete", serverID: "<id>"}, "<access URL>")` and closes the window (`coderd/mcp.go:1508-1519`).
6. The opener listens for that message, checks the origin, and reports success (`site/src/pages/AgentsPage/hooks/useMCPOAuthFlow.ts:58-70`). The settings page then refreshes MCP server state (`site/src/pages/AgentsPage/AgentSettingsPage/AgentSettingsMCPConnectionsPage/AgentSettingsMCPConnectionsPage.tsx:68-75`).

This flow depends on cookies and on `window.opener`. See "Notes for a native client" in `05-realtime.md`.

## 14. Configuration endpoints

Route block: `chat_routes.go:46-72` for `/api/v2/chats/config/*`, `chat_routes.go:217-220` for the organization system prompt. All `GET` return 200 with the named type. `PUT` returns 204 with no body unless stated.

| Feature | Method and path | Server handler (`exp_chats.go`) | `api.ts` function | Query or mutation (`queries/chats.ts`) | Type and fields |
|---------|-----------------|---------------------------------|-------------------|----------------------------------------|-----------------|
| Deployment system prompt | `GET /api/v2/chats/config/system-prompt` | `:5420` | `getChatSystemPrompt` (`api.ts:3748-3754`) | `chatSystemPrompt` (`:2603-2606`) | `ChatSystemPromptResponse { system_prompt, include_default_system_prompt, default_system_prompt }` |
| | `PUT /api/v2/chats/config/system-prompt` | `:5454` | `updateChatSystemPrompt` (`api.ts:3756-3760`) | `updateChatSystemPrompt` (`:2608-2616`) | `UpdateChatSystemPromptRequest { system_prompt, include_default_system_prompt? }` |
| Organization system prompt | `GET /api/v2/organizations/{organization}/chats/config/system-prompt` | `:5576` | `getOrganizationChatSystemPrompt` (`api.ts:3798-3806`) | `organizationChatSystemPrompt` (`:3205-3209`) | `OrganizationChatSystemPromptResponse { system_prompt }` |
| | `PUT /api/v2/organizations/{organization}/chats/config/system-prompt` | `:5605` | `updateOrganizationChatSystemPrompt` (`api.ts:3808-3816`) | `updateOrganizationChatSystemPrompt` (`:3211-3223`) | `UpdateOrganizationChatSystemPromptRequest { system_prompt }` |
| Plan mode instructions | `GET /api/v2/chats/config/plan-mode-instructions` | `:5689` | `getChatPlanModeInstructions` (`api.ts:3762-3769`) | `chatPlanModeInstructions` (`:2623-2626`) | `ChatPlanModeInstructionsResponse { plan_mode_instructions }` |
| | `PUT /api/v2/chats/config/plan-mode-instructions` | `:5718` | `updateChatPlanModeInstructions` (`api.ts:3771-3775`) | `updateChatPlanModeInstructions` (`:2628-2636`) | `UpdateChatPlanModeInstructionsRequest { plan_mode_instructions }` |
| Personal model overrides, admin switch | `GET /api/v2/chats/config/personal-model-overrides` | `:5997` | `getChatPersonalModelOverridesAdminSettings` (`api.ts:3818-3825`) | `chatPersonalModelOverridesAdminSettings` (`:2648-2651`) | `ChatPersonalModelOverridesAdminSettings { allow_users }` |
| | `PUT /api/v2/chats/config/personal-model-overrides` | `:6172` | `updateChatPersonalModelOverridesAdminSettings` (`api.ts:3827-3831`) | `updateChatPersonalModelOverridesAdminSettings` (`:2653-2667`) | `{ allow_users }` |
| Debug logging, admin switch | `GET /api/v2/chats/config/debug-logging` | `:6415` | `getChatDebugLogging` (`api.ts:3833-3840`) | `chatDebugLogging` (`:2680-2683`) | `ChatDebugLoggingAdminSettings { allow_users, forced_by_deployment }` |
| | `PUT /api/v2/chats/config/debug-logging` | `:6444` | `updateChatDebugLogging` (`api.ts:3842-3846`) | `updateChatDebugLogging` (`:2690-2700`) | `UpdateChatDebugLoggingAllowUsersRequest { allow_users }` |
| Debug logging, current user | `GET /api/v2/chats/config/user-debug-logging` | `:6462` | `getUserChatDebugLogging` (`api.ts:3848-3855`) | `userChatDebugLogging` (`:2685-2688`) | `UserChatDebugLoggingSettings { debug_logging_enabled, user_toggle_allowed, forced_by_deployment }` |
| | `PUT /api/v2/chats/config/user-debug-logging` | `:6508` | `updateUserChatDebugLogging` (`api.ts:3857-3861`) | `updateUserChatDebugLogging` (`:2702-2709`) | `UpdateUserChatDebugLoggingRequest { debug_logging_enabled }` |
| Advisor | `GET /api/v2/chats/config/advisor` | `:6559` | `getChatAdvisorConfig` (`api.ts:3905-3910`) | `chatAdvisorConfig` (`:2712-2716`) | `AdvisorConfig { enabled, max_uses_per_run, max_output_tokens }` |
| | `PUT /api/v2/chats/config/advisor` | `:6593` | `updateChatAdvisorConfig` (`api.ts:3912-3916`) | `updateChatAdvisorConfig` (`:2718-2726`) | `UpdateAdvisorConfigRequest { max_uses_per_run, max_output_tokens }` |
| Workspace TTL | `GET /api/v2/chats/config/workspace-ttl` | `:6652` | `getChatWorkspaceTTL` (`api.ts:3918-3924`) | `chatWorkspaceTTL` (`:2730-2733`) | `ChatWorkspaceTTLResponse { workspace_ttl_ms }` |
| | `PUT /api/v2/chats/config/workspace-ttl` | `:6689` | `updateChatWorkspaceTTL` (`api.ts:3926-3930`) | `updateChatWorkspaceTTL` (`:2735-2742`) | `UpdateChatWorkspaceTTLRequest { workspace_ttl_ms }` |
| Retention | `GET /api/v2/chats/config/retention-days` | `:6721` | `getChatRetentionDays` (`api.ts:3932-3938`) | `chatRetentionDays` (`:2746-2749`) | `ChatRetentionDaysResponse { retention_days }` |
| | `PUT /api/v2/chats/config/retention-days` | `:6749` | `updateChatRetentionDays` (`api.ts:3940-3944`) | `updateChatRetentionDays` (`:2751-2758`) | `UpdateChatRetentionDaysRequest { retention_days }` |
| Debug retention | `GET /api/v2/chats/config/debug-retention-days` | `:6773` | `getChatDebugRetentionDays` (`api.ts:3946-3953`) | `chatDebugRetentionDays` (`:2765-2768`) | `ChatDebugRetentionDaysResponse { debug_retention_days }` |
| | `PUT /api/v2/chats/config/debug-retention-days` | `:6803` | `updateChatDebugRetentionDays` (`api.ts:3955-3959`) | `updateChatDebugRetentionDays` (`:2770-2777`) | `UpdateChatDebugRetentionDaysRequest { debug_retention_days }` |
| Auto-archive | `GET /api/v2/chats/config/auto-archive-days` | `:6828` | `getChatAutoArchiveDays` (`api.ts:3961-3968`) | `chatAutoArchiveDays` (`:2781-2784`) | `ChatAutoArchiveDaysResponse { auto_archive_days }` |
| | `PUT /api/v2/chats/config/auto-archive-days` | `:6858` | `updateChatAutoArchiveDays` (`api.ts:3970-3974`) | `updateChatAutoArchiveDays` (`:2786-2793`) | `UpdateChatAutoArchiveDaysRequest { auto_archive_days }` |
| User custom prompt | `GET /api/v2/chats/config/user-prompt` | `:6879` | `getUserChatCustomPrompt` (`api.ts:3976-3982`) | `chatUserCustomPrompt` (`:2797-2800`) | `UserChatCustomPrompt { custom_prompt }` |
| | `PUT /api/v2/chats/config/user-prompt` | `:6912` | `updateUserChatCustomPrompt` (`api.ts:3983-3991`) | `updateUserChatCustomPrompt` (`:2802-2810`) | Body and response `UserChatCustomPrompt`. Status 200 (`exp_chats.go:6910`). The response is written to the cache. |
| User compaction thresholds | `GET /api/v2/chats/config/user-compaction-thresholds` | `:6958` | `getUserChatCompactionThresholds` (`api.ts:4162-4169`) | `userCompactionThresholds` (`:2873-2876`) | `UserChatCompactionThresholds { thresholds: [{ model_config_id, threshold_percent }] }` |
| | `PUT /api/v2/chats/config/user-compaction-thresholds/{modelConfig}` | `:7025` | `updateUserChatCompactionThreshold` (`api.ts:4170-4179`) | `updateUserCompactionThreshold` (`:2878-2889`) | `UpdateUserChatCompactionThresholdRequest { threshold_percent }` (0 to 100). Status 200, `UserChatCompactionThreshold` (`exp_chats.go:7022`). |
| | `DELETE /api/v2/chats/config/user-compaction-thresholds/{modelConfig}` | `:7103` | `deleteUserChatCompactionThreshold` (`api.ts:4180-4186`) | `deleteUserCompactionThreshold` (`:2891-2899`) | 204. |

Field names above are from `codersdk/chats.go:1263-1299`, `codersdk/chats.go:1415-1470`, `codersdk/chats.go:1497-1521` and `codersdk/chats.go:1652-1698`.

Cache effect: each mutation invalidates its own `["chats","config", ...]` key on success. The admin switches also invalidate the related per-user keys (`queries/chats.ts:2659-2666`, `queries/chats.ts:2692-2699`).

The user's provider API keys are in section 12.3. NOT FOUND: any other "secrets" endpoint specific to chats. Searched `api.ts:3229-4362` and `chat_routes.go`.

## 15. Skills (personal and organization, experimental)

These are used by the Agents skill settings and by the composer's skill picker.

Personal skills, base `U = /api/experimental/users/{user}/skills` (`api.ts:359-362`), routes `coderd/coderd.go:1360-1372`:

| Feature | Method and path | Server annotation | `api.ts` function | Query or mutation (`site/src/api/queries/userSkills.ts`) |
|---------|-----------------|-------------------|-------------------|-------------|
| List | `GET U` | `coderd/userskills.go:90-91` | `getUserSkills` (`api.ts:4004-4009`) | `userSkills` (`:10-14`) |
| Get | `GET U/{skillName}` | `coderd/userskills.go:117-118` | `getUserSkillByName` (`api.ts:4011-4019`) | `userSkill` (`:16-20`) |
| Create | `POST U` | `coderd/userskills.go:51-52` (201) | `createUserSkill` (`api.ts:3993-4002`) | `createUserSkill` (`:22`) |
| Update | `PATCH U/{skillName}` | `coderd/userskills.go:150-151` | `updateUserSkill` (`api.ts:4021-4031`) | `updateUserSkill` (`:37`) |
| Delete | `DELETE U/{skillName}` | `coderd/userskills.go:202-203` (204) | `deleteUserSkill` (`api.ts:4033-4035`) | `deleteUserSkill` (`:52`) |

Organization skills, base `O = /api/experimental/organizations/{organization}/skills` (`api.ts:363-368`), routes `coderd/coderd.go:1373-1397`:

| Feature | Method and path | Server annotation | `api.ts` function | Query or mutation (`site/src/api/queries/organizationSkills.ts`) |
|---------|-----------------|-------------------|-------------------|-------------|
| List | `GET O` | `coderd/organizationskills.go:89-90` | `getOrganizationSkills` (`api.ts:4048-4055`) | `organizationSkills` (`:11-15`) |
| Get | `GET O/{skillName}` | `coderd/organizationskills.go:116-117` | `getOrganizationSkillByName` (`api.ts:4057-4065`) | `organizationSkill` (`:17-21`) |
| Create | `POST O` | `coderd/organizationskills.go:39-40` (201) | `createOrganizationSkill` (`api.ts:4037-4046`) | `createOrganizationSkill` (`:81`) |
| Update | `PATCH O/{skillName}` | `coderd/organizationskills.go:132-133` | `updateOrganizationSkill` (`api.ts:4067-4077`) | `updateOrganizationSkill` (`:99`) |
| Delete | `DELETE O/{skillName}` | `coderd/organizationskills.go:184-185` (204) | `deleteOrganizationSkill` (`api.ts:4079-4084`) | `deleteOrganizationSkill` (`:117`) |
| Get ACL | `GET O/{skillName}/acl` | `coderd/organizationskills_acl.go:27-28` | `getOrganizationSkillACL` (`api.ts:4086-4094`) | `organizationSkillACL` (`:26-30`) |
| ACL candidates | `GET O/{skillName}/acl/available` | `coderd/organizationskills_acl.go:65-66` | `getOrganizationSkillACLAvailable` (`api.ts:4096-4108`) | `organizationSkillACLAvailable` (`:32`) |
| Update ACL | `PATCH O/{skillName}/acl` | `coderd/organizationskills_acl.go:80-81` (204) | `updateOrganizationSkillACL` (`api.ts:4110-4116`) | `updateOrganizationSkillACL` (`:56`) |
| Get settings | `GET /api/experimental/organizations/{organization}/skill-settings` | `coderd/organizationskillpreferences.go:31-32` | `getOrganizationSkillSettings` (`api.ts:4118-4125`) | `organizationSkillSettings` (`:148`) |
| Set settings | `PUT /api/experimental/organizations/{organization}/skill-settings` | `coderd/organizationskillpreferences.go:49-50` | `updateOrganizationSkillSettings` (`api.ts:4127-4136`) | `updateOrganizationSkillSettings` (`:154`) |
| Get my preferences | `GET /api/experimental/organizations/{organization}/members/{user}/skill-preferences` | `coderd/organizationskillpreferences.go:99-100` | `getOrganizationSkillPreferences` (`api.ts:4138-4147`), `user = "me"` | `organizationSkillPreferences` (`:179`) |
| Set my preferences | `PATCH /api/experimental/organizations/{organization}/members/{user}/skill-preferences` | `coderd/organizationskillpreferences.go:130-131` | `updateOrganizationSkillPreferences` (`api.ts:4149-4160`) | `updateOrganizationSkillPreferences` (`:185`) |

Types: `SkillMetadata`, `Skill` (adds `content`), `CreateSkillRequest`, `UpdateSkillRequest` (`codersdk/skills.go:15-76`). A skill is invoked from a message with an input part of type `skill-invocation` carrying `skill_source` (`personal`, `org`, `project`, `workspace`) and `skill_name` (`codersdk/chats.go:885-893`, `codersdk/chats.go:917-921`).

## 16. Debug runs (experimental)

| Feature | Method and path | Server handler | `api.ts` function | Query (`queries/chats.ts`) | Response |
|---------|-----------------|----------------|-------------------|----------------------------|----------|
| List runs | `GET /api/experimental/chats/{chat}/debug/runs` | `exp_chats.go:9717`, route `chat_routes.go:131` | `getChatDebugRuns` (`api.ts:3886-3893`) | `chatDebugRuns` (`:2369-2385`) | 200, `ChatDebugRunSummary[]` |
| Get run | `GET /api/experimental/chats/{chat}/debug/runs/{debugRun}` | `exp_chats.go:9753`, route `chat_routes.go:132` | `getChatDebugRun` (`api.ts:3895-3903`) | `chatDebugRun` (`:2387-2402`) | 200, `ChatDebugRun` with `steps` |

Polling: the list polls every 5000 ms, or every 30000 ms while in error state. The detail polls every 5000 ms until `status` (lower-cased) is in a terminal set: `completed`, `success`, `succeeded`, `ok`, `failed`, `error`, `errored`, `interrupted`, `cancelled`, `canceled` (`queries/chats.ts:2339-2402`). Foreground only.

## 17. Server routes that the web frontend does not call

These exist in the route table but have no caller in `site/src` (searched `api.ts` and all of `site/src` with grep for the path fragments). A client that must mirror the web should not depend on them.

| Method and path | Route | Note |
|-----------------|-------|------|
| `POST /api/v2/chats/{chat}/tool-results` | `chat_routes.go:91`, handler `exp_chats.go:9602` | Body `SubmitToolResultsRequest` (`codersdk/chats.go:924-935`). Completes `requires_action` for client-executed dynamic tools. |
| `POST /api/v2/chats/{chat}/reconcile-invalid` | `chat_routes.go:90`, handler `exp_chats.go:4349` | |
| `POST /api/v2/chats/files/{file}/download-url` | `chat_routes.go:43`, handler `exp_chats.go:7294` | Returns `ChatFileDownloadURLResponse` with a short-lived signed URL (`codersdk/chats.go:1133-1141`). |
| `GET /api/v2/chats/files/{file}/download?token=` | `chat_routes.go:22`, handler `exp_chats.go:7360` | No API key. Authenticated by the signed token. |
| `GET /api/v2/chats/{chat}/stream/parts` | `chat_routes.go:106`, handler `exp_chats.go:9817` | Internal relay between replicas (`ARCHITECTURE.md:1664-1668`). |
| `GET /api/experimental/organizations/{organization}/chats/projects/{project}` | `chat_routes.go:146` | Single project. |
| `PUT` and `DELETE /api/experimental/organizations/{organization}/chats/projects/{project}/templates/{template}` | `chat_routes.go:154-157` | Attach and detach a template. |
| `GET`, `POST /api/experimental/organizations/{organization}/chats/projects/{project}/memories`, `GET`, `DELETE .../memories/{memory}` | `chat_routes.go:172-180` | Project memories. |

## 18. Other calls made by the Agents pages (outside this document's scope)

The Agents UI also imports non-chat query modules: `users`, `workspaces`, `workspaceBuilds`, `organizations`, `authCheck`, `workspaceQuota`, `deployment`, `groups` (import census of `site/src/pages/AgentsPage`, `from "#/api/queries/..."`). Direct `API.*` calls found there: `checkAuthorization`, `getApiKey`, `getAuthenticatedUser`, `getWorkspaceBuilds`, `retryWorkspace`, `startWorkspace`, `updateWorkspace`. These are not chat endpoints and are not documented here.

## 19. Index

`E` = `/api/experimental`, `V` = `/api/v2`, `ORG` = `organizations/{organization}`. The last column names the export in `queries/chats.ts` unless another file is named.

| Feature | Method | Path | `api.ts` function | Hook or key |
|---------|--------|------|-------------------|-------------|
| List chats | GET | `V/chats` | `getChats` | `infiniteChats`, `projectChats`, `infiniteProjectFolderChats`, `chatSearch` |
| Get chat | GET | `V/chats/{chat}` | `getChat` | `chat`, `openChat` |
| Create chat | POST | `V/chats` | `createChat` | `createChat` |
| Update chat | PATCH | `V/chats/{chat}` | `updateChat` | `updateChatTitle`, `archiveChat`, `unarchiveChat`, `archiveAndDeleteChat`, `updateChatWorkspace`, `moveChatToProject`, `pinChat`, `unpinChat`, `reorderPinnedChat`, `markChatRead`, `markChatUnread`, `updateChatPlanMode` |
| Chats by workspace | GET | `V/chats/by-workspace` | `getChatsByWorkspace` | `chatsByWorkspace` |
| List messages | GET | `V/chats/{chat}/messages` | `getChatMessages` | `fetchNewestChatMessages`, `fetchOlderChatMessages`, key `chatStoreKey` |
| List prompts | GET | `V/chats/{chat}/prompts` | `getChatPrompts` | `chatPromptsQuery` |
| Send message | POST | `V/chats/{chat}/messages` | `createChatMessage` | `createChatMessage`, `createChatMessageByChatId` |
| Edit message | PATCH | `V/chats/{chat}/messages/{message}` | `editChatMessage` | `editChatMessage` |
| Interrupt | POST | `V/chats/{chat}/interrupt` | `interruptChat` | `interruptChat` |
| Compact | POST | `V/chats/{chat}/compact` | `compactChat` | `compactChat` |
| Clear context | POST | `V/chats/{chat}/clear` | `clearChat` | `clearChat` |
| Refresh context | PUT | `V/chats/{chat}/context` | `refreshChatContext` | `refreshChatContext` |
| Delete queued | DELETE | `V/chats/{chat}/queue/{queuedMessage}` | `deleteChatQueuedMessage` | `deleteChatQueuedMessage` |
| Promote queued | POST | `V/chats/{chat}/queue/{queuedMessage}/promote` | `promoteChatQueuedMessage` | `promoteChatQueuedMessage` |
| Edit queued | PATCH | `V/chats/{chat}/queue/{queuedMessage}` | `editChatQueuedMessage` | `editChatQueuedMessage` |
| Propose title | POST | `V/chats/{chat}/title/propose` | `proposeChatTitle` | `proposeChatTitle` |
| Diff | GET | `V/chats/{chat}/diff` | `getChatDiffContents` | `chatDiffContents` |
| Chat cost | GET | `V/chats/{chat}/cost` | `getChatCost` | `chatCost` |
| Upload file | POST | `V/chats/files?organization=` | `uploadChatFile` | none (hooks `useFileAttachments`, `useChatDraftAttachments`) |
| Fetch file | GET | `V/chats/files/{file}` | `getChatFileText` | `chatFileText`, URL helper `getChatFileURL` |
| List attachments | GET | `V/chats/{chat}/attachments` | `getChatAttachments` | `chatAttachments` |
| Upload workspace file | POST | `V/chats/{chat}/workspace-files` | `uploadChatWorkspaceFile` | none (hook `useWorkspaceFileUploads`) |
| Get chat ACL | GET | `V/chats/{chat}/acl` | `getChatACL` | `chatACL` |
| Update chat ACL | PATCH | `V/chats/{chat}/acl` | `updateChatACL` | `setChatUserRole`, `setChatGroupRole` |
| List projects | GET | `E/chats/projects` | `getChatProjects` | `chatProjects`, `chatProject` (`queries/chatProjects.ts`) |
| Create project | POST | `E/ORG/chats/projects` | `createChatProject` | `createChatProject` (`queries/chatProjects.ts`) |
| Update project | PATCH | `E/ORG/chats/projects/{project}` | `updateChatProject` | `updateChatProject` (`queries/chatProjects.ts`) |
| Delete project | DELETE | `E/ORG/chats/projects/{project}` | `deleteChatProject` | `deleteChatProject` (`queries/chatProjects.ts`) |
| Project instructions | GET, PUT, DELETE | `E/ORG/chats/projects/{project}/instructions` | `getChatProjectInstructions`, `updateChatProjectInstructions`, `deleteChatProjectInstructions` | same names (`queries/chatProjects.ts`) |
| Project ACL | GET, PATCH | `E/ORG/chats/projects/{project}/acl` | `getChatProjectACL`, `updateChatProjectACL` | `chatProjectACL`, `setChatProjectRole` (`queries/chatProjects.ts`) |
| Project skills | GET, POST | `E/ORG/chats/projects/{project}/skills` | `getChatProjectSkills`, `createChatProjectSkill` | `chatProjectSkills`, `createChatProjectSkill` (`queries/chatProjectSkills.ts`) |
| Project skill | GET, PATCH, DELETE | `E/ORG/chats/projects/{project}/skills/{skillName}` | `getChatProjectSkill`, `updateChatProjectSkill`, `deleteChatProjectSkill` | `chatProjectSkill`, `updateChatProjectSkill`, `deleteChatProjectSkill` (`queries/chatProjectSkills.ts`) |
| List models | GET | `V/ORG/chats/models` | `getChatModels` | `chatModels` |
| Model | GET, PATCH, DELETE | `V/ORG/chats/models/{model}` | `getChatModel`, `updateChatModel`, `deleteChatModel` | `chatModel`, `updateChatModel`, `deleteChatModel` |
| Create model | POST | `V/ORG/chats/models` | `createChatModel` | `createChatModel` |
| Model ACL | GET, PATCH | `V/ORG/chats/models/{model}/acl` | `getChatModelACL`, `updateChatModelACL` | `chatModelACL`, `updateChatModelACL` |
| Model ACL candidates | GET | `V/ORG/chats/models/{model}/acl/available` | `getChatModelACLAvailable` | `chatModelACLAvailable` |
| AI providers | GET, POST | `V/ai/providers` | `getAIProviders`, `createAIProvider` | `aiProvidersList`, `chatProviderConfigs`, `createAIProviderMutation` (`queries/aiProviders.ts`) |
| AI provider | GET, PATCH, DELETE | `V/ai/providers/{idOrName}` | `getAIProvider`, `updateAIProvider`, `deleteAIProvider` | `aiProvider`, `updateAIProviderMutation`, `deleteAIProviderMutation` (`queries/aiProviders.ts`) |
| User provider keys | GET | `V/users/{user}/ai-provider-keys` | `getUserAIProviderKeyConfigs` | `userChatProviderConfigs` |
| User provider key | PUT, DELETE | `V/users/{user}/ai-provider-keys/{aiProvider}` | `upsertUserAIProviderKey`, `deleteUserAIProviderKey` | `upsertUserChatProviderKey`, `deleteUserChatProviderKey` |
| Org model overrides | GET | `V/ORG/chats/model-overrides` | `getOrganizationChatModelOverrides` | `organizationChatModelOverrides` |
| Org model override | PUT | `V/ORG/chats/model-overrides/{context}` | `updateOrganizationChatModelOverride` | `updateOrganizationChatModelOverride` |
| Personal model overrides | GET | `V/ORG/members/{user}/chats/model-overrides` | `getUserChatPersonalModelOverrides` | `userChatPersonalModelOverrides` |
| Personal model override | PUT | `V/ORG/members/{user}/chats/model-overrides/{context}` | `updateUserChatPersonalModelOverride` | `updateUserChatPersonalModelOverride` |
| MCP servers | GET, POST | `V/ORG/mcp-servers` | `getMCPServerConfigs`, `createMCPServerConfig` | `mcpServerConfigs`, `createMCPServerConfig` |
| MCP server | GET, PATCH, DELETE | `V/ORG/mcp-servers/{id}` | `getMCPServerConfig`, `updateMCPServerConfig`, `deleteMCPServerConfig` | `mcpServerConfig`, `updateMCPServerConfig`, `deleteMCPServerConfig` |
| MCP server ACL | GET, PATCH | `V/ORG/mcp-servers/{id}/acl` | `getMCPServerConfigACL`, `updateMCPServerConfigACL` | `mcpServerConfigACL`, `updateMCPServerConfigACL` |
| MCP ACL candidates | GET | `V/ORG/mcp-servers/{id}/acl/available` | `getMCPServerConfigACLAvailable` | `mcpServerConfigACLAvailable` |
| MCP OAuth2 connect | GET | `V/ORG/mcp-servers/{id}/oauth2/connect` | `mcpServerOAuth2ConnectPath` (path only) | hook `useMCPOAuthFlow` |
| MCP OAuth2 callback | GET | `E/mcp/servers/{mcpServer}/oauth2/callback` | none | none (browser redirect) |
| MCP OAuth2 disconnect | DELETE | `V/mcp/servers/{mcpServer}/oauth2/disconnect` | `disconnectMCPServerOAuth2` | `disconnectMCPServerOAuth2` |
| System prompt | GET, PUT | `V/chats/config/system-prompt` | `getChatSystemPrompt`, `updateChatSystemPrompt` | `chatSystemPrompt`, `updateChatSystemPrompt` |
| Org system prompt | GET, PUT | `V/ORG/chats/config/system-prompt` | `getOrganizationChatSystemPrompt`, `updateOrganizationChatSystemPrompt` | `organizationChatSystemPrompt`, `updateOrganizationChatSystemPrompt` |
| Plan mode instructions | GET, PUT | `V/chats/config/plan-mode-instructions` | `getChatPlanModeInstructions`, `updateChatPlanModeInstructions` | `chatPlanModeInstructions`, `updateChatPlanModeInstructions` |
| Personal overrides switch | GET, PUT | `V/chats/config/personal-model-overrides` | `getChatPersonalModelOverridesAdminSettings`, `updateChatPersonalModelOverridesAdminSettings` | `chatPersonalModelOverridesAdminSettings`, `updateChatPersonalModelOverridesAdminSettings` |
| Debug logging switch | GET, PUT | `V/chats/config/debug-logging` | `getChatDebugLogging`, `updateChatDebugLogging` | `chatDebugLogging`, `updateChatDebugLogging` |
| User debug logging | GET, PUT | `V/chats/config/user-debug-logging` | `getUserChatDebugLogging`, `updateUserChatDebugLogging` | `userChatDebugLogging`, `updateUserChatDebugLogging` |
| Advisor | GET, PUT | `V/chats/config/advisor` | `getChatAdvisorConfig`, `updateChatAdvisorConfig` | `chatAdvisorConfig`, `updateChatAdvisorConfig` |
| Workspace TTL | GET, PUT | `V/chats/config/workspace-ttl` | `getChatWorkspaceTTL`, `updateChatWorkspaceTTL` | `chatWorkspaceTTL`, `updateChatWorkspaceTTL` |
| Retention days | GET, PUT | `V/chats/config/retention-days` | `getChatRetentionDays`, `updateChatRetentionDays` | `chatRetentionDays`, `updateChatRetentionDays` |
| Debug retention days | GET, PUT | `V/chats/config/debug-retention-days` | `getChatDebugRetentionDays`, `updateChatDebugRetentionDays` | `chatDebugRetentionDays`, `updateChatDebugRetentionDays` |
| Auto-archive days | GET, PUT | `V/chats/config/auto-archive-days` | `getChatAutoArchiveDays`, `updateChatAutoArchiveDays` | `chatAutoArchiveDays`, `updateChatAutoArchiveDays` |
| User custom prompt | GET, PUT | `V/chats/config/user-prompt` | `getUserChatCustomPrompt`, `updateUserChatCustomPrompt` | `chatUserCustomPrompt`, `updateUserChatCustomPrompt` |
| Compaction thresholds | GET | `V/chats/config/user-compaction-thresholds` | `getUserChatCompactionThresholds` | `userCompactionThresholds` |
| Compaction threshold | PUT, DELETE | `V/chats/config/user-compaction-thresholds/{modelConfig}` | `updateUserChatCompactionThreshold`, `deleteUserChatCompactionThreshold` | `updateUserCompactionThreshold`, `deleteUserCompactionThreshold` |
| Personal skills | GET, POST | `E/users/{user}/skills` | `getUserSkills`, `createUserSkill` | `userSkills`, `createUserSkill` (`queries/userSkills.ts`) |
| Personal skill | GET, PATCH, DELETE | `E/users/{user}/skills/{skillName}` | `getUserSkillByName`, `updateUserSkill`, `deleteUserSkill` | `userSkill`, `updateUserSkill`, `deleteUserSkill` (`queries/userSkills.ts`) |
| Org skills | GET, POST | `E/ORG/skills` | `getOrganizationSkills`, `createOrganizationSkill` | `organizationSkills`, `createOrganizationSkill` (`queries/organizationSkills.ts`) |
| Org skill | GET, PATCH, DELETE | `E/ORG/skills/{skillName}` | `getOrganizationSkillByName`, `updateOrganizationSkill`, `deleteOrganizationSkill` | `organizationSkill`, `updateOrganizationSkill`, `deleteOrganizationSkill` (`queries/organizationSkills.ts`) |
| Org skill ACL | GET, PATCH | `E/ORG/skills/{skillName}/acl` | `getOrganizationSkillACL`, `updateOrganizationSkillACL` | `organizationSkillACL`, `updateOrganizationSkillACL` (`queries/organizationSkills.ts`) |
| Org skill ACL candidates | GET | `E/ORG/skills/{skillName}/acl/available` | `getOrganizationSkillACLAvailable` | `organizationSkillACLAvailable` (`queries/organizationSkills.ts`) |
| Org skill settings | GET, PUT | `E/ORG/skill-settings` | `getOrganizationSkillSettings`, `updateOrganizationSkillSettings` | `organizationSkillSettings`, `updateOrganizationSkillSettings` (`queries/organizationSkills.ts`) |
| Skill preferences | GET, PATCH | `E/ORG/members/{user}/skill-preferences` | `getOrganizationSkillPreferences`, `updateOrganizationSkillPreferences` | `organizationSkillPreferences`, `updateOrganizationSkillPreferences` (`queries/organizationSkills.ts`) |
| Debug runs | GET | `E/chats/{chat}/debug/runs` | `getChatDebugRuns` | `chatDebugRuns` |
| Debug run | GET | `E/chats/{chat}/debug/runs/{debugRun}` | `getChatDebugRun` | `chatDebugRun` |
| Model prices | GET | `E/ai/model-prices` | `getAIModelPrices` | `aiModelPrices` (`queries/aiProviders.ts`) |
| Org AI spend | GET | `E/ORG/ai/spend/users` | `getOrganizationAISpendUsers` | `paginatedOrganizationAISpend` (`queries/aiBridge.ts`) |
| Chat stream | WS | `V/chats/{chat}/stream` | `watchChat` | hook `useChatStore`, see `05-realtime.md` |
| Chat list watch | WS | `V/chats/watch` | `watchChats` | `AgentsPageLayout`, see `05-realtime.md` |
| Git watch | WS | `V/chats/{chat}/stream/git` | `watchChatGit` | hook `useGitWatcher`, see `05-realtime.md` |
| Desktop | WS | `E/chats/{chat}/stream/desktop` | `watchChatDesktop` | hook `useDesktopConnection`, see `05-realtime.md` |
