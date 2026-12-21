# 05. Coder Agents realtime contract (WebSockets)

This document describes every streaming endpoint the web frontend opens for Coder Agents, read from the source at commit `5f61a045ab6c50b93603b520fea62f2911ac232a`. Request and response endpoints are in `04-api-agents.md`.

Markers used in this document:

- `INFERRED:` the statement is deduced from code that was read, but is not stated by that code directly.
- `NOT FOUND:` the item was looked for and not located. The places searched are named.

Citation shorthand. All paths are relative to the repository root.

| Shorthand            | Full path                                                              |
|----------------------|------------------------------------------------------------------------|
| `api.ts`             | `site/src/api/api.ts`                                                  |
| `queries/chats.ts`   | `site/src/api/queries/chats.ts`                                        |
| `exp_chats.go`       | `coderd/exp_chats.go`                                                  |
| `chat_routes.go`     | `coderd/chat_routes.go`                                                |
| `ARCHITECTURE.md`    | `coderd/x/chatd/ARCHITECTURE.md`                                       |
| `useChatStore.ts`    | `site/src/pages/AgentsPage/components/ChatConversation/useChatStore.ts`|
| `chatStore.ts`       | `site/src/pages/AgentsPage/components/ChatConversation/chatStore.ts`   |
| `AgentsPageLayout.tsx` | `site/src/pages/AgentsPage/AgentsPageLayout.tsx`                     |
| `reconnectingWebSocket.ts` | `site/src/utils/reconnectingWebSocket.ts`                        |
| `OneWayWebSocket.ts` | `site/src/utils/OneWayWebSocket.ts`                                    |

## 1. Overview

| Endpoint | Transport | Direction | Frame payload | `api.ts` helper | Consumer |
|----------|-----------|-----------|---------------|-----------------|----------|
| `GET /api/v2/chats/{chat}/stream` | WebSocket, text frames | server to client only | JSON array of `ChatStreamEvent` | `watchChat` (`api.ts:71-86`) | `useChatStore.ts:433-441` |
| `GET /api/v2/chats/watch` | WebSocket, text frames | server to client only | one JSON `ChatWatchEvent` | `watchChats` (`api.ts:88-98`) | `AgentsPageLayout.tsx:329-479` |
| `GET /api/v2/chats/{chat}/stream/git` | WebSocket, text frames | both | JSON `WorkspaceAgentGitServerMessage` and `WorkspaceAgentGitClientMessage` | `watchChatGit` (`api.ts:100-102`) | `site/src/pages/AgentsPage/hooks/useGitWatcher.ts:87-179` |
| `GET /api/experimental/chats/{chat}/stream/desktop` | WebSocket, binary frames | both | raw RFB (VNC) bytes | `watchChatDesktop` (`api.ts:104-111`) | `site/src/pages/AgentsPage/hooks/useDesktopConnection.ts:236-240` |
| `GET /api/v2/chats/{chat}/stream/parts` | WebSocket | both | internal | none | Not called by the frontend. Used between coderd replicas (`ARCHITECTURE.md:1664-1668`). |

None of these is Server-Sent Events. The chat stream and the chat watch use the `OneWayWebSocket` wrapper, which is a plain WebSocket that parses each text frame as JSON and never sends (`OneWayWebSocket.ts:1-16`, `OneWayWebSocket.ts:156-176`). Their payload types are `ChatStreamEvent[]` and `ChatWatchEvent` (`api.ts:74`, `api.ts:88`), not the `ServerSentEvent` envelope that other Coder watch endpoints use (`api.ts:52-58`). The server side is `websocket.Accept` followed by a JSON encoder writing text frames (`exp_chats.go:4056`, `exp_chats.go:4070`, `exp_chats.go:4083-4090`, `exp_chats.go:352`, `exp_chats.go:364-369`).

### 1.1 How the web client builds the socket URL

- Scheme: `wss:` when the page is `https:`, else `ws:`. Host: `location.host` (`OneWayWebSocket.ts:116-117`, `api.ts:4431-4434`).
- `OneWayWebSocket` only accepts routes that start with `/api/v2/` or `/api/experimental` (`OneWayWebSocket.ts:101-108`).
- Token: if `API.getSessionToken()` returns a value, the helpers add the query parameter `coder_session_token=<token>` (`api.ts:46`, `api.ts:77-80`, `api.ts:89-93`, `api.ts:4423-4430`). The code comment gives the reason: browsers cannot attach custom headers to WebSocket connections (`api.ts:4423-4426`). In a normal browser session no token is set on the axios instance and the socket is authenticated by the cookie. INFERRED from `api.ts:4467-4471` together with the cookie priority in `coderd/httpmw/apikey.go:1031-1034`.
- No WebSocket subprotocol is requested for the chat endpoints (`api.ts:83-85`, `api.ts:94-97`, `api.ts:4432-4434`).

### 1.2 Server behaviour shared by all chat sockets

- Authentication: all four routes sit behind the API key middleware (`chat_routes.go:25`, `chat_routes.go:117`). Token sources and their order are in `04-api-agents.md` section 1.2.
- Per-chat routes run `ExtractChatParam` first. An invalid UUID gives 400 and an unreadable or missing chat gives 404, before any upgrade (`chat_routes.go:73-74`, `chat_routes.go:127-128`, `coderd/httpmw/chatparam.go:26-33`, `coderd/httpmw/httpmw.go:28-29`).
- Keepalive: coderd sends a WebSocket ping frame every 15 seconds and waits up to 15 seconds for the pong. On failure it closes the connection with status `StatusGoingAway` and reason "liveness probe failed" (`coderd/httpapi/websocket.go:16`, `coderd/httpapi/websocket.go:80-107`, `coderd/httpapi/websocket.go:109-125`). All four handlers install this watcher (`exp_chats.go:4073`, `exp_chats.go:367`, `exp_chats.go:2449`, `exp_chats.go:2608`). There is no application-level ping message.
- Errors before the upgrade are ordinary JSON `codersdk.Response` bodies with an HTTP status (for example `exp_chats.go:4015-4018`). The subscription is made before the upgrade on purpose so failures can be reported as HTTP errors (`exp_chats.go:4044-4045`, `exp_chats.go:300-301`).
- The handshake request passes through the API rate limiter like any other request (`coderd/coderd.go:1470-1473`, `coderd/coderd.go:1349-1352`).
- CSRF does not apply to the handshake: GET requests are exempt (`coderd/httpmw/csrf.go:44`).

## 2. Chat stream: `GET /api/v2/chats/{chat}/stream`

Server handler: `streamChat` (`exp_chats.go:4000-4148`). Route: `chat_routes.go:105`. Design: `ARCHITECTURE.md:1376-1777`.

### 2.1 Query parameters

| Name | Type | Sent by web | Meaning |
|------|------|-------------|---------|
| `snapshot_version` | integer, at least 1 | Always. Value is the store's synced snapshot version (`api.ts:75-76`, `useChatStore.ts:435-436`). | Send what changed at this snapshot version or later (`exp_chats.go:3953`). |
| `after_id` | integer | Never. | Skip snapshot messages with ID at or before this cursor. Ignored when `snapshot_version` is set (`exp_chats.go:3952`, `exp_chats.go:3973`). |
| `coder_session_token` | string | Only when a header token is set (`api.ts:77-80`). | Authentication. |

Validation, all before the upgrade:

- `after_id` not an integer: 400 "Invalid after_id parameter." (`exp_chats.go:4010-4021`).
- `snapshot_version` not an integer or below 1: 400 "Invalid snapshot_version parameter." with detail "snapshot_version must be a positive integer." (`exp_chats.go:4022-4033`).
- `snapshot_version` above the chat's current snapshot version: 400 with detail telling the client to request the newest messages page again and reopen with its `snapshot_version` (`exp_chats.go:4034-4042`).
- Chat daemon not running: 503 (`exp_chats.go:4006-4008`, `exp_chats.go:249-258`).
- Subscription or first database read failed: 500 "Failed to open the chat stream." (`exp_chats.go:4046-4053`, `exp_chats.go:3999`).

Edge case: the web helper always sets `snapshot_version`, including when the store value is `0` (`api.ts:76`). The store value is `page.snapshot_version ?? 0` (`chatStore.ts:346-348`), and a value of `0` would be rejected with 400 (`exp_chats.go:4026`). The `chats.snapshot_version` column is `bigint DEFAULT 1 NOT NULL` (`coderd/database/dump.sql:2481`, `coderd/database/dump.sql:2511`), so the newest messages page reports at least 1. INFERRED: `0` is not sent in practice. Do not open the stream before the newest messages page has loaded, and do not invent a version.

### 2.2 Framing

- Each WebSocket message is one text frame holding a JSON array of one or more `ChatStreamEvent` objects (`exp_chats.go:3946`, `exp_chats.go:3957`, `exp_chats.go:4085-4090`).
- A batch holds at most 256 events (`exp_chats.go:78`). The initial snapshot is sent in chunks of 256 (`exp_chats.go:4116-4125`). Live events are drained from the channel into batches of up to 256 (`exp_chats.go:4092-4114`, `exp_chats.go:4127-4147`).
- The server never reads application messages. It calls `CloseRead`, and the endpoint description states "The server closes the connection if you send a message." (`exp_chats.go:4068`, `exp_chats.go:3946`).
- The Go SDK sets a client read limit of 4 MiB and disables compression for this socket (`codersdk/chats.go:3089-3097`).

### 2.3 Event envelope

`ChatStreamEvent` (`codersdk/chats.go:2412-2434`):

```
type             ChatStreamEventType
chat_id          UUID string
message?         ChatMessage
message_part?    ChatStreamMessagePart
status?          ChatStreamStatus
error?           ChatError
retry?           ChatStreamRetry
queued_messages? ChatQueuedMessage[]
action_required? ChatStreamActionRequired
history_reset?   ChatStreamHistoryReset
snapshot_version? int64
```

Discriminator `type` values, verbatim (`codersdk/chats.go:2147-2157`, `site/src/api/typesGenerated.ts:4009-4018`):

| `type` | Payload field and type | Meaning | Web handling (`useChatStore.ts`) |
|--------|------------------------|---------|----------------------------------|
| `message_part` | `message_part`: `ChatStreamMessagePart { role?, part: ChatMessagePart, history_version?, generation_attempt?, seq? }` (`codersdk/chats.go:2195-2202`) | A streaming chunk of the response being generated. Not durable. | Buffered and applied on a zero-delay timer. Dropped after a turn-completed status until another status arrives (`:160-189`, `:261-274`). |
| `message` | `message`: `ChatMessage` (`codersdk/chats.go:493-509`) | A message committed to the database. | Buffered parts are flushed first. The message is upserted by ID. An assistant message clears the live preview in the same batch (`:312-331`, `:407-430`). |
| `status` | `status`: `ChatStreamStatus { status: ChatStatus }` (`codersdk/chats.go:2204-2207`) | The chat's status. | Stored. `waiting` or `paused` marks the turn completed and discards buffered parts. Also patches the sidebar row's status (`:335-365`). |
| `error` | `error`: `ChatError { message, detail?, kind?, provider?, retryable, status_code? }` (`codersdk/chats.go:2246-2262`) | The chat's persisted error. | Sets status `error`, stores the turn error, clears preview and retry state (`:366-385`). A missing payload falls back to kind `generic` and message "Chat processing failed." (`:367-370`). |
| `queue_update` | `queued_messages`: `ChatQueuedMessage[]` (`codersdk/chats.go:2159-2176`) | The full current queue in delivery order: steer messages first, then queue messages (`codersdk/chats.go:2421-2423`). | Replaces the queue. A missing field is read as an empty list (`:332-334`). |
| `retry` | `retry`: `ChatStreamRetry { attempt, delay_ms, error, kind?, provider?, status_code?, retrying_at }` (`codersdk/chats.go:2264-2281`) | The worker is waiting before retrying a failed generation attempt. | Clears the preview and shows the retry state (`:386-394`). |
| `action_required` | `action_required`: `ChatStreamActionRequired { tool_calls: ChatStreamToolCall[] }`, each `{ tool_call_id, tool_name, args }` (`codersdk/chats.go:2283-2294`) | A client-executed dynamic tool call is pending. | Not handled. It falls into the `default` branch (`:395-396`). |
| `preview_reset` | none | Reset of the live preview. Emitted when the history version changes or a new generation attempt starts (`ARCHITECTURE.md:1394`). | Discards buffered parts and clears the preview (`:306-310`). |
| `history_reset` | `history_reset`: `ChatStreamHistoryReset { from_message_id }` (`codersdk/chats.go:2436-2443`) | An edit deleted message `from_message_id` and every later message. | Deletes every stored message with ID at or above `from_message_id`, unless a reset at this version or later was already applied. Invalidates searches (`:293-304`, `chatStore.ts:442-456`). An event without the payload is skipped (`:294-297`). |

Enumerations carried inside the payloads, verbatim:

- `ChatStatus`: `waiting`, `running`, `error`, `requires_action`, `interrupting`, `paused` (`codersdk/chats.go:122-132`).
- `ChatMessageRole`: `system`, `user`, `assistant`, `tool` (`codersdk/chats.go:528-533`).
- `ChatMessagePartType`: `text`, `reasoning`, `tool-call`, `tool-result`, `source`, `file`, `file-reference`, `context-file`, `skill`, `workspace-file-reference`, `skill-invocation`, `hook-context`, `hook-notice` (`codersdk/chats.go:538-562`). The generated TypeScript union `ChatMessagePart` has no variant for `hook-context` (`site/src/api/typesGenerated.ts:3072-3084`), although the string is in `ChatMessagePartType` (`site/src/api/typesGenerated.ts:3087-3100`).
- Streaming-only fields on a part: `args_delta` on `tool-call`, `result_delta`, `reasoning_delta` and `result_reset` on `tool-result` (`codersdk/chats.go:613`, `codersdk/chats.go:623-625`).
- `ChatErrorKind`: `generic`, `overloaded`, `rate_limit`, `timeout`, `stream_silence_timeout`, `auth`, `config`, `usage_limit`, `missing_key`, `provider_disabled`, `content_filter`, `hook_dispatch_failed`, `hook_denied` (`codersdk/chats.go:2212-2226`).
- `ChatBusyBehavior` on queued messages: `steer`, `queue` (`codersdk/chats.go:1050-1057`).

`chat_id` on an event can differ from the chat in the URL. The web client then skips `message_part` events, records a status override for that other chat on `status` events, and ignores everything else (`useChatStore.ts:262-264`, `useChatStore.ts:276-282`). INFERRED: these are events of subagent (child) chats, from the name `setSubagentStatusOverride` (`chatStore.ts:628-640`).

### 2.4 Ordering and versions

- The server increases a chat's `snapshot_version` by 1 each time it changes the chat's messages, queue or status (`exp_chats.go:3959`).
- On a stream opened with `snapshot_version`, the `message`, `queue_update` and `history_reset` events carry `snapshot_version`, the chat's version when that change was made (`exp_chats.go:3976`, `codersdk/chats.go:2428-2433`). Other event types do not carry it.
- The server reads the chat when the stream opens and each time the chat changes. Each read sends the changes since the previous read (`exp_chats.go:3965-3966`).
- Within one read, versioned events are sent in order of `snapshot_version`. Within one version: `history_reset` first, then `message` events by message ID, then `queue_update`. The `status`, `error`, `action_required`, `retry` and `preview_reset` events of the read come after them. `message_part` events are sent between reads (`exp_chats.go:3977-3980`, `ARCHITECTURE.md:1490-1503`).
- A `message_part` belongs to an episode identified by `history_version` and `generation_attempt`. Within an episode `seq` starts at 1 and increases by 1. The server only emits a part whose `seq` is the previous one plus 1 for the current episode (`ARCHITECTURE.md:1684`, `ARCHITECTURE.md:1731-1757`).
- Notifications that drive the stream are best-effort. A replica-wide poller re-reads registered chats every 10 seconds as a backstop (`ARCHITECTURE.md:838-845`, `ARCHITECTURE.md:1639-1641`). Events can therefore arrive up to about 10 seconds late when a notification is dropped. INFERRED from those two passages.

### 2.5 What a new connection sends

On every new connection (`exp_chats.go:3967-3992`):

1. With `snapshot_version = S`: a `message` event for each non-deleted message that changed at version `S` or later, a `history_reset` for each edit at `S` or later, and a `queue_update` if the queue changed at `S` or later.
2. The chat's current `status`, always.
3. When applicable, the current `error`, the pending `retry`, or the pending `action_required`, again.
4. The `message_part` events of the response the agent is currently writing, again from its first part.

Without `snapshot_version` (`exp_chats.go:3994-3997`): events carry no `snapshot_version`, `history_reset` has no `from_message_id`, and after a `history_reset` the server sends every message in the chat. With `after_id` equal to the ID of a live message, only messages with a higher ID are sent. With `after_id` unset or pointing at a deleted message, every live message is sent, preceded by `history_reset` if the chat has a deleted message. The web client does not use this mode.

The newest messages page and the stream can overlap. The server reads the page's `snapshot_version` before reading the page's messages and queue, so the page can already contain changes with a higher version, and the stream can send changes that are already in the page (`exp_chats.go:3961-3963`, `exp_chats.go:2048-2052`). A messages page requested with `before_id` has no `snapshot_version` and can contain messages that a later edit deleted (`exp_chats.go:3987-3988`).

### 2.6 Side effects

- If the caller owns the chat, opening the stream marks the chat read, and closing the stream marks it read again (`exp_chats.go:4075-4081`). Shared readers do not move the read cursor.
- The web client clears the unread flag of the open chat in its list cache at the same time (`AgentsPageLayout.tsx:308-328`).

### 2.7 Close behaviour

- The handler returns, and the connection closes, when the request context is cancelled, the event channel closes, or a write fails (`exp_chats.go:4127-4147`). Expected termination causes are listed in `ARCHITECTURE.md:1759-1769`.
- Liveness failure: close status `StatusGoingAway` with reason "liveness probe failed" (`coderd/httpapi/websocket.go:104`).
- INFERRED: a normal handler return closes with status 1000 (normal closure) through `wsNetConn.Close()` (`exp_chats.go:4070-4071`, `codersdk/websocket.go:34-37`). NOT FOUND: the close code in repository code. It is chosen inside the `github.com/coder/websocket` library (`go.mod:201`), whose source is not in the repository.
- INFERRED: a client that sends a data frame is closed with a policy-violation status by the same library (`exp_chats.go:4068`, `exp_chats.go:3946`).
- The Go SDK treats `StatusNormalClosure` and `StatusGoingAway` as a clean end and any other read error as a stream error (`codersdk/chats.go:3121-3138`).
- The web client does not inspect close codes. Any `close` or `error` event is a disconnect (`reconnectingWebSocket.ts:256-278`).

### 2.8 How the web client loads and resumes a chat without duplicates

1. Load the newest messages page with `GET /api/v2/chats/{chat}/messages?limit=50` and extend it back to the start of its oldest turn (`queries/chats.ts:1464-1529`, details in `04-api-agents.md` section 3.1). The store query never refetches: `staleTime: "static"`, `retry: false` (`useChatStore.ts:80-91`).
2. Seed the store: messages keyed by ID, the queue, `has_more`, and `syncedSnapshotVersion = page.snapshot_version ?? 0` (`chatStore.ts:346-358`).
3. Only after the page has loaded, and only when the AI Gateway is not disabled, open the stream with `snapshot_version = syncedSnapshotVersion` (`useChatStore.ts:152-154`, `useChatStore.ts:433-441`).
4. For each event of the open chat, advance `syncedSnapshotVersion` to `max(current, event.snapshot_version ?? 0)` before applying the event (`useChatStore.ts:284-286`, `chatStore.ts:497-499`).
5. Messages are upserted into a map keyed by message ID. An identical message is a no-op and a changed one replaces the stored one, so a replayed `message` cannot create a duplicate (`chatStore.ts:360-392`).
6. `history_reset` is applied only when its version is above the last applied reset version (`chatStore.ts:442-456`).
7. On reconnect, step 3 runs again with the current `syncedSnapshotVersion` (`useChatStore.ts:434-437`). The server resends everything at or after that version, and steps 5 and 6 make the replay idempotent.
8. The live preview is not resumed. On `open` the client drops the preview, the reconnect banner, the client error and the retry state, and discards buffered parts (`useChatStore.ts:442-455`, `chatStore.ts:611-627`). The server then replays the current response's parts from the first part (`exp_chats.go:3992`).
9. A frame that fails JSON parsing sets the client error "Failed to parse a chat stream update. Reconnecting." and closes the socket, which triggers a reconnect from the last applied version (`useChatStore.ts:228-239`).
10. Older pages loaded while scrolling are merged by skipping IDs already in the store, and are dropped if a history reset happened during the request (`chatStore.ts:457-479`).
11. The store survives leaving and reopening the chat for as long as React Query keeps the unused query, and the stream then resumes from the stored version (`useChatStore.ts:76-79`).

The chat entity is also polled every 5000 ms while the chat is `running` and not archived (`queries/chats.ts:1444-1454`). The comment at the call site says `queued_for_capacity` depends on this poll (`site/src/pages/AgentsPage/AgentChatPage/AgentChatPage.tsx:158-181`).

## 3. Chat list watch: `GET /api/v2/chats/watch`

Server handler: `watchChats` (`exp_chats.go:295-373`). Route: `chat_routes.go:39`.

- Query parameters: none, other than `coder_session_token` when a header token is set (`api.ts:88-98`).
- Scope: the handler subscribes to the pubsub channel of the authenticated user, `ChatWatchEventChannel(apiKey.UserID)` (`exp_chats.go:312`).
- Framing: one JSON `ChatWatchEvent` per text frame (`exp_chats.go:288`, `exp_chats.go:334`). The server calls `CloseRead` and closes the connection if the client sends a message (`exp_chats.go:288`, `exp_chats.go:362`).
- There is no cursor and no replay. Events published while the socket is down are not delivered later. INFERRED from the absence of any query parameter or snapshot in `exp_chats.go:295-373`. The web client compensates by refetching on every `open` (see 3.3).
- Pre-upgrade error: 500 "Failed to subscribe to chat events." (`exp_chats.go:341-349`).

### 3.1 Event envelope

`ChatWatchEvent` (`codersdk/chats.go:2397-2410`):

```
kind                 ChatWatchEventKind
chat                 Chat
tool_calls?          ChatStreamToolCall[]      (when kind is action_required)
changed_diff_status? ChangedDiffStatus         (when kind is diff_status_change)
```

`ChangedDiffStatus { ref: DiffStatusRef { remote_origin, git_branch }, status: ChatDiffStatus | null }` (`codersdk/chats.go:2100-2112`). When the ref has no stored status any more, `status` has only `chat_id` (`codersdk/chats.go:2107-2108`). The web treats that as a tombstone and removes the ref (`queries/chats.ts:714-722`, `queries/chats.ts:815-827`).

Discriminator `kind` values, verbatim (`codersdk/chats.go:2369-2395`, `site/src/api/typesGenerated.ts:4252-4262`):

| `kind` | Meaning | Web handling (`AgentsPageLayout.tsx`) |
|--------|---------|----------------------------------------|
| `status_change` | The chat's status changed. | Merge status. Set `has_unread: true` unless it is the open chat (`queries/chats.ts:887-890`). May play a chime for root chats (`:346-353`, `:127-131`). Invalidate by-workspace and searches. Invalidate cost when the new status is not active (`:141-152`). |
| `summary_change` | `last_turn_summary` changed. | Take only `last_turn_summary` (`queries/chats.ts:881-883`). Invalidate cost. |
| `chat_summary_change` | The whole-chat `summary` changed. | Take only `summary` (`queries/chats.ts:884-886`). Invalidate cost. |
| `title_change` | Published after each title write. | Take only `title`, `title_source`, `title_updated_at`, ordered by `title_updated_at` (`queries/chats.ts:791-813`). Invalidate searches and cost. |
| `created` | A chat was created. Also published for each family member when a chat is unarchived (`queries/chats.ts:615-622`). | Root chat: prepend to matching sidebar lists and invalidate lists, by-workspace and searches (`:407-411`, `queries/chats.ts:623-638`). Child chat: add to the parent's `children` (`:385-406`). |
| `deleted` | Published once per family member when a chat is archived. There is no hard-delete wire event (`:355-360`, `queries/chats.ts:591-597`). | Patch `archived: true` in place, remove from by-workspace, invalidate lists, by-workspace and searches (`:355-363`, `queries/chats.ts:598-613`). |
| `diff_status_change` | One tracked git ref changed. `changed_diff_status` names it. | Merge `diff_statuses` and `diff_status` by ref. Invalidate the chat's diff contents. Invalidate searches (`:364-369`, `queries/chats.ts:815-847`). |
| `action_required` | Pending dynamic tool calls. `tool_calls` lists them. | Invalidate by-workspace and searches (`queries/chats.ts:1052-1079`). No tool execution in the web client. |
| `context_dirty` | The chat's pinned workspace context changed or was first populated (`codersdk/chats.go:2384-2390`). | Merge `context` flags regardless of timestamps, then invalidate the chat entity (`:440-448`, `queries/chats.ts:848-856`). |
| `project_change` | Published for each chat of a family after its root moved between projects (`codersdk/chats.go:2391-2394`). | Take `project_id` only from this kind (`queries/chats.ts:894-897`). Reset or invalidate the chat entity. For a root chat, reset chat lists that have never loaded (`:449-460`). |

### 3.2 Merge rules the web client applies

Watch events can arrive stale or out of order, so the web client does not overwrite a cached chat with `event.chat`. It merges per event kind (`queries/chats.ts:769-938`):

- Row fields (`status`, `workspace_id`, `build_id`, `last_model_config_id`, `updated_at`) are adopted only when the event's `updated_at` is not older than the cached `updated_at`, and never from a `title_change` event (`queries/chats.ts:786-796`, `queries/chats.ts:861-875`, `queries/chats.ts:891-893`).
- `build_id` is adopted only when the event's `agent_id` equals the cached `agent_id`. `agent_id` itself is never adopted from a watch event (`queries/chats.ts:864-870`).
- `queued_for_capacity` is set to false on a `status_change` to anything other than `running` (`queries/chats.ts:857-860`).
- Before applying an event the client cancels in-flight list refetches and the loaded entity refetch, so a slower HTTP response cannot overwrite the event (`AgentsPageLayout.tsx:373-382`, `queries/chats.ts:1138-1169`).
- A frame that fails JSON parsing is logged and ignored. The socket stays open (`AgentsPageLayout.tsx:335-338`).

### 3.3 On every `open`

The client invalidates chat lists, by-workspace and searches, and for the open chat also the chat entity and its diff contents, because events missed while disconnected only reach the cache through a refetch (`AgentsPageLayout.tsx:465-477`).

## 4. Git watch: `GET /api/v2/chats/{chat}/stream/git`

Server handler: `watchChatGit` (`exp_chats.go:2359-2500`). Route: `chat_routes.go:107`. The handler proxies a git watch stream of the chat workspace's agent in both directions (`exp_chats.go:2424-2495`).

- Query parameters: none besides `coder_session_token` when a header token is set (`api.ts:100-102`, `api.ts:4427-4430`).
- Server to client, JSON text frames: `WorkspaceAgentGitServerMessage { type, scanned_at?, repositories?, message? }` (`codersdk/workspaceagents.go:785-792`). `type` values: `changes`, `error` (`codersdk/workspaceagents.go:776-783`). `repositories` items: `WorkspaceAgentRepoChanges { repo_root, branch, remote_origin?, unified_diff?, removed? }` (`codersdk/workspaceagents.go:794-804`).
- Client to server, JSON text frames: `WorkspaceAgentGitClientMessage { type }` with the single value `refresh` (`codersdk/workspaceagents.go:758-770`). The web sends `{"type":"refresh"}` (`site/src/pages/AgentsPage/hooks/useGitWatcher.ts:69-80`).
- Semantics: each `changes` message is a delta since the previous message (`exp_chats.go:2349`, `codersdk/workspaceagents.go:777-779`). The first `changes` message of a connection is the full state, and the web client replaces its whole map with it (`site/src/pages/AgentsPage/hooks/useGitWatcher.ts:91-116`). A repository with `removed: true` is deleted from the map (`site/src/pages/AgentsPage/hooks/useGitWatcher.ts:122-126`). An `error` message is only logged (`site/src/pages/AgentsPage/hooks/useGitWatcher.ts:158-160`).
- Compression: the server accepts with `CompressionNoContextTakeover` (`exp_chats.go:2434-2436`).
- Authorization: the caller needs `application_connect` or `ssh` permission on the chat's workspace, else 403 (`exp_chats.go:2339-2343`).
- Pre-upgrade errors, all 400 unless noted: "Chat has no workspace to watch." (`exp_chats.go:2366`, `exp_chats.go:2317-2321`, `codersdk/chats.go:2129`), "Chat workspace not found." (`exp_chats.go:2325-2329`, `codersdk/chats.go:2130`), "No eligible agent found for chat workspace." (`exp_chats.go:2378-2385`), "Agent state is ..., it must be in the "connected" state." (`exp_chats.go:2404-2409`, `codersdk/chats.go:2137-2142`), 500 for agent dial or watch failures (`exp_chats.go:2411-2431`). The agent dial has a 30 second timeout (`exp_chats.go:2411`).
- Close: the server closes the client stream with `StatusGoingAway` when either side ends (`exp_chats.go:2497-2499`).
- Web connection rules: connect only while the workspace agent status is `connected` (`site/src/pages/AgentsPage/hooks/useGitWatcher.ts:82-85`). Reconnect with the shared utility and a 30000 ms cap instead of 10000 ms (`site/src/pages/AgentsPage/hooks/useGitWatcher.ts:176-178`). On disconnect, the panel shows "Connection lost. Reconnecting…" (`site/src/pages/AgentsPage/components/GitPanel/GitPanel.tsx:303`).

## 5. Desktop: `GET /api/experimental/chats/{chat}/stream/desktop`

Server handler: `watchChatDesktop` (`exp_chats.go:2516-2612`). Route: `chat_routes.go:129`.

- The socket is a raw binary pipe to the agent's desktop VNC connection: binary frames, copied in both directions (`exp_chats.go:2512`, `exp_chats.go:2581`, `exp_chats.go:2605-2610`). The protocol on the wire is RFB. The web client hands the socket to noVNC with `shared: true` and sets `binaryType = "arraybuffer"` (`api.ts:104-111`, `site/src/pages/AgentsPage/hooks/useDesktopConnection.ts:236-240`).
- Compression is disabled and there is no read limit on the server side (`exp_chats.go:2591-2600`).
- Authorization and pre-upgrade errors mirror the git watch: 400 "Chat has no workspace." (`exp_chats.go:2523`), 400 "No eligible agent found for chat workspace." (`exp_chats.go:2535-2541`), 400 "Agent state is ..., must be connected." (`exp_chats.go:2561-2565`), 500 "Failed to dial workspace agent." and "Failed to connect to agent desktop." (`exp_chats.go:2571-2587`), 403 without workspace permission (`exp_chats.go:2339-2343`).
- NOT FOUND: a route-level experiment gate. The route has no `RequireExperiment` middleware (`chat_routes.go:127-135`). The `chat-virtual-desktop` experiment (`codersdk/deployment.go:5538`) is referenced elsewhere, for example `exp_chats.go:5880`.
- Web reconnect logic is separate from the shared utility (`site/src/pages/AgentsPage/hooks/useDesktopConnection.ts:44-47`, `site/src/pages/AgentsPage/hooks/useDesktopConnection.ts:379-465`):
  - Connect timeout 30000 ms. If the VNC handshake has not completed, status becomes `error` and there is no retry.
  - Retry only when this session's handshake had completed. Delay `min(1000 * 2^attempt, 30000)` ms, at most 10 attempts, then `error`.
  - The attempt counter resets after the connection has been stable for 3000 ms.
  - A VNC security failure is terminal.

## 6. Reconnect behaviour of the web client

### 6.1 Shared backoff utility

The chat stream, the chat watch and the git watch all use `createReconnectingWebSocket` (`reconnectingWebSocket.ts:208-294`).

- Defaults: base 1000 ms, factor 2, cap 10000 ms, jitter 0.3 (`reconnectingWebSocket.ts:33-46`).
- Formula (`reconnectingWebSocket.ts:152-184`, `reconnectingWebSocket.ts:195-202`):

```
rawDelay      = baseMs * factor ^ (attempt - 1)
cappedDelay   = min(rawDelay, maxMs)
jitteredDelay = round(cappedDelay * (1 + offset)),  offset in [-jitter, +jitter]
delay         = min(jitteredDelay, maxMs)
```

- Nominal schedule with the defaults: 1 s, 2 s, 4 s, 8 s, 10 s, 10 s and so on, each within 30 percent of the nominal value and never above 10 s. INFERRED by evaluating the formula.
- `attempt` is 1-based and counts retries since the last successful `open`. The counter resets to 0 on `open` (`reconnectingWebSocket.ts:48-57`, `reconnectingWebSocket.ts:250-254`).
- There is no maximum number of attempts. The loop runs until the owner disposes it (`reconnectingWebSocket.ts:227-236`, `reconnectingWebSocket.ts:285-293`).
- Both `error` and `close` trigger a disconnect, but only the first of the two per socket is processed (`reconnectingWebSocket.ts:256-262`, `reconnectingWebSocket.ts:276-278`).
- `onDisconnect` receives `ReconnectSchedule { attempt, delayMs, retryingAt }`, where `retryingAt` is an ISO timestamp of the scheduled retry (`reconnectingWebSocket.ts:53-57`, `reconnectingWebSocket.ts:179-183`).
- The utility does not look at HTTP status codes or close codes. A handshake rejected with 400, 401, 403, 404, 429, 500 or 503 is retried on the same schedule. INFERRED from `reconnectingWebSocket.ts:238-279`, which only listens for `open`, `error` and `close`.

### 6.2 "Reconnecting in" (transport reconnect, chat stream only)

- Shown only when the disconnect interrupted active work: no error is currently shown, and either a live preview exists, a retry is pending, or the chat status is `running`, `requires_action` or `interrupting` (`useChatStore.ts:43-47`, `useChatStore.ts:456-464`, `chatStore.ts:71-76`). Idle chats reconnect silently.
- The store keeps the `ReconnectSchedule` as `reconnectState` (`chatStore.ts:582-592`).
- Rendering: an info alert with title "Reconnecting", message "Chat stream disconnected. Reconnecting…", the countdown text "Reconnecting in Ns" and "Attempt N" (`site/src/pages/AgentsPage/components/ChatConversation/liveStatusModel.ts:10-11`, `site/src/pages/AgentsPage/components/ChatConversation/liveStatusModel.ts:68-77`, `site/src/pages/AgentsPage/components/ChatConversation/ChatStatusCallout.tsx:124-143`).
- The countdown is `ceil((retryingAt - now) / 1000)` seconds, refreshed every 100 ms, and hidden at 0 (`site/src/pages/AgentsPage/components/ChatConversation/ChatStatusCallout.tsx:19-40`, `site/src/pages/AgentsPage/components/ChatConversation/ChatStatusCallout.tsx:47-60`).
- Cleared on the next `open` (`useChatStore.ts:442-448`, `chatStore.ts:611-627`).

### 6.3 "Retrying in" (server-side model retry)

- Driven by the server's `retry` stream event, not by the transport (`useChatStore.ts:386-394`).
- The payload is normalised to `{ attempt: max(1, attempt), error: trimmed error or "Retrying request shortly.", kind: kind or "generic", provider, retryingAt: retrying_at }` (`useChatStore.ts:35-41`).
- Rendering: an alert whose title depends on `kind`, the server's error text, the countdown text "Retrying in Ns" computed from `retrying_at`, and "Attempt N". Severity is `info` for kind `generic`, else `warning` (`site/src/pages/AgentsPage/components/ChatConversation/ChatStatusCallout.tsx:62-82`, `site/src/pages/AgentsPage/components/ChatConversation/liveStatusModel.ts:79-91`).
- Cleared by the next `message_part`, `message`, `status` or `error` event (`useChatStore.ts:270`, `useChatStore.ts:325`, `useChatStore.ts:343`, `useChatStore.ts:379`).
- Display priority when several states exist: retrying, then stream error, then reconnecting (`site/src/pages/AgentsPage/components/ChatConversation/liveStatusModel.ts:120-136`).
- The server re-sends a pending `retry` on each new connection (`exp_chats.go:3991`), so the banner comes back after a reconnect.

### 6.4 Chat watch and git watch

- Chat watch: no user-visible reconnect state. Recovery is the `open` refetch in section 3.3.
- Git watch: `isConnected` becomes false and the panel shows "Connection lost. Reconnecting…" (`site/src/pages/AgentsPage/hooks/useGitWatcher.ts:170-174`, `site/src/pages/AgentsPage/components/GitPanel/GitPanel.tsx:303`).

## 7. Other sockets opened by the Agents pages

- `GET /api/v2/workspaces/{workspace}/watch-ws` through `watchWorkspace` (`api.ts:63-69`), opened by `site/src/pages/AgentsPage/components/ChatConversation/useWorkspaceWatch.ts:73-75` with the shared reconnect utility. Its payload type is `ServerSentEvent` (`api.ts:65`). It is a workspace endpoint, not a chat endpoint, and is not specified here. Note that this helper does not add the `coder_session_token` query parameter (`api.ts:66-68`).
- NOT FOUND: any other chat-related WebSocket or EventSource. Searched `site/src` for `watchChat`, `watchChats`, `watchChatGit`, `watchChatDesktop` and for `/chats/` in `api.ts:52-132`.

## 8. Notes for a native client

Only facts derived from the server and client code that was read.

1. Cookies are optional. coderd accepts the token from the `Coder-Session-Token` header, from `Authorization: Bearer`, or from the `coder_session_token` query parameter, on every route including the WebSocket handshakes (`coderd/httpmw/apikey.go:1027-1058`, `chat_routes.go:25`). The Go SDK sends the `Coder-Session-Token` header on WebSocket dials (`codersdk/credentials.go:44-55`).
2. Prefer a header over the query parameter for the chat stream. When the chat worker runs on another coderd replica, the stream handler relays `message_part` events from that replica's `/stream/parts` endpoint (`ARCHITECTURE.md:1664-1675`). The handler passes the request headers to the subscription (`exp_chats.go:4046`), and the relay dialer in the enterprise package authenticates to the peer with a token it extracts from those headers only: the `Cookie` header, then `Coder-Session-Token`, then `Authorization: Bearer` (`enterprise/coderd/x/chatd/chatd.go:80-82`, `enterprise/coderd/x/chatd/chatd.go:127-147`). A token sent only as a query parameter is not forwarded. INFERRED consequence: with query-only authentication, live `message_part` events can be missing when the worker runs on another replica, while durable `message` events still arrive.
3. OAuth2 access tokens issued by Coder's OAuth2 provider are accepted on WebSocket routes only when sent in a header. The same token in `coder_session_token` or `access_token` in the query string is rejected with 401 "OAuth2 access token in the URL query string was ignored." (`coderd/httpmw/apikey.go:613-638`). The audience check also applies (`coderd/httpmw/apikey.go:735-748`). So the web client's query-parameter technique (`api.ts:77-80`, `api.ts:4427-4430`) cannot be copied for OAuth2 tokens.
4. Do not send both a cookie and a different `Coder-Session-Token` header. The cookie wins token extraction (`coderd/httpmw/apikey.go:1031-1034`), and non-GET requests then fail the CSRF check with a plain-text 400 (`coderd/httpmw/csrf.go:23-38`). With no session cookie at all, CSRF is skipped and no `X-CSRF-TOKEN` header is needed (`coderd/httpmw/csrf.go:76-81`). Disable automatic cookie storage for the API session, or never let a `coder_session_token` cookie be stored.
5. Origin check. The chat handlers call `websocket.Accept` with no origin options (`exp_chats.go:4056`, `exp_chats.go:352`, `exp_chats.go:2434-2436`, `exp_chats.go:2591-2593`). INFERRED from the documented behaviour of `github.com/coder/websocket` (`go.mod:201`): a handshake that carries an `Origin` header whose host differs from the request `Host` is rejected with 403, and a handshake without an `Origin` header is accepted. NOT FOUND: the check itself, because the library source is not in the repository and no `OriginPatterns` or `InsecureSkipVerify` setting exists for these handlers (searched `coderd/*.go`, `coderd/httpapi`, `coderd/httpmw`, `coderd/x/chatd`). A native client should send no `Origin` header, or one equal to the deployment host.
6. CORS does not gate native requests. The CORS middleware only sets response headers for browsers (`coderd/httpmw/cors.go:32-107`).
7. The client must answer WebSocket ping frames within 15 seconds, or coderd closes the socket with `StatusGoingAway` (`coderd/httpapi/websocket.go:16`, `coderd/httpapi/websocket.go:80-107`). No application-level heartbeat exists to detect a dead server, so a native client needs its own read-idle detection if it wants one. INFERRED from the absence of any ping event in `codersdk/chats.go:2147-2157` and `codersdk/chats.go:2369-2395`.
8. Never send data frames on the chat stream or the chat watch. The server closes the connection if the client sends a message (`exp_chats.go:3946`, `exp_chats.go:288`).
9. Frame sizes. The Go SDK raises its read limit to 4 MiB for both the chat stream and the chat watch (`codersdk/chats.go:3097`, `codersdk/chats.go:3169`). A stream frame can hold up to 256 events (`exp_chats.go:78`), and events embed full messages and tool results. A native client should configure a maximum message size of at least 4 MiB. INFERRED from the SDK's own setting.
10. A native client can read the HTTP status of a failed handshake, which the browser cannot. Useful cases: 401 (signed out, stop and re-authenticate), 404 (chat gone or not readable), 400 on `/stream` with "Invalid snapshot_version parameter." (reload the newest messages page and reopen, as the error detail says, `exp_chats.go:4034-4042`), 503 (chat daemon not running, `exp_chats.go:249-258`), 429 (rate limited, `coderd/httpmw/ratelimit.go:91-95`). The web client retries all of them blindly (section 6.1).
11. Opening the chat stream has a side effect: for the chat owner it marks the chat read on connect and again on disconnect (`exp_chats.go:4075-4081`). A background prefetch that opens the stream will clear the unread badge.
12. The chat watch only carries events for the authenticated user's own channel and has no replay (`exp_chats.go:312`, section 3). After the app returns from the background, refetch lists and the open chat as the web does on `open` (`AgentsPageLayout.tsx:465-477`).
13. The MCP OAuth2 connect flow needs a cookie-capable web view. `GET .../oauth2/connect` stores the OAuth2 state and the PKCE verifier in HttpOnly cookies scoped to the callback path, and the callback requires both those cookies and an authenticated session (`coderd/mcp.go:1234-1266`, `coderd/mcp.go:1369-1396`, `coderd/coderd.go:1421`). The callback page signals completion with `window.opener.postMessage`, and falls back to the text "Authentication successful. You may close this window." when there is no opener (`coderd/mcp.go:1512-1519`). A native client cannot receive the `postMessage`. It can detect completion by re-reading the MCP server config. INFERRED from `site/src/pages/AgentsPage/AgentSettingsPage/AgentSettingsMCPConnectionsPage/AgentSettingsMCPConnectionsPage.tsx:68-75`, which refreshes server state after the message.
14. Chat file URLs (`/api/v2/chats/files/{file}`) are used by the web as plain URLs that rely on the cookie (`site/src/pages/AgentsPage/utils/chatAttachments.ts:14-28`). A native client must attach the auth header when loading them. The server also offers a signed, unauthenticated download URL through `POST /api/v2/chats/files/{file}/download-url`, which the web does not use (`chat_routes.go:18-23`, `chat_routes.go:43`).
15. Timestamps that drive countdowns are absolute server times: `retry.retrying_at` (`codersdk/chats.go:2279-2280`). The web computes the remaining time against the local clock (`site/src/pages/AgentsPage/components/ChatConversation/ChatStatusCallout.tsx:22-31`), so device clock skew changes the displayed countdown. `retry.delay_ms` is also sent and does not depend on the local clock (`codersdk/chats.go:2269-2270`).
16. `action_required` and `POST /api/v2/chats/{chat}/tool-results` exist for client-executed dynamic tools, but the web client neither handles the stream event nor calls the endpoint (`useChatStore.ts:395-396`, `chat_routes.go:91`). A client that mirrors the web has nothing to do for them. The web client never sends `unsafe_dynamic_tools` on create (`site/src/pages/AgentsPage/AgentCreatePage/AgentCreatePage.tsx:308-322`).
