# 07. Behaviour of the open conversation page

Source commit: `5f61a045ab6c50b93603b520fea62f2911ac232a` of `coder/coder`.

This document describes what the web frontend does on the route `/agents/:agentId` (the open conversation). It is a behavioural spec for a native iOS client. The raw endpoint and stream wire contract, and the chat list, projects and settings, are documented elsewhere. Endpoints are referenced here as `METHOD /path` only.

## Conventions

- `AP/` is short for `site/src/pages/AgentsPage/`. All other paths are relative to the repository root.
- Citations are `path:line` or `path:start-end`.
- Strings in "double quotes" are user-facing copy quoted exactly from the source. Several of them contain the single ellipsis character `…` (U+2026) and some contain three ASCII dots `...`. They are reproduced as written.
- `INFERRED:` marks a conclusion that was reasoned from code rather than read directly.
- `NOT FOUND:` marks something that was looked for and is not in the source.
- "The store" is the per-chat in-memory store created by `createChatStore` (`AP/components/ChatConversation/chatStore.ts:217`).
- The web UI calls a chat an "agent" in most copy (for example "Archive agent"). The route parameter `agentId` is the chat ID (`AP/AgentChatPage/AgentChatPage.tsx:133`, `AP/AgentChatPage/AgentChatPage.tsx:400-401`).

---

## 1. Page load sequence

### 1.1 Mount and keying

- The page is remounted from scratch whenever the chat ID in the route changes. The component is keyed on `agentId`, so drafts, editing state, queries and scroller state all reset (`AP/AgentChatPage/AgentChatPage.tsx:921-938`).
- The scroller provider is created with `autoScroll` on and `defaultScrollPosition="end"`, so a chat opens at the bottom (`AP/AgentChatPage/AgentChatPage.tsx:930-934`).
- The document title is `pageTitle(chatTitle, "Agents")` when the chat has a title and `pageTitle("Agents")` otherwise (`AP/AgentChatPage/AgentChatPage.tsx:810-812`).

### 1.2 Requests fired when a chat opens

All of these are React Query queries declared in one render, so the ones that do not depend on other data start in parallel. Dependencies are noted.

| Order | Request | When it fires | Citation |
|---|---|---|---|
| 1 | `GET /api/v2/chats/{chat}` | Immediately. | `AP/AgentChatPage/AgentChatPage.tsx:158-181`, `site/src/api/api.ts:3458-3467` |
| 1 | `GET /api/v2/chats/{chat}/messages?limit=50` (newest page) | Immediately, in parallel with the chat record. | `AP/components/ChatConversation/useChatStore.ts:80-91`, `site/src/api/queries/chats.ts:1464`, `site/src/api/queries/chats.ts:1472-1481`, `site/src/api/queries/chats.ts:1528-1529` |
| 1 | `GET /api/v2/users/me/preferences` | Immediately. The transcript waits for it (see 1.3). | `AP/AgentChatPage/AgentChatPage.tsx:198-200`, `site/src/api/api.ts:1643-1645` |
| 1 | `GET /api/v2/chats/config/user-debug-logging` | Immediately. | `AP/AgentChatPage/AgentChatPage.tsx:197`, `site/src/api/api.ts:3848-3852` |
| 1 | `GET /api/experimental/users/{user}/skills` (personal skills, 60 s stale time) | Immediately. | `AP/AgentChatPage/AgentChatPage.tsx:308-311`, `site/src/api/api.ts:359-360` |
| 2 | `GET /api/v2/organizations/{org}/chats/models` | After the chat record supplies `organization_id`. 30 s stale time. | `AP/AgentChatPage/AgentChatPage.tsx:182`, `AP/AgentChatPage/AgentChatPage.tsx:191`, `site/src/api/queries/chats.ts:2916-2924`, `site/src/api/api.ts:353-354` |
| 2 | `GET /api/v2/organizations/{org}/mcp-servers` | After `organization_id` is known. | `AP/AgentChatPage/AgentChatPage.tsx:201-204`, `site/src/api/api.ts:386-387` |
| 2 | `GET /api/experimental/organizations/{org}/skills` and the member's organization skill preferences | After `organization_id` is known. | `AP/AgentChatPage/AgentChatPage.tsx:312-321`, `site/src/api/api.ts:363-364`, `site/src/api/api.ts:375` |
| 2 | `GET /api/experimental/organizations/{org}/chats/projects/{project}/skills` and the project record | Only when the chat has a `project_id`. | `AP/AgentChatPage/AgentChatPage.tsx:322-332`, `site/src/api/api.ts:376-377` |
| 2 | `GET /api/v2/workspaces/{workspace}` | Only when the chat record has a `workspace_id`. | `AP/AgentChatPage/AgentChatPage.tsx:183-188`, `site/src/api/queries/workspaces.ts:50-55` |
| 2 | Provider configs (admin only) | Only when the user has `editDeploymentConfig`. Used for the setup notice counts. | `AP/AgentChatPage/AgentChatPage.tsx:193-196` |
| 3 | WebSocket `GET /api/v2/chats/{chat}/stream?snapshot_version=N` | After the newest messages page has loaded (and only if AI Gateway is not disabled). `N` is the `snapshot_version` of that page. | `AP/components/ChatConversation/useChatStore.ts:152-154`, `AP/components/ChatConversation/useChatStore.ts:433-441`, `site/src/api/api.ts:71-86`, `AP/components/ChatConversation/chatStore.ts:346-348` |
| 3 | WebSocket `GET /api/v2/workspaces/{workspace}/watch-ws` | When the chat has a workspace. Keeps workspace and agent status live. | `AP/components/ChatConversation/useWorkspaceWatch.ts:69-81`, `site/src/api/api.ts:63-69` |
| 3 | WebSocket `GET /api/v2/chats/{chat}/stream/git` | Only while the bound workspace agent status is `connected`. Runs whether or not the right panel is open. | `AP/AgentChatPage/AgentChatPage.tsx:415-421`, `AP/hooks/useGitWatcher.ts:82-89`, `site/src/api/api.ts:100-102` |

Once the loaded view mounts, the composer adds:

- `GET /api/v2/workspaces?q=owner:me&limit=0` for the "Attach workspace" picker (`AP/components/ChatPageContent.tsx:423`).
- The user's compaction thresholds and the organization's model overrides, for the context indicator (`AP/components/ChatPageContent.tsx:429-441`).
- `GET /api/v2/chats/{chat}/prompts?limit=500` for the prompt history cycle, 30 s stale time (`AP/components/ChatPageContent.tsx:447-450`, `site/src/api/queries/chats.ts:1536-1549`, `site/src/api/api.ts:3505-3512`).
- An authorization check for `chat` `update`, only while there are queued messages (`AP/components/ChatPageContent.tsx:398-416`).

The top bar adds a fetch of the parent chat when the chat is a sub-agent (`AP/components/ChatTopBar.tsx:126-130`) and an authorization check for `chat` `share` when the chat is a root chat (`AP/components/ChatTopBar.tsx:133-149`).

The layout around the page (documented with the chat list) also holds the `GET /api/v2/chats/watch` WebSocket. When that socket opens or reopens it invalidates the open chat's record and its diff contents so events missed while disconnected are recovered by a refetch (`AP/AgentsPageLayout.tsx:465-477`).

### 1.3 What renders while loading

- The loading view shows while any of these is true: the chat record query is loading, the newest messages page is pending, or the preferences query is loading (as long as neither load has failed) (`AP/AgentChatPage/AgentChatPage.tsx:803-815`). The preferences wait exists because the timeline folds steps by preference, and painting unfolded rows first and then collapsing them is avoided (`AP/AgentChatPage/AgentChatPage.tsx:198-200`).
- The loading view renders the top bar with no chat, a conversation skeleton, the real composer, and (if the right panel preference is open) a right panel skeleton (`AP/AgentChatPage/AgentChatPageView.tsx:944-1052`).
- The composer in the loading view is real and editable so a restored draft is visible and typing is kept, but its send handler is a no-op and it is disabled while preferences load (`AP/AgentChatPage/AgentChatPageView.tsx:1019-1037`, `AP/AgentChatPage/AgentChatPage.tsx:822-824`). Text typed there is carried into the loaded composer (`AP/hooks/useConversationEditingState.ts:546-559`).

### 1.4 Polling of the chat record

- While the chat record's `status` is `running` and the chat is not archived, the chat record is refetched every 5 s (`site/src/api/queries/chats.ts:1444-1447`, `AP/AgentChatPage/AgentChatPage.tsx:165-169`). The `queued_for_capacity` flag depends on this poll (`AP/AgentChatPage/AgentChatPage.tsx:160-164`).
- Otherwise, if the workspace agent binding is unresolved, the chat record is refetched every 30 s (`AP/AgentChatPage/AgentChatPage.tsx:114`, `AP/AgentChatPage/AgentChatPage.tsx:170-178`).
- Polling does not run in the background tab (`AP/AgentChatPage/AgentChatPage.tsx:180`).

### 1.5 Message history pagination

- Direction: backwards only. The first request returns the newest page. Older pages are requested with `before_id` set to the oldest stored message ID (`AP/components/ChatConversation/chatStore.ts:457-463`, `site/src/api/queries/chats.ts:1532-1533`).
- Page size: 50 (`site/src/api/queries/chats.ts:1464`, `site/src/api/queries/chats.ts:1477-1480`).
- Turn completion fill: if the response carries `turn_start_id` and the page's oldest message is newer than it, the client keeps requesting `after_id = turn_start_id - 1`, `before_id = oldestId`, `limit = min(200, 1000 - loaded)` until the page reaches the prompt that started the turn, `has_more` is false, an empty page comes back, a request fails, or 1000 messages are held. The first response's `has_more` is the one that is kept (`site/src/api/queries/chats.ts:1465-1522`).
- Only the newest page carries `snapshot_version` and the queue. Older pages have neither (`site/src/api/queries/chats.ts:1527-1533`).
- Trigger: there is no "load more" button. Older history loads automatically when the viewport cannot scroll any further toward the start, at least one transcript row exists, `has_more` is true, no fetch is in flight and the last fetch did not fail. The fetch is deferred one animation frame so a page that just arrived can make the transcript overflow first (`AP/components/ChatMessageScroller.tsx:36-68`). This also covers a transcript that is shorter than the viewport.
- While fetching, a floating pill at the top reads "Loading earlier messages" (`AP/components/ChatMessageScroller.tsx:70-83`).
- On failure, a button at the top reads "Retry loading earlier messages" and automatic loading stops until it is pressed (`AP/components/ChatMessageScroller.tsx:41-45`, `AP/components/ChatMessageScroller.tsx:89-101`).
- A page that arrives after a `history_reset` was applied during the request is dropped, because it can contain messages the edit deleted (`AP/components/ChatConversation/chatStore.ts:462-466`).
- Messages already held are not overwritten by an older page (`AP/components/ChatConversation/chatStore.ts:468-472`).
- The store is cached per chat for as long as the query cache keeps the entry, so reopening a chat shows it as it was left and the stream resumes from the store's snapshot version. The messages query never refetches (`AP/components/ChatConversation/useChatStore.ts:76-91`).

### 1.6 Scroll anchoring and "jump to latest"

- The scroller is a vendored headless component with four modes: `following-bottom`, `free-scrolling`, `anchored-to-message` and `settling-jump` (`site/src/vendor/message-scroller/types.ts:41-45`).
- With `autoScroll` on, new content at the bottom is followed while the viewport is already at the end (`site/src/vendor/message-scroller/types.ts:88-89`). The edge threshold is 8 px (`site/src/vendor/message-scroller/types.ts:9-11`).
- User scroll intent releases follow-bottom. The keys that count as scroll intent are ArrowDown, ArrowUp, End, Home, PageDown, PageUp and Space (`site/src/vendor/message-scroller/types.ts:28-37`).
- Prepending older history keeps the first visible row stable (`site/src/vendor/message-scroller/types.ts:105-107`). Inside a collapsed-steps block the page compensates manually by adding the height growth to `scrollTop` (`AP/components/ChatConversation/WorkingBlockDisclosure.tsx:100-139`).
- Turn anchoring: only the latest user row is a scroll anchor, and only while a live assistant row exists, the client is awaiting the first stream chunk, or that row is a pending (optimistic) row. A newly anchored row is positioned near the top with 64 px of the previous item kept visible (`AP/components/ChatConversation/ConversationTimeline.tsx:533-541`, `site/src/vendor/message-scroller/types.ts:13-15`). The effect is that sending a message scrolls the new prompt to the top of the viewport and the reply streams in below it.
- The turn that was already running when the page loaded does not anchor: rows with an ID at or below the highest message ID present at mount are excluded when the chat was `running` or `interrupting` at mount (`AP/AgentChatPage/AgentChatPageView.tsx:271-280`, `AP/components/ChatConversation/ConversationTimeline.tsx:748-759`).
- Jump to latest: a round floating button with a down arrow is centred above the composer. Its accessible name is "Scroll to bottom". It is visible only while there is overflow toward the end and fades out otherwise. Its default scroll behaviour is smooth (`AP/components/ChatMessageScroller.tsx:130-142`, `site/src/vendor/message-scroller/types.ts:132-140`). NOT FOUND: a visible "Jump to latest" label. The only label is the `aria-label` above.
- A failed send or edit scrolls the transcript to the end smoothly, because the optimistic row it showed is removed (`AP/components/ChatConversation/submitChatTurn.ts:231-247`).
- Each user bubble has "Jump to previous user message" and "Jump to next user message" buttons that scroll that prompt to the top of the viewport smoothly (`AP/components/ChatConversation/MessageActions.tsx:103-122`, `AP/components/ChatConversation/ConversationTimeline.tsx:445-447`).
- Chat column width is `max-w-3xl` unless the per-browser "full width" preference is on (`AP/hooks/useChatFullWidth.ts:4`, `AP/hooks/useChatFullWidth.ts:37`).

---

## 2. Stream state machine

### 2.1 Transport

- The chat stream is a one-way WebSocket to `/api/v2/chats/{chat}/stream` with query `snapshot_version=<n>` and, when the client holds a session token in memory, the token under the session cookie name (`site/src/api/api.ts:71-86`).
- Each WebSocket message is a JSON array of `ChatStreamEvent` objects (`site/src/api/api.ts:74`, `AP/components/ChatConversation/useChatStore.ts:241`).
- The socket is managed by a reconnect helper: base delay 1 s, factor 2, cap 10 s, symmetric jitter of 30 percent, attempt counter reset on a successful open (`site/src/utils/reconnectingWebSocket.ts:32-46`, `site/src/utils/reconnectingWebSocket.ts:152-184`, `site/src/utils/reconnectingWebSocket.ts:85-88`).
- The stream is not opened when AI Gateway is disabled deployment wide (`AP/components/ChatConversation/useChatStore.ts:152-154`).
- The server marks the chat read for its owner when the stream connects and again when it disconnects (see section 9).

### 2.2 In-memory model

The store state (`AP/components/ChatConversation/chatStore.ts:124-147`):

| Field | Meaning |
|---|---|
| `messagesByID`, `orderedMessageIDs` | Durable messages, ordered by numeric ID ascending. `created_at` is shared across an insert batch, so only the ID gives append order (`AP/components/ChatConversation/chatStore.ts:13-28`). |
| `streamState` | The in-progress assistant output: `blocks`, `toolCalls`, `toolResults`, `sources`, `startedAt`, `providerToolRan` (`AP/components/ChatConversation/types.ts:147-158`). `null` when nothing is streaming. |
| `chatStatus` | The last status reported by the stream, or `null` before the first status event. |
| `clientError` | A failure of this client, such as a rejected request. |
| `turnError` | The error the last reported turn ended with. |
| `retryState` | The server's "waiting before retry" notice. |
| `reconnectState` | The client's own WebSocket reconnect schedule. |
| `queuedMessages` | The server's queue, steer lane first. |
| `subagentStatusOverrides` | Live statuses of child chats, keyed by child chat ID. |
| `hasMoreMessages` | Whether older history exists. |
| `deliveredQueuedIDs` | Queue row IDs that a stored message was delivered from. |
| `pendingEntries` | Optimistic actions that have not been confirmed by the stream yet. |
| `view` | The derived messages, queue and stream state that the UI actually renders, with pending actions applied (`AP/components/ChatConversation/chatStore.ts:801-834`). |

Outside the rendered state the store also tracks `syncedSnapshotVersion` (the highest version seen from the newest page or from events) and `historyResetVersion` (`AP/components/ChatConversation/chatStore.ts:219-223`).

The effective chat status used by the UI is the stream's status if one has arrived, otherwise the chat record's status (`AP/AgentChatPage/AgentChatPage.tsx:406-407`, `AP/components/ChatPageContent.tsx:162-163`).

### 2.3 Event handling

All events in one WebSocket message are applied inside one batch, so subscribers are notified once per message (`AP/components/ChatConversation/useChatStore.ts:257-259`).

Pre-checks, in order, for each event:

1. A WebSocket message that fails to parse sets a client error with the text "Failed to parse a chat stream update. Reconnecting.", discards buffered parts and closes the socket so the helper reconnects with the last applied version (`AP/components/ChatConversation/useChatStore.ts:228-239`).
2. `message_part` events whose `chat_id` is set and differs from the open chat are ignored (`AP/components/ChatConversation/useChatStore.ts:261-264`).
3. Any other event whose `chat_id` differs from the open chat is ignored, except a `status` event, which is recorded as a sub-agent status override for that child chat ID (`AP/components/ChatConversation/useChatStore.ts:276-282`).
4. For events of the open chat, `snapshot_version` (0 when absent) advances `syncedSnapshotVersion` to the maximum seen (`AP/components/ChatConversation/useChatStore.ts:284-286`, `AP/components/ChatConversation/chatStore.ts:497-499`).

Per event type:

| Event `type` | Client behaviour | Citation |
|---|---|---|
| `message_part` | If a completed turn status was the last status seen, the part is dropped (late leftovers). Otherwise the retry notice is cleared and the part is pushed to a buffer. The buffer is flushed to the stream state on a zero-delay timer, which coalesces parts from several WebSocket messages into one render. | `AP/components/ChatConversation/useChatStore.ts:160-189`, `AP/components/ChatConversation/useChatStore.ts:261-274` |
| `message` | Buffered parts are flushed first. The retry notice is cleared. The message is collected, and consecutive `message` events are upserted together. If the message role is `assistant`, the stream state is cleared at the end of the batch (see 2.5). | `AP/components/ChatConversation/useChatStore.ts:312-331`, `AP/components/ChatConversation/useChatStore.ts:405-430` |
| `queue_update` | Replaces `queuedMessages` with `queued_messages` (empty array when absent). Also ends pending queue actions whose result the new queue shows. | `AP/components/ChatConversation/useChatStore.ts:332-334`, `AP/components/ChatConversation/chatStore.ts:431-440` |
| `status` | Records whether the status is a completed-turn status (`waiting` or `paused`). Clears the retry notice. Sets `chatStatus` and clears `turnError` unless the status is `error`. If the turn completed, buffered parts are discarded. If the status is not `error`, the page-level persisted error reason for this chat is cleared, and if the previous status was `error` the client error is cleared too. The sidebar list entry's status is patched. | `AP/components/ChatConversation/useChatStore.ts:335-365`, `AP/components/ChatConversation/chatStore.ts:480-488`, `AP/components/ChatConversation/chatStore.ts:82-84` |
| `error` | Normalizes the payload (fallback `{kind: "generic", message: "Chat processing failed."}`). Discards buffered parts, sets `chatStatus` to `error`, sets `turnError`, clears the stream state and the retry notice, stores the reason at page level, and patches the sidebar status to `error`. Parts stay ungated afterwards because the next turn can send a part before its `running` status. | `AP/components/ChatConversation/useChatStore.ts:366-385` |
| `retry` | Discards buffered parts, clears the stream state and stores the normalized retry notice. | `AP/components/ChatConversation/useChatStore.ts:386-394`, `AP/components/ChatConversation/useChatStore.ts:35-41` |
| `preview_reset` | Discards buffered parts and clears the stream state. | `AP/components/ChatConversation/useChatStore.ts:306-310` |
| `history_reset` | Requires `history_reset.from_message_id`. Discards buffered parts, clears the stream state and deletes every held message whose ID is at or above `from_message_id`. A reset whose version is not above the last applied reset version is ignored. Invalidates chat search results. | `AP/components/ChatConversation/useChatStore.ts:293-304`, `AP/components/ChatConversation/chatStore.ts:442-456` |
| `action_required` | Ignored. It falls through the `default` branch. See 2.9. | `AP/components/ChatConversation/useChatStore.ts:395-396` |

Every event other than `message` first flushes any collected durable messages, so events apply after the messages that preceded them (`AP/components/ChatConversation/useChatStore.ts:288-291`).

### 2.4 Assembling streamed parts

`applyMessagePartToStreamState` folds one part into the stream state (`AP/components/ChatConversation/streamState.ts:24-293`):

- `text`: appended to the last `response` block, or starts a new one. Whitespace-only text extends a matching block but never starts one. Text never merges across a hidden provider-executed tool call, or between narration text (`narration: true`) and answer text. If the last block is a `sources` block, the text is inserted before it so citations follow the text they cite (`AP/components/ChatConversation/streamState.ts:31-43`, `AP/components/ChatConversation/blockUtils.ts:16-71`).
- `reasoning`: appended to the last `thinking` block or starts a new one. Sets `startedAt` from the part's `created_at` if not set (`AP/components/ChatConversation/streamState.ts:44-54`).
- `tool-call`: the call is keyed by `tool_call_id`. If the ID is missing, the client reuses an existing call of the same tool name that has no args yet, otherwise it mints a fallback ID. Arguments are merged with `mergeStreamPayload`: a full `args` value replaces what is held (parsed as JSON if it is a string), and an `args_delta` string is concatenated onto the raw text so far and re-parsed with a tolerant partial JSON parser, so fields are usable before the JSON is complete. `model_intent` is read from the partially parsed args. `parsed_commands`, `mcp_server_config_id`, `provider_executed` and `created_at` are retained across deltas. A `tool` block with the call ID is added once (`AP/components/ChatConversation/streamState.ts:55-108`, `AP/components/ChatConversation/streamingJson.ts:1-15`, `AP/components/ChatConversation/streamingJson.ts:390-434`).
- `tool-result`: keyed the same way. `result_reset: true` deletes the held result for that call. A final result is one where `result` is defined or `is_error` is true. `result_delta` is merged the same way as args (for `acp_wait_agent` it is merged as a transcript delta instead). `reasoning_delta` accumulates into a transient `reasoning` string that is dropped by the final result. The result is `isStreaming` until the final result arrives (`AP/components/ChatConversation/streamState.ts:109-202`).
- `file`: appended as a block when it has `data` or `file_id` (`AP/components/ChatConversation/streamState.ts:203-211`).
- `source`: requires `url`. If it carries a `tool_call_id` that matches a streamed call it is attached to that call's `foundPages` (deduplicated by URL). Otherwise consecutive sources are grouped into one `sources` block (deduplicated by URL) (`AP/components/ChatConversation/streamState.ts:212-268`).
- Provider-executed tool calls and results other than `web_search` render no card. A hidden call marks the preceding text block as "before provider tool" and a hidden result sets `providerToolRan`, which can create an empty stream state that still shows the Thinking indicator (`AP/components/ChatConversation/streamState.ts:56-63`, `AP/components/ChatConversation/streamState.ts:110-117`, `AP/components/ChatConversation/messageParsing.ts:84-91`).
- `file-reference`, `context-file`, `skill`, `hook-notice`, `workspace-file-reference` and `skill-invocation` parts are ignored in the stream. They only appear in durable messages (`AP/components/ChatConversation/streamState.ts:269-287`).

Streamed tool status: a tool with no result is `running`. With a result it is `running` while `isStreaming`, then `error` or `completed` (`AP/components/ChatConversation/streamState.ts:295-299`, `AP/components/ChatConversation/messageParsing.ts:175-183`).

Live text is revealed with a smoothing hook while streaming and rendered in full once committed (`AP/components/ChatConversation/MessageText.tsx:128-146`).

### 2.5 How the persisted message replaces streamed state

- When a batch contains a durable `message` with role `assistant`, the stream state is cleared in the same batch as the upsert, so no render ever shows both the committed message and the streamed copy (`AP/components/ChatConversation/useChatStore.ts:327-329`, `AP/components/ChatConversation/useChatStore.ts:407-430`).
- If more `message_part` events follow the durable message in the same batch, they belong to the next step and are applied immediately after the clear (`AP/components/ChatConversation/useChatStore.ts:416-429`).
- The server persists an assistant message that contains tool calls before the tools run. A tool result that streams afterwards has no live call to attach to, so it is rendered on the durable call's card instead: the durable parse receives `liveToolResults`, and live tool blocks whose call ID is already durable are removed from the live row (`AP/components/ChatConversation/messageParsing.ts:166-173`, `AP/components/ChatConversation/messageParsing.ts:196-201`, `AP/components/ChatConversation/streamState.ts:353-399`, `AP/components/ChatPageContent.tsx:179-200`).
- Durable and live output render through the same component path, so the handoff does not change layout (`AP/components/ChatConversation/AssistantOutput.tsx:34-37`).
- Durable tool calls with no result anywhere in the transcript are shown as `running` only while the chat status is `running` or `requires_action`, and only for the most recent assistant message after the last user message. In every other case a call with no result renders as `completed` (`AP/components/ChatConversation/messageParsing.ts:127-164`, `AP/components/ChatConversation/messageParsing.ts:208-212`).

### 2.6 Dedupe and resume on reconnect

- On every connect the client sends the highest `snapshot_version` it has applied. The server replays changes made at or after that version (`AP/components/ChatConversation/useChatStore.ts:434-436`).
- On socket open, transport-scoped state is dropped before any replay arrives: `reconnectState`, `streamState`, `clientError` and `retryState` are cleared and buffered parts are discarded (`AP/components/ChatConversation/useChatStore.ts:442-455`, `AP/components/ChatConversation/chatStore.ts:611-627`).
- Durable messages are deduplicated by ID: the store is a map keyed by message ID, an identical message is a no-op and a changed message replaces the held one (`AP/components/ChatConversation/chatStore.ts:360-392`).
- `history_reset` is deduplicated by version (`AP/components/ChatConversation/chatStore.ts:443-446`).
- The queue is replaced wholesale by each `queue_update`, so replays are harmless (`AP/components/ChatConversation/chatStore.ts:431-437`).
- When the page unmounts, transient state is reset (`streamState`, `chatStatus`, errors, retry and reconnect notices, sub-agent overrides) but messages and the queue stay in the cached store (`AP/components/ChatConversation/useChatStore.ts:467-474`, `AP/components/ChatConversation/chatStore.ts:641-663`).

### 2.7 Optimistic (pending) actions

Send, edit, queue delete, queue promote and queue edit are shown immediately and removed when the stream confirms them or the request fails (`AP/components/ChatConversation/chatStore.ts:86-112`, `AP/components/ChatConversation/chatStore.ts:500-541`).

- Pending rows get IDs counting down from `Number.MAX_SAFE_INTEGER`. Any ID above `MAX_SAFE_INTEGER - 2^32` is a pending row and must never be sent to the server (`AP/components/ChatConversation/chatStore.ts:225`, `AP/components/ChatConversation/chatStore.ts:672-680`).
- A pending send is shown as a user message at the end of the transcript when no turn is running and the server would deliver it next. Otherwise it is shown as a queued row in its lane (`AP/components/ChatConversation/chatStore.ts:741-778`).
- A pending history edit hides the edited message and everything after it, hides the streaming response, and shows the new content as a pending message (`AP/components/ChatConversation/chatStore.ts:806-819`).
- Pending sends end when new user content arrives (a queued row ID not seen before, or a user message with an ID above the highest seen). A pending edit ends when the edited message is gone and a later user message is stored (`AP/components/ChatConversation/chatStore.ts:284-344`).
- Send, edit and queue mutations for one chat share a mutation scope, so they run one at a time in click order (`site/src/api/queries/chats.ts:2414-2419`).
- A queue row whose message has already been stored is hidden even if the `queue_update` that removes it has not arrived yet (`AP/components/ChatConversation/chatStore.ts:862-870`).

### 2.8 Live status derivation and what is displayed

`deriveLiveStatus` returns one phase, checked in this order (`AP/components/ChatConversation/liveStatusModel.ts:107-160`):

1. `retrying` if a retry notice is held.
2. `failed` if a client error or turn error is held.
3. `reconnecting` if a reconnect schedule is held.
4. `interrupting` if the chat status is `interrupting`.
5. `starting` if awaiting the first stream chunk. That is: no stream state, the latest shown message is not an assistant message and is not a pending row, and the chat status is `running` (`AP/components/ChatConversation/chatStore.ts:908-921`).
6. `streaming` if a stream state exists and the chat status is not `error`.
7. `failed` if a persisted error exists. The persisted error is used only when the chat status is `error`, and is the page-level cached reason if present, otherwise the chat record's `last_error` (`AP/components/ChatConversation/chatError.ts:76-92`).
8. `idle` otherwise.

A live assistant row is appended to the timeline for the `streaming`, `starting`, `interrupting`, `retrying` and `reconnecting` phases, or whenever accumulated output exists (`AP/components/ChatConversation/liveStatusModel.ts:45-53`, `AP/components/ChatConversation/timelineRows.ts:19-35`).

What each chat status looks like on this page:

| Status | Display |
|---|---|
| `waiting` | Idle. No live row. Composer shows the Send button. |
| `running`, before the first chunk | A live row with a shimmering "Thinking" label and the thinking icon (`AP/components/ChatConversation/AssistantOutput.tsx:10-26`, `AP/components/ChatConversation/streamingActivity.ts:12-24`). |
| `running`, streaming | Stream blocks render. The generic "Thinking" indicator shows again only when there is no text block, no thinking block and no running tool (`AP/components/ChatConversation/streamingActivity.ts:12-24`). Composer shows Stop unless a draft is present (section 3.4). |
| `interrupting` | The live row shows a pause icon and a shimmering "Interrupting" label (`AP/components/ChatConversation/AssistantOutput.tsx:17-24`). The Stop button is disabled with tooltip "Interrupting…" (`AP/components/AgentChatInput.tsx:1441-1449`, `AP/components/ChatPageContent.tsx:892`). |
| `requires_action` | Counted as an active turn: Stop is offered and an interrupt cancels it (`AP/components/ChatConversation/chatStore.ts:66-76`). Unresolved tool calls of the latest assistant message stay `running` (`AP/components/ChatConversation/messageParsing.ts:127-128`). In collapsed-steps mode the turn is treated as parked, not working (`AP/components/ChatConversation/ConversationTimeline.tsx:476-481`). See 2.9. |
| `paused` | A turn completed and the queue head is under edit (`AP/components/ChatConversation/chatStore.ts:78-84`). The queue list shows the "Editing" and "Waiting" badges, and cancel copy changes to "Cancel edit and send unchanged" (section 3.3). |
| `error` | A red alert row at the end of the transcript (section 2.10). Stale stream output is not shown (`AP/components/ChatConversation/liveStatusModel.ts:117-118`). |

The sidebar's status icon for the chat is patched from the stream's `status` and `error` events (`AP/components/ChatConversation/useChatStore.ts:359-363`, `AP/components/ChatConversation/useChatStore.ts:381-383`).

When the chat record has `queued_for_capacity`, a warning below the transcript reads "<limit message> This agent is queued and will start automatically when capacity is available. <action>". The limit message is one of "Your team has reached the Community license limit for active agents.", "Your team has reached your license’s limit for active agents." or "Your team has reached the {N}-hour Agent Hours hard limit." (`AP/AgentChatPage/AgentChatPageView.tsx:699-703`, `AP/components/ChatConversation/QueuedForCapacityCallout.tsx:26-34`, `AP/components/ChatConversation/QueuedForCapacityCallout.tsx:71-77`).

### 2.9 `requires_action` on the web client

- NOT FOUND: any web UI that executes a dynamic tool or submits tool results. `POST /api/v2/chats/{chat}/tool-results` is not called anywhere under `AP/`, `site/src/api/api.ts` or `site/src/api/queries/chats.ts` (searched for `tool-results`, `submitToolResults`, `action_required`).
- The `action_required` stream event is ignored by the store (`AP/components/ChatConversation/useChatStore.ts:395-396`). It is only used as a trigger to invalidate chat search and by-workspace caches from the chat list watch stream (`site/src/api/queries/chats.ts:1053-1054`, `site/src/api/queries/chats.ts:1070-1074`).
- Per the server architecture document, `requires_action` is used only by the "dynamic tools" feature. It clears when tool results are submitted (`CompleteRequiresAction`, lands in `running`), when the 5 minute deadline passes (`CancelRequiresAction`), or when the user interrupts (`coderd/x/chatd/ARCHITECTURE.md:90-92`, `coderd/x/chatd/ARCHITECTURE.md:150`, `coderd/x/chatd/ARCHITECTURE.md:159`, `coderd/x/chatd/ARCHITECTURE.md:166`, `coderd/x/chatd/ARCHITECTURE.md:777-785`).
- `ask_user_question` does not use `requires_action`. See section 5.6.

### 2.10 Retry, reconnect and failure callouts

Retry callout (server is waiting before retrying a failed generation attempt):

- Shown inside the live assistant row while a `retry` notice is held (`AP/components/ChatConversation/AssistantOutput.tsx:43-46`, `AP/components/ChatConversation/AssistantOutput.tsx:61`).
- It is cleared by the next `message_part`, `message` or `status` event, and by a socket reopen (`AP/components/ChatConversation/useChatStore.ts:270`, `AP/components/ChatConversation/useChatStore.ts:325`, `AP/components/ChatConversation/useChatStore.ts:343`, `AP/components/ChatConversation/chatStore.ts:611-627`).
- Title by error kind: `overloaded` "Service overloaded", `rate_limit` "Rate limited", `timeout` "Request timed out", `stream_silence_timeout` "Response stalled", `auth` "Authentication failed", `config` "Configuration error", `usage_limit` "Usage limit reached", `missing_key` "Chat interrupted", `provider_disabled` "Provider disabled", `content_filter` "Response blocked", `hook_dispatch_failed` "Lifecycle hook failed", `hook_denied` "Blocked by policy", anything else "Retrying request" (`AP/components/ChatConversation/chatStatusHelpers.ts:26-58`).
- Body: the retry's `error` text, or "Retrying request shortly." when it is blank (`AP/components/ChatConversation/useChatStore.ts:35-41`).
- Metadata line: "Retrying in {s}s" (a live countdown to `retrying_at`, hidden when the deadline is missing or passed, recomputed every 100 ms) and "Attempt {n}" (`AP/components/ChatConversation/ChatStatusCallout.tsx:13-60`, `AP/components/ChatConversation/ChatStatusCallout.tsx:70-82`).
- Severity is info for kind `generic`, warning otherwise (`AP/components/ChatConversation/ChatStatusCallout.tsx:64-69`).
- For kind `overloaded` with provider `anthropic`, a "Status" link to `https://status.anthropic.com` is appended (`AP/components/ChatConversation/chatStatusHelpers.ts:3-5`, `AP/components/ChatConversation/chatStatusHelpers.ts:60-69`, `AP/components/ChatConversation/ChatStatusCallout.tsx:100-107`).

Reconnect callout (the client's own WebSocket dropped):

- Recorded on disconnect only when there is no shown error and the disconnect interrupted active work: a stream state exists, a retry notice exists, or the chat status is `running`, `requires_action` or `interrupting`. Idle reconnects are silent (`AP/components/ChatConversation/useChatStore.ts:43-47`, `AP/components/ChatConversation/useChatStore.ts:456-464`).
- Title "Reconnecting", body "Chat stream disconnected. Reconnecting…", metadata "Reconnecting in {s}s" and "Attempt {n}" (`AP/components/ChatConversation/liveStatusModel.ts:10-11`, `AP/components/ChatConversation/ChatStatusCallout.tsx:124-144`).
- Cleared when the socket reopens (`AP/components/ChatConversation/chatStore.ts:611-627`).

Failure row:

- Rendered as its own transcript row at the end, so a long error scrolls with the conversation (`AP/components/ChatConversation/LiveStreamTail.tsx:27-42`).
- Title from the same kind table, with "Request failed" as the default (`AP/components/ChatConversation/chatStatusHelpers.ts:55-57`).
- Body is the error message. Optional detail renders below it, in a monospace block for kind `generic`. "HTTP {status}" is shown when a status code is present (`AP/components/ChatConversation/ChatStatusCallout.tsx:83-85`, `AP/components/ChatConversation/ChatStatusCallout.tsx:108-118`).
- A request rejected by the API (send, edit, promote) produces a client error with message from the API error or "An unexpected error occurred.", with kind `hook_denied` or `hook_dispatch_failed` when the response says so, otherwise `generic` (`AP/AgentChatPage/AgentChatPage.tsx:530-553`).

---

## 3. Composer

The composer is `AgentChatInput` (`AP/components/AgentChatInput.tsx:302`) wrapped by `ChatPageInput` (`AP/components/ChatPageContent.tsx:348`). It is not rendered for an archived chat (`AP/AgentChatPage/AgentChatPageView.tsx:706`). A viewer who is not the owner gets a read-only composer instead (section 11).

### 3.1 Placeholders

| Where | String | Citation |
|---|---|---|
| Message editor | "Type a message..." | `AP/components/AgentChatInput.tsx:304` (the conversation page passes no override: `AP/components/ChatPageContent.tsx:761-930`) |
| Workspace picker search | "Search workspaces..." | `AP/components/AgentChatInput.tsx:1516` |
| Model selector search | "Search..." | `site/src/modules/aiModels/ModelSelector.tsx:223` |
| Model selector trigger, by state | "Select model", "Loading models...", "Configure API keys", "No models available", "No models configured" | `AP/utils/modelOptions.ts:340-358` |
| Inline diff comment | "Add a comment..." | `AP/components/DiffViewer/CommentableDiffViewer.tsx:122` |
| "Other" answer in a question card | "Describe another answer" | `AP/components/ChatElements/tools/AskUserQuestionTool.tsx:243` |

The editor's accessible name is "Chat message" (`AP/components/AgentChatInput.tsx:1103`).

### 3.2 Send rules

Preference: `agent_chat_send_shortcut` in the user preferences, values `enter` or `modifier_enter` (`site/src/api/typesGenerated.ts:1390`). The settings switch reads "Require Cmd/Ctrl+Enter to send agent messages. When enabled, Enter inserts a newline instead." with accessible name "Require Cmd/Ctrl+Enter to send messages" (`AP/components/ChatSendShortcutSettings.tsx:32-44`).

- Default is `enter`. While preferences are still loading, the client behaves as `modifier_enter` so a saved modifier preference cannot be bypassed by an early Enter (`AP/utils/agentChatSendShortcut.ts:3-5`, `AP/utils/agentChatSendShortcut.ts:20-33`).
- Plain Enter sends only when the preference is not `modifier_enter` and the primary pointer is not coarse. On a touch device Enter always inserts a newline, regardless of the preference (`AP/utils/agentChatSendShortcut.ts:7-18`, `AP/components/ChatMessageInput/ChatMessageInput.tsx:385-389`).
- Key handling in the editor (`AP/components/ChatMessageInput/ChatMessageInput.tsx:374-424`):
  - Shift+Enter always inserts a line break.
  - When Enter sends: Enter sends. Cmd/Ctrl+Enter also sends, unless the agent is busy, in which case Cmd/Ctrl+Enter is "Send after turn".
  - When Enter does not send: Enter inserts a line break, Cmd/Ctrl+Enter sends, and while the agent is busy Option/Alt+Enter (without Cmd/Ctrl) is "Send after turn".
- Send is allowed when the composer is not disabled, not read-only, no request is pending, at least one model option exists, there is sendable content (non-blank text, an uploaded attachment, or a chip) and no upload is in progress (`AP/components/AgentChatInput.tsx:777-784`).
- The text sent is the editor's plain text, trimmed (`AP/components/AgentChatInput.tsx:786`).
- On send the composer is cleared immediately and the user can keep typing while the request is in flight. If the request fails, the failed message is restored into the composer, followed by a blank line and whatever was typed since (`AP/hooks/useConversationEditingState.ts:111-124`, `AP/hooks/useConversationEditingState.ts:400-451`, `AP/hooks/useConversationEditingState.ts:453-478`).
- After a send the editor is refocused, except on mobile viewports (`AP/components/AgentChatInput.tsx:815-819`).
- If file uploads are still running when a send is attempted, a warning toast reads "Wait for file uploads to finish before sending." (`AP/components/ChatPageContent.tsx:764-771`).
- Send button: an up arrow, a spinner while sending. Its accessible name is "Send", or "Save edit" while editing a message, or "Send during turn" while the agent is busy. Tooltip on non-mobile is "{label}: Enter" or "{label}: Cmd/Ctrl+Enter", plus "Send after turn: {shortcut}" while busy (`AP/components/AgentChatInput.tsx:947`, `AP/components/AgentChatSendButton.tsx:57-72`, `AP/components/AgentChatSendButton.tsx:92-117`).

Request for a normal send: `POST /api/v2/chats/{chat}/messages` with body (`AP/components/ChatConversation/submitChatTurn.ts:355-363`, `site/src/api/typesGenerated.ts:4547-4568`):

| Field | Value |
|---|---|
| `content` | Array of input parts, see 3.7 and 3.13. |
| `model_config_id` | The selected model option ID, or omitted when none. |
| `reasoning_effort` | The effective reasoning effort, or omitted. |
| `mcp_server_ids` | The effective MCP selection (always sent, can be empty). |
| `busy_behavior` | Omitted for a plain send, `"queue"` for "Send after turn". |
| `plan_mode` | Only sent as `""` by "Implement" (section 5.7). |

### 3.3 Behaviour while the agent is busy

"Busy" for the composer means a stream state exists or the chat status is `running`, `requires_action` or `interrupting` (`AP/components/ChatPageContent.tsx:691`).

- While busy and not editing a message, the composer offers two ways to send (`AP/components/AgentChatInput.tsx:821-823`):
  - "Send during turn": the default action of the Send button and the send key. It sends with no `busy_behavior`. The server's default is `steer`, which delivers the message before the next model call (`AP/components/AgentChatInput.tsx:821`, `site/src/api/typesGenerated.ts:4555-4561`). The optimistic row is placed in the steer lane (`AP/components/ChatConversation/submitChatTurn.ts:366-369`).
  - "Send after turn": sends with `busy_behavior: "queue"`, which delivers the message after the active turn ends (`AP/components/AgentChatInput.tsx:823`).
- The two-item menu ("Send during turn", "Send after turn", each with its shortcut) opens on right-click of the Send button or on a 500 ms long press with a touch or pen pointer (cancelled by more than 10 px of movement). It is only available when a send is possible and voice input is not recording (`AP/components/AgentChatSendButton.tsx:26-27`, `AP/components/AgentChatSendButton.tsx:76`, `AP/components/AgentChatSendButton.tsx:186-243`, `AP/components/AgentChatSendButton.tsx:257-265`).

Queued message list, rendered above the composer when the queue is not empty (`AP/components/AgentChatInput.tsx:986-999`):

- Two groups in this order: "Next step" (rows with `busy_behavior: "steer"`) and "After turn" (rows with `busy_behavior: "queue"`) (`AP/components/QueuedMessagesList.tsx:136-139`, `AP/components/QueuedMessagesList.tsx:265-273`).
- The list scrolls internally at 40 percent of the small viewport height (`AP/components/QueuedMessagesList.tsx:261`).
- Each row shows the first line of the message: text parts and skill chips in order, with "…" appended when more content follows. A row with no text or chip shows "[Queued message]" (`AP/components/QueuedMessagesList.tsx:77-124`).
- A paperclip with a count shows the number of `file` and `workspace-file-reference` parts, accessible name "{n} attachment(s)" (`AP/components/QueuedMessagesList.tsx:57-59`, `AP/components/QueuedMessagesList.tsx:410-419`).
- Hook notices show as an info icon with the notice text as tooltip (`AP/components/QueuedMessagesList.tsx:420-435`).
- Rows are dimmed (40 percent opacity, 25 percent when waiting on an edit) and brighten on hover or focus. Row actions are visible for the hovered row, or for the first row when nothing is hovered (`AP/components/QueuedMessagesList.tsx:383-387`, `AP/components/QueuedMessagesList.tsx:281-283`).
- Badges: "Editing" (tooltip "Not sent until you finish editing.") on the row under edit, and "Waiting" (tooltip "Waits for the edit above to finish." or "Waits for the edit below to finish.") on rows held by it (`AP/components/QueuedMessagesList.tsx:215-239`).
- Actions, in this order (`AP/components/QueuedMessagesList.tsx:455-491`):
  - "Cancel edit" (only on the row under edit; tooltip "Cancel edit and send unchanged" when the chat is `paused`).
  - "Edit" (not on the row this composer is already editing).
  - "Send now" (only on "After turn" rows; a steer row needs no action) (`AP/components/QueuedMessagesList.tsx:191-198`).
  - "Remove from queue" (tooltip "Remove").
- A pending (optimistic) row has all its actions disabled with tooltip "Waiting for the server." (`AP/components/QueuedMessagesList.tsx:284-289`). While the chat is `paused` and another row is under edit, Edit is disabled with "Finish the current edit first." (`AP/components/QueuedMessagesList.tsx:291-295`).
- Delete and Send now are only offered to the owner who passes the `chat` `update` authorization check on a non-archived chat (`AP/components/ChatPageContent.tsx:413-416`, `AP/components/ChatPageContent.tsx:872-877`). If the authorization check fails, an error alert with a "Retry queue permissions" button is shown above the composer (`AP/components/ChatPageContent.tsx:933-954`).

Requests:

| Action | Request | Notes | Citation |
|---|---|---|---|
| Remove | `DELETE /api/v2/chats/{chat}/queue/{queuedMessage}` | A 404 is tolerated (the row was delivered or deleted already). Failure toast: "Failed to delete the queued message." | `site/src/api/queries/chats.ts:2530-2548`, `AP/AgentChatPage/AgentChatPage.tsx:572-583` |
| Send now (promote) | `POST /api/v2/chats/{chat}/queue/{queuedMessage}/promote` | Optimistically moves the row to the steer lane. Failure shows the failure row. | `site/src/api/api.ts:3621-3628`, `AP/AgentChatPage/AgentChatPage.tsx:585-596`, `AP/components/ChatConversation/chatStore.ts:785-788` |
| Begin edit | `PATCH /api/v2/chats/{chat}/queue/{queuedMessage}` with `{"editing": true}` | The row opens in the composer before the request settles. A refused begin restores the previous composer mode. Failure toast: "Failed to start editing the queued message." | `AP/AgentChatPage/AgentChatPage.tsx:606-620`, `AP/hooks/useQueuedMessageEdit.ts:73-99` |
| Save edit | `PATCH /api/v2/chats/{chat}/queue/{queuedMessage}` with `{content, model_config_id?, reasoning_effort?, editing: false}` | `model_config_id` is sent only if the user changed the model during this edit or the row's model is no longer selectable. `reasoning_effort` only if changed during this edit. Failure toast: "Failed to save the queued message." | `AP/components/ChatConversation/submitChatTurn.ts:287-322`, `AP/AgentChatPage/AgentChatPage.tsx:598-605` |
| Cancel edit | `PATCH /api/v2/chats/{chat}/queue/{queuedMessage}` with `{"editing": false}` | The composer's typed text is discarded and the compose draft from before the edit is restored. Failure toast: "Failed to cancel the edit." | `AP/AgentChatPage/AgentChatPage.tsx:663-675`, `AP/AgentChatPage/AgentChatPage.tsx:616-618` |

Any of the edit requests that returns 404 shows the toast "Queued message was already sent or removed." (`AP/AgentChatPage/AgentChatPage.tsx:116-130`).

While a queued row is being edited the composer shows the banner "Editing a queued message. It is not sent until you save or cancel." with a close button named "Cancel editing" (or "Cancel edit and send unchanged" when paused) (`AP/components/AgentChatInput.tsx:1053-1077`). Text typed in a queued edit is saved in `localStorage` under `agents.draft-input.{chatId}.queued.{rowId}` and reloaded only while the row still has the content it was typed against (`AP/hooks/useConversationEditingState.ts:152-163`, `AP/hooks/useConversationEditingState.ts:366-379`, `AP/hooks/useConversationEditingState.ts:509-527`).

The composer follows the row that the queue marks as under edit (`editing_since` set) when the viewer is the owner, so an edit begun on another device opens here too, unless the user has typed something (`AP/hooks/useQueuedMessageEdit.ts:21-38`, `AP/hooks/useQueuedMessageEdit.ts:57-60`, `AP/hooks/useConversationEditingState.ts:288-342`).

Enter on an empty composer promotes the queue head: when the composer has no text, attachment or chip, the first queued row is an "After turn" row, is not under edit and is not pending, the send key (or Send button) calls promote on it. The row shows a hint with a return-key icon and the words "to send" (`AP/components/AgentChatInput.tsx:376-381`, `AP/components/AgentChatInput.tsx:788-802`, `AP/components/QueuedMessagesList.tsx:436-447`).

### 3.4 Stop and interrupt

- Stop and Send share one slot while the agent is busy. Stop is shown when there is no draft content, no upload in progress and no voice recording, or when a history message is being edited. Otherwise Send is shown (`AP/components/AgentChatInput.tsx:948-967`).
- Stop is a filled square icon with screen reader text "Stop" and tooltip "Stop" (`AP/components/AgentChatInput.tsx:1433-1451`).
- Pressing it calls `POST /api/v2/chats/{chat}/interrupt` (`AP/AgentChatPage/AgentChatPage.tsx:555-560`, `site/src/api/api.ts:3577-3582`).
- While the interrupt request is pending or the chat status is `interrupting`, Stop is disabled and its tooltip reads "Interrupting…". A screen reader live region announces "Interrupting. Waiting for the agent to stop." (`AP/components/ChatPageContent.tsx:892`, `AP/components/AgentChatInput.tsx:1441-1457`).
- Escape inside the composer interrupts when the agent is busy and no interrupt is pending. If a message is being edited, Escape cancels the edit instead. If the prompt history cycle is active, Escape restores the saved draft instead (`AP/components/AgentChatInput.tsx:851-878`).

### 3.5 "Plan first"

- "Plan first" is a checkbox item in the plus menu (accessible name of the menu trigger: "More options"). A check mark shows when plan mode is on (`AP/components/AgentChatInput.tsx:1192`, `AP/components/AgentChatInput.tsx:1220-1233`).
- Plan mode is a persistent property of the chat (`chat.plan_mode === "plan"`), not a per-message flag (`AP/AgentChatPage/AgentChatPage.tsx:260`).
- Toggling it calls `PATCH /api/v2/chats/{chat}` with `{"plan_mode": "plan"}` to enable or `{"plan_mode": ""}` to clear. The empty string is the wire value for clear. The chat record and list caches are updated optimistically and rolled back on error with the toast "Failed to update plan mode." (`AP/AgentChatPage/AgentChatPage.tsx:520-528`, `site/src/api/queries/chats.ts:1252-1259`, `site/src/api/queries/chats.ts:1811-1861`, `AP/AgentChatPage/AgentChatPage.tsx:365-375`).
- While the toggle request is pending the whole composer is disabled (`AP/AgentChatPage/AgentChatPage.tsx:510-517`).
- When plan mode is on, a "Planning" badge appears in the composer's badge row with a remove button named "Disable plan mode" (`AP/components/ChatToolBadges.tsx:322-326`).
- A normal send does not include `plan_mode` (`AP/components/ChatConversation/submitChatTurn.ts:356-363`, `site/src/api/queries/chats.ts:1261-1264`).

### 3.6 Attachments

There are two pipelines. Files whose declared MIME type is on the attachment allowlist go to chat file storage. Any other declared type is streamed into the chat's workspace filesystem. Files with an empty type or `application/octet-stream` stay on the attachment path and the server classifies the bytes (`AP/components/AgentChatInput.tsx:606-655`, `AP/utils/chatAttachments.ts:212-242`).

Entry points:

- Picker: plus menu item "Attach file" opens a hidden multi-select file input (`AP/components/AgentChatInput.tsx:1206-1219`, `AP/components/AgentChatInput.tsx:1151-1163`). On the conversation page the input has no `accept` filter because workspace uploads are wired; the comment notes that iOS silently greys out filtered types, so every type is selectable and refusals are explained by toast (`AP/components/AgentChatInput.tsx:1147-1159`).
- Paste: files on the clipboard are routed the same way. Pasted plain text of 10 or more lines or 1000 or more characters becomes a `text/plain` attachment named `pasted-text-YYYY-MM-DD-HH-MM-SS.txt` instead of being inserted. Cmd/Ctrl+Shift+V bypasses that conversion and pastes inline. All other pasted text is inserted as plain text with formatting stripped (`AP/components/ChatMessageInput/ChatMessageInput.tsx:180-341`, `AP/components/ChatMessageInput/pasteHelpers.ts:34-63`).
- Drag and drop: dropping files on the composer routes them. The composer gets a focus ring while a file drag is over it (`AP/components/AgentChatInput.tsx:691-712`, `AP/components/AgentChatInput.tsx:1029`, `AP/components/AgentChatInput.tsx:1033-1035`).

Accepted attachment media types (`site/src/api/typesGenerated.ts:2322-2333`): `application/json`, `application/pdf`, `image/gif`, `image/jpeg`, `image/png`, `image/svg+xml`, `image/webp`, `text/csv`, `text/markdown`, `text/plain`. The picker's `accept` list (used where workspace uploads are not wired) also adds the extensions `.md`, `.markdown`, `.csv`, `.json`, `.txt` (`AP/utils/chatAttachments.ts:189-210`).

Refusals:

- A workspace-routed type when no workspace upload is possible: toast "This file type is uploaded into the chat's workspace. Attach a running workspace to the chat, then try again." If a send is pending: "Wait for the current message to finish sending, then add the file again." (`AP/components/AgentChatInput.tsx:122-125`, `AP/components/AgentChatInput.tsx:631-638`).
- Anything else that cannot be routed: toast "Unsupported file type: {names}" (`AP/components/AgentChatInput.tsx:639-643`).

Size limits and image handling:

- The upload cap is 10 MiB (`MaxChatFileSizeBytes = 10485760`) (`site/src/api/typesGenerated.ts:7199-7202`).
- A non-image file over the cap is rejected at attach time with the chip error "File too large ({size} MiB). Maximum is 10 MiB." (`AP/hooks/useChatDraftAttachments.ts:716-726`, `AP/utils/fileAttachmentLimits.ts:4-5`).
- Raster images (any `image/*` except SVG) larger than the provider budget are resized client side before upload. The budget is the cap minus 16 KiB, or for providers `anthropic` and `bedrock` the Anthropic inline image cap (5 MiB) minus 16 KiB. While resizing, the chip is in a "processing" state that blocks send (`AP/utils/imageBudget.ts:11-30`, `AP/utils/chatAttachments.ts:226-232`, `AP/hooks/useChatDraftAttachments.ts:715-737`, `site/src/api/typesGenerated.ts:1726-1730`).
- If the resized image is still over the cap the too-large error is shown. If it is still over the provider budget the error reads "Image too large for {provider} ({size} MiB). Inline images must be under {budget} MiB on this provider." (`AP/hooks/useChatDraftAttachments.ts:595-659`, `AP/utils/imageBudget.ts:36-43`).
- File names are sanitized before upload: bracketing punctuation, quotes, shell, URL and path metacharacters, whitespace and control characters become `_`, runs of `_` collapse, leading and trailing `_`, `.` and whitespace are trimmed, and an empty result becomes `file` (`AP/utils/chatAttachments.ts:249-294`, `AP/hooks/useChatDraftAttachments.ts:694-699`).

Upload endpoints:

- Chat attachment: `POST /api/v2/chats/files?organization={organizationId}` with the raw file as the request body, `Content-Type` set to the file's type (or `application/octet-stream`) and `Content-Disposition: attachment; filename="file"; filename*=UTF-8''{percent-encoded name}`. The response carries the file ID. Upload starts as soon as the file is attached, not at send time (`site/src/api/api.ts:399-407`, `site/src/api/api.ts:3259-3271`, `AP/hooks/useChatDraftAttachments.ts:256-261`, `AP/hooks/useChatDraftAttachments.ts:740-748`).
- Workspace file: `POST /api/v2/chats/{chat}/workspace-files` with the same body and headers. The response carries `path`, `name`, `size`, `media_type` and `workspace_id`. Available only when the chat has a workspace with a connected agent (`site/src/api/api.ts:3243-3257`, `AP/components/ChatPageContent.tsx:693-707`).

How attachments are referenced in the send request (`AP/utils/chatInputContent.ts:52-109`):

- Each uploaded chat attachment is one part `{"type": "file", "file_id": "<id>"}`, appended after the text and chip parts.
- Each uploaded workspace file is one part `{"type": "workspace-file-reference", "workspace_file_path", "workspace_file_name", "workspace_file_size", "workspace_file_media_type", "workspace_file_workspace_id"}`, appended after the file parts (`AP/utils/chatInputContent.ts:37-46`).
- Attachments whose upload failed are skipped, with a warning toast "{n} attachment(s) could not be sent (upload failed)" or "{n} workspace file(s) could not be sent (upload failed)" (`AP/components/ChatPageContent.tsx:775-816`).

Preview and removal:

- Attachment chips sit above the editor. Images show a thumbnail that opens a lightbox ("View {name}"). Text files show a text preview dialog and have a "Paste inline" action that inserts the file's text into the editor and removes the attachment. Other files show their extension in upper case, or "FILE". Each chip has a "Remove {name}" button. A failed upload shows an "Upload error" marker with the error text or "Upload failed" (`AP/components/AttachmentPreview.tsx:155-221`, `AP/components/AgentChatInput.tsx:667-675`).
- Workspace upload chips show a status line: "Waiting to upload...", "Uploading to workspace...", "In workspace", or the error text or "Upload failed". Remove tooltip: "Removes the reference. Uploaded bytes stay in the workspace.", "Cancel this upload" or "Remove this file" (`AP/components/WorkspaceUploadPreview.tsx:19-29`, `AP/components/WorkspaceUploadPreview.tsx:88-99`).
- Attachments of a send in flight are hidden from the composer until the send settles. On failure they come back for retry (`AP/components/ChatPageContent.tsx:711-716`, `AP/components/ChatPageContent.tsx:823-846`).
- Compose draft attachments persist per chat in `localStorage` under the prefix `agents.chat-draft-attachments` (`AP/utils/chatDraftAttachmentStorage.ts:32`). Uploaded workspace files of the compose draft persist under `agents.workspace-upload-draft.{chatId}.{workspaceId}` (`AP/hooks/useWorkspaceFileUploads.ts:174-176`).

### 3.7 "Attach workspace"

- Plus menu item "Attach workspace" opens a searchable list of the user's own workspaces (plus the currently linked one). On viewports below `md` it replaces the menu content with a "Back" header; on wider viewports it is a flyout (`AP/components/AgentChatInput.tsx:1234-1287`, `AP/components/AgentChatInput.tsx:283-300`, `AP/components/ChatPageContent.tsx:423-428`).
- Empty search result: "No workspaces found" (`AP/components/AgentChatInput.tsx:1518`).
- Selecting a workspace binds it. Selecting the already selected one unbinds it (`AP/components/AgentChatInput.tsx:1538-1542`).
- Workspaces in a different organization than the chat are disabled unless already selected, with tooltip "Chat and workspace must be in the same organization" (`AP/components/AgentChatInput.tsx:1521-1561`).
- Request: `PATCH /api/v2/chats/{chat}` with `{"workspace_id": "<uuid>"}`. To detach, the nil UUID `00000000-0000-0000-0000-000000000000` is sent. Optimistic with rollback and the toast "Failed to update workspace." (`site/src/api/queries/chats.ts:1863-1926`, `AP/AgentChatPage/AgentChatPage.tsx:353-363`, `AP/AgentChatPage/AgentChatPage.tsx:562-570`).
- Not available to a non-owner or on an archived chat (`AP/AgentChatPage/AgentChatPage.tsx:518`, `AP/AgentChatPage/AgentChatPage.tsx:890-892`).
- The bound workspace appears as the workspace pill in the composer's badge row (section 6.2).

### 3.8 MCP server picker

- The plus menu shows a row "MCP servers" with "{n} on" when at least one enabled server config exists. It opens a list with one switch per server. Below `md` it is an inline sub-view with "Back" (`AP/components/AgentChatInput.tsx:252-267`, `AP/components/AgentChatInput.tsx:1288-1329`).
- Rows listed: servers that are usable now, plus servers that are selected (or forced on) but need sign-in again (`AP/components/mcpMenuServers.ts:7-28`). A server "needs sign-in" when its auth type is `oauth2` and it is not connected (`AP/components/mcpMenuServers.ts:3-5`).
- A disconnected row shows a warning dot with "Not connected" instead of a switch. A `force_on` server shows a lock, a checked disabled switch and the accessible name "{name} always on". Other switch names are "Enable {name}" and "Disable {name}" (`AP/components/MCPServersMenuContent.tsx:33-82`).
- Footer: "All connected" or "{n} not connected", and a "Manage" button with accessible name "Manage MCP connections" that navigates to `/agents/settings/mcp-connections` carrying the return location and the chat's organization ID (`AP/components/MCPServersMenuContent.tsx:126-143`, `AP/components/AgentChatInput.tsx:540-550`).
- Empty list: "No servers connected yet" (`AP/components/MCPServersMenuContent.tsx:111-115`).
- A badge in the composer summarizes the active set: "{n} MCPs", "1 MCP" or "Add MCPs" (`AP/components/ChatToolBadges.tsx:230-234`).

Which servers are on by default, in priority order (`AP/AgentChatPage/AgentChatPage.tsx:262-284`):

1. The user's selection made in this page visit.
2. The chat record's `mcp_server_ids` if present, even when empty (an empty list means the user opted out).
3. The selection saved in `localStorage` under `agents.selected-mcp-server-ids.{organizationId}`, filtered to enabled servers, with all `force_on` servers merged in. Ignored until the server list has loaded (`AP/utils/mcpSelection.ts:23-91`).
4. Every enabled server whose `availability` is `force_on` or `default_on` (`AP/utils/mcpSelection.ts:3-21`).

How the choice is sent: `mcp_server_ids` on every `POST /api/v2/chats/{chat}/messages` and on every history edit `PATCH /api/v2/chats/{chat}/messages/{message}` (`AP/components/ChatConversation/submitChatTurn.ts:338`, `AP/components/ChatConversation/submitChatTurn.ts:360`). Changing a switch also saves the selection to `localStorage` (`AP/AgentChatPage/AgentChatPage.tsx:220-225`). There is no separate request to change the chat's MCP selection.

### 3.9 Model selector

- Source list: the organization model catalog from `GET /api/v2/organizations/{org}/chats/models`. An option is included when the model belongs to the chat's organization, is enabled, its provider row exists and is not disabled, the provider is in the catalog's available set, and it has a provider type and a model name (`AP/utils/modelOptions.ts:229-284`).
- Label: the model's display name, or the model name when the display name is blank (`AP/utils/modelOptions.ts:267`).
- Order: by provider label, then by display name (`AP/utils/modelOptions.ts:286-294`).
- Grouping: options are grouped under a heading per provider (keyed by provider ID). The search box filters by text (`site/src/modules/aiModels/ModelSelector.tsx:135-152`, `site/src/modules/aiModels/ModelSelector.tsx:272-306`). Empty search result: "No models found." (`site/src/modules/aiModels/ModelSelector.tsx:108`).
- Disabled states: the trigger is disabled when the composer is disabled or when there are no options (`site/src/modules/aiModels/ModelSelector.tsx:131`). While the catalog is loading a skeleton replaces the selector (`AP/components/AgentChatInput.tsx:1334-1336`). With no options the composer as a whole is disabled (`AP/AgentChatPage/AgentChatPage.tsx:512-517`).
- Initial selection, in order: the model picked in this visit if still valid, the chat's `last_model_config_id` if still valid, the organization's default model if usable, the first option (`AP/AgentChatPage/AgentChatPage.tsx:432-460`).
- Persistence of last used: on this page the selection is page state only. It is restored on the next visit from the chat record's `last_model_config_id`, which the server updates. INFERRED: the server sets `last_model_config_id` from the `model_config_id` of sent messages; the client only reads it (`AP/AgentChatPage/AgentChatPage.tsx:286`, `AP/AgentChatPage/AgentChatPage.tsx:443-449`).
- Reasoning effort: when the selected model lists `reasoning_efforts`, an "Effort" slider is pinned under the model list, with help text "Controls how much reasoning the model performs before responding. Higher effort can improve quality but is slower and costs more." The value is the one picked in this visit, else the chat's `last_reasoning_effort`, else the model default, else the last listed effort (`site/src/modules/aiModels/ModelSelector.tsx:334-393`, `AP/AgentChatPage/AgentChatPage.tsx:483-489`, `AP/utils/reasoningEffort.ts:31-50`).
- Notices shown as a warning strip under the top bar (`AP/AgentChatPage/AgentChatPage.tsx:468-478`, `AP/AgentChatPage/AgentChatPageView.tsx:627-637`):
  - "The model used by this chat is not available. A usable model is selected for new messages."
  - "The model used by this chat is not available. Add your API key in provider settings to enable models."
  - "The model used by this chat is not available. Generation is disabled because no usable model is available."
  - "No usable chat model is available. Add your API key in provider settings to enable models."
  - "No usable chat model is currently available. Generation is disabled."
- Help line under the composer when models exist but need a user API key: "Configure your API keys in settings to enable models." with "settings" linking to `/agents/settings/api-keys` (`AP/components/ModelSelectorHelp.tsx:10-37`, `AP/components/ChatPageContent.tsx:956-960`).

### 3.10 "Voice input"

- Implementation: the browser Web Speech API (`SpeechRecognition` or `webkitSpeechRecognition`). No server request is involved (`AP/hooks/useSpeechRecognition.ts:48-62`). The button is only rendered when the API exists (`AP/components/AgentChatInput.tsx:1385`).
- Configuration: `lang = navigator.language`, `continuous = true`, `interimResults = true` (`AP/hooks/useSpeechRecognition.ts:104-107`).
- Start: the microphone button, accessible name "Voice input". The editor state at that moment (including chips) is snapshotted (`AP/components/AgentChatInput.tsx:824-828`, `AP/components/AgentChatInput.tsx:1398-1400`).
- While recording, each transcript update restores the snapshot and appends the transcript (finalized text plus the current interim text), with a separating space when needed (`AP/components/AgentChatInput.tsx:466-472`, `AP/hooks/useSpeechRecognition.ts:109-125`, `AP/components/ChatMessageInput/ChatMessageInput.tsx:1246-1272`).
- While recording, the microphone button becomes an X named "Cancel voice input" and the Send button becomes a check mark named "Accept voice input" (`AP/components/AgentChatInput.tsx:1392-1407`, `AP/components/AgentChatSendButton.tsx:89-101`).
- Accept stops recognition and keeps the text. Cancel aborts recognition and restores the snapshot (`AP/components/AgentChatInput.tsx:830-849`).
- Errors show next to the button: "Mic access denied" for the `not-allowed` error, otherwise "Voice input failed" (`AP/components/AgentChatInput.tsx:1408-1417`).
- For iOS: the native equivalent is on-device speech recognition appended to the draft. Nothing needs to be sent to Coder.

### 3.11 Context usage indicator

- Position: to the left of the voice and send buttons (`AP/components/AgentChatInput.tsx:1370-1384`).
- Data source: the newest message that carries `usage`, scanning from the end. Used tokens = `input_tokens + output_tokens + cache_read_tokens + cache_creation_tokens` (reasoning tokens are not added because providers count them inside output tokens). The limit is that message's `usage.context_limit` (`AP/components/ChatConversation/chatHelpers.ts:9-47`, `AP/components/ChatConversation/chatHelpers.ts:49-91`).
- Context boundaries: if the scan meets a `chat_summarized` or `chat_cleared` tool part first, usage is unknown, except for a successful `chat_summarized` result, which yields an estimate from `estimated_context_tokens` against the selected model's context limit (or the result's `context_limit_tokens`) (`AP/components/ChatConversation/chatHelpers.ts:53-83`).
- Formula: `percentUsed = usedTokens / contextLimitTokens * 100`, shown rounded as "{n}%", or "--" when unknown. The bar is clamped to 0 to 100 (`AP/components/ContextUsageIndicator.tsx:273-278`, `AP/components/ContextUsageIndicator.tsx:291-292`, `AP/components/ContextUsageIndicator.tsx:304-306`).
- Thresholds: destructive colour at 95 percent or more. Warning colour at 90 percent of the compaction threshold percentage or more (90 percent when no threshold is known). Otherwise secondary colour (`AP/components/ContextUsageIndicator.tsx:122-136`).
- A tick mark on the bar shows where compaction triggers (`AP/components/ContextUsageIndicator.tsx:458-463`).
- Accessible name: "Context usage {n}%. {used} of {limit} tokens used." (prefix "Estimated context usage" for an estimate), with optional notes "Context error.", "Context changed.", "Some context resources failed to load." (`AP/components/ContextUsageIndicator.tsx:426-437`).
- Popover (opens on click): title "Context", the bar, the percentage (prefixed "~" for an estimate), and "({used}/{limit})" in compact form such as 12.5K or 1M (`AP/components/ContextUsageIndicator.tsx:486-520`, `AP/components/ContextUsageIndicator.tsx:104-120`).
  - No usage reported at all: "Usage not available yet" and "Context usage will appear after sending a message." (`AP/components/ContextUsageIndicator.tsx:532-544`).
  - Usage reported without token counts: "Context usage unavailable." (`AP/components/ContextUsageIndicator.tsx:523-531`).
  - Compaction line: "Compacts at {p}%", "Compacts at {p}% (organization override)", "Compacts at {p}% (organization override not loaded)" or "Compaction off (organization override not loaded)" (`AP/utils/compactionTriggers.ts:262-283`).
  - Estimate note: "Estimated usage" and "Based on the compacted summary only, excluding other prompt content and tools. Replaced by measured usage after the next response." (`AP/components/ContextUsageIndicator.tsx:548-563`).
  - Lists of pinned context: "Context files", "Skills" and "MCP servers" ("{n} of {m} connected"), with "Manage servers" (`AP/components/ContextUsageIndicator.tsx:570-634`, `AP/components/ContextUsageIndicator.tsx:221`).
  - When the pinned context drifted: "Context changed" with "The workspace context changed since this chat was pinned." and a "Refresh context" button. On an error: "Context error" with the error text (`AP/components/ContextUsageIndicator.tsx:684-710`). "Refresh context" calls `PUT /api/v2/chats/{chat}/context`, with toasts "Context refreshed." or "Failed to refresh context." (`AP/components/ChatPageContent.tsx:461-469`, `site/src/api/api.ts:3607-3612`).
- Compaction trigger: automatic compaction is decided by the server against the threshold. The client only displays the threshold, resolved from the user's per-model thresholds, the model catalog and the organization model overrides (`AP/components/ChatPageContent.tsx:429-441`). Manual compaction is the `/compact` command (section 3.13).

### 3.12 "AI spend"

- "AI spend" is not part of the composer. It is a ring indicator in the chat list sidebar footer (`AP/components/ChatsSidebar/chats/UserSidebarFooter.tsx:50`, `AP/components/UsageIndicator.tsx:51`).
- Shown only when the AI Gateway feature is visible and the user has an effective budget. Data: `GET /api/v2/users/me/ai/spend`, polled every 60 s (`AP/components/UsageIndicator.tsx:54-58`, `AP/components/UsageIndicator.tsx:77-82`, `site/src/api/queries/users.ts:164-173`, `site/src/api/api.ts:527-532`).
- Percent = `current_spend_micros / spend_limit_micros`, forced to 100 when spend is at or above the limit. Severity: warning at 85 percent, exceeded at the limit (`AP/components/UsageIndicator.tsx:83-96`, `site/src/utils/budget.ts:21-37`).
- Copy: title "AI spend", hover label "Spend {amount}", detail "{spent} of {limit} used" plus "(limit exceeded)" when exceeded, and the budget period formatted like "June 1 - July 1, 2026" in UTC (`AP/components/UsageIndicator.tsx:89-114`, `site/src/utils/budget.ts:8-19`).
- The same control can show "Workspace quota" (`AP/components/UsageIndicator.tsx:117-144`).
- Per-chat cost is shown in the Summary tab and the overview card instead (section 7.3).

### 3.13 The "/" skills menu

- Trigger: typing `/` at the start of a line or after whitespace opens a menu anchored above the composer, as wide as the composer. The text after the slash is the query (`AP/utils/skills.ts:87-99`, `AP/components/ChatMessageInput/SkillsTriggerMenu.tsx:261-280`).
- Groups, in this order (`AP/components/ChatMessageInput/SkillsTriggerMenu.tsx:187-202`, `AP/components/ChatMessageInput/SkillsTriggerMenu.tsx:288-301`):
  - "Commands": the built-in commands `/compact` ("Summarize the conversation so far to free up context window space") and `/clear` ("Clear the conversation context; the next message starts fresh"). Hidden while editing a message (`AP/utils/slashCommands.ts:14-32`, `AP/components/ChatPageContent.tsx:927-929`).
  - "Personal skills": the user's enabled skills (`AP/components/ChatMessageInput/ChatMessageInput.tsx:883-890`, `AP/components/ChatMessageInput/ChatMessageInput.tsx:955-957`).
  - "Organization skills": the organization's skills minus the member's opt-outs (`AP/components/ChatMessageInput/ChatMessageInput.tsx:892-922`).
  - "Project skills": enabled skills of the chat's project, when the chat is in a project the user can use (`AP/components/ChatMessageInput/ChatMessageInput.tsx:904-913`, `AP/components/ChatMessageInput/ChatMessageInput.tsx:970-975`).
  - "Workspace skills": skills pinned in the chat's context, from `chat.context.resources` entries of kind `skill` with status `ok` (first wins on duplicate names) (`AP/components/ChatPageContent.tsx:91-116`).
- The lists are fetched lazily while a trigger is active, with a 60 s stale time (`AP/components/ChatMessageInput/ChatMessageInput.tsx:800-826`, `AP/components/ChatMessageInput/ChatMessageInput.tsx:885-902`).
- Item layout: the trigger text in monospace, then the description on up to two lines (`AP/components/ChatMessageInput/SkillsTriggerMenu.tsx:146-155`).
- Trigger text: `/name` when the name is unique across sources, otherwise the qualified alias `/{source}/{name}` with `source` one of `personal`, `org`, `project`, `workspace`. Workspace skills are always qualified, and every trigger is qualified while any list is still unknown (`AP/utils/skillAliases.ts:23-58`, `AP/components/ChatMessageInput/ChatMessageInput.tsx:967-977`).
- Filtering: with an empty query, items sort by name. Otherwise rank 0 is a prefix match on name or trigger text, rank 1 a substring match on those, then a description match (`AP/utils/skills.ts:104-140`).
- A built-in command is hidden when any skill has the same name, and while any skill list is unknown (`AP/utils/slashCommands.ts:36-52`, `AP/components/ChatMessageInput/ChatMessageInput.tsx:984-987`).
- If every list resolves empty and no command is available, `/` is plain text and no menu opens (`AP/components/ChatMessageInput/ChatMessageInput.tsx:990-1006`).
- Status and empty rows: "Loading personal skills...", "Could not load personal skills. Close and type / again to retry." (and the same pair for organization and project), "Loading workspace skills...", "No skills match that query.", "No personal skills match that query.", and "No personal, organization, project, or workspace skills found." built from the enabled sources (`AP/components/ChatMessageInput/SkillsTriggerMenu.tsx:69-93`, `AP/components/ChatMessageInput/SkillsTriggerMenu.tsx:204-226`).
- Keyboard: ArrowUp and ArrowDown move the highlight, Enter and Tab select, Escape closes (`AP/components/ChatMessageInput/SkillsTriggerPlugin.tsx:147-237`).

How a skill is inserted and sent:

- Picking a skill replaces the typed `/query` token with a skill chip (a non-text inline node holding `source` and `name`). Picking a command replaces it with the plain text `/compact` or `/clear` (`AP/components/ChatMessageInput/ChatMessageInput.tsx:1075-1120`).
- Typing a full alias followed by whitespace also converts it to a chip (`AP/components/ChatMessageInput/ChatMessageInput.tsx:1040-1052`, `AP/components/ChatMessageInput/ChatMessageInput.tsx:770-798`).
- At most 8 skill chips per message. Exceeding it shows the toast "A message can include up to 8 skills." (`AP/components/ChatMessageInput/SkillInvocationNode.tsx:132-140`).
- At send time the editor content is serialized in document order into parts: text runs become `{"type": "text", "text": ...}` (paragraphs joined by `\n`, blank-only runs dropped) and each chip becomes `{"type": "skill-invocation", "skill_source": "<source>", "skill_name": "<name>"}` (`AP/components/ChatMessageInput/ChatMessageInput.tsx:1282-1336`, `AP/utils/chatInputContent.ts:65-91`).
- Project action skills can also be offered as buttons above the composer; pressing one inserts the project skill chip (`AP/components/AgentChatInput.tsx:979-985`).

Built-in commands are intercepted at submit, not sent as messages. They only apply to a new send whose whole content is exactly one text part equal to `/compact` or `/clear` (`AP/components/ChatConversation/submitChatTurn.ts:138-155`):

- `/compact` calls `POST /api/v2/chats/{chat}/compact`. Failure toast: "Failed to compact chat." (`AP/components/ChatConversation/submitChatTurn.ts:173-183`, `site/src/api/api.ts:3589-3594`).
- `/clear` calls `POST /api/v2/chats/{chat}/clear`. Failure toast: "Failed to clear chat." (`AP/components/ChatConversation/submitChatTurn.ts:184-190`, `site/src/api/api.ts:3596-3601`).
- If skill lists are still loading when the command is submitted, nothing is sent, the text is restored and an info toast reads "Checking whether /compact is available. Try again in a moment." (`AP/components/ChatConversation/submitChatTurn.ts:268-274`, `AP/hooks/useConversationEditingState.ts:471-476`).

### 3.14 Draft persistence per chat

- Key: `localStorage["agents.draft-input.{chatId}"]` (`AP/utils/draftStorage.ts:11`, `AP/hooks/useConversationEditingState.ts:152`).
- Value: the serialized editor state JSON, so file-reference and skill chips survive navigation. A legacy plain string is also accepted on read (`AP/utils/draftStorage.ts:1-8`, `AP/utils/draftStorage.ts:40-58`).
- Written on every content change. Removed when the content is blank and has no chips (`AP/hooks/useConversationEditingState.ts:250-271`, `AP/hooks/useConversationEditingState.ts:543`).
- Not written while a message is being edited; the pre-edit draft is held in memory and restored on cancel (`AP/hooks/useConversationEditingState.ts:529-533`, `AP/hooks/useConversationEditingState.ts:281-286`).
- During a send in flight the stored draft is "the sent message plus what was typed since", so a reload during the request loses nothing (`AP/hooks/useConversationEditingState.ts:534-541`).
- Draft attachments persist separately (section 3.6).

### 3.15 Prompt history cycle

- With an empty composer (no text, attachments or chips), ArrowUp loads the newest previous prompt of this chat. Further ArrowUp presses load older prompts, ArrowDown newer ones, and ArrowDown from the newest (or Escape) restores the draft that was there before cycling. Typing anything exits the cycle. Disabled while editing a message, in the read-only composer and while a request is pending (`AP/components/AgentChatInput.tsx:872-945`, `AP/components/AgentChatInput.tsx:724-743`).
- Source: `GET /api/v2/chats/{chat}/prompts` (`AP/components/ChatPageContent.tsx:447-450`).

### 3.16 Other composer notices

- Invisible Unicode warning under the editor: "This message contains {n} invisible Unicode character(s) that could hide content. Review carefully before sending." (`AP/components/AgentChatInput.tsx:1136-1146`).
- Setup notices stacked behind the composer when no model can be used: "AI Gateway is disabled. Enable it in your deployment config to chat with Coder Agents." and for non-admins "AI models aren't available yet. Your admin is still getting things set up." (`AP/components/AgentSetupNotice.tsx:66-72`, `AP/components/AgentSetupNotice.tsx:118-125`, `AP/components/AgentChatInput.tsx:1000-1022`).

---

## 4. Message rendering

### 4.1 Roles

Message roles are `assistant`, `system`, `tool` and `user` (`site/src/api/typesGenerated.ts:3119`).

| Role | Rendering | Citation |
|---|---|---|
| `user` | A right-aligned bubble (fits content, at most 80 percent of the width) with a border and secondary surface. While it is the message being edited it gets a warning outline. | `AP/components/ChatConversation/UserMessageContent.tsx:113-121` |
| `assistant` | Full-width, no bubble. Blocks render in order: text, thinking, tool cards, files. | `AP/components/ChatConversation/ConversationTimeline.tsx:313-343` |
| `tool` | Not rendered as its own row when it only carries tool results. The results are merged onto the tool card of the assistant message that made the call, matched by `tool_call_id` across the whole transcript. | `AP/components/ChatConversation/messageHelpers.ts:125-147`, `AP/components/ChatConversation/messageParsing.ts:429-463` |
| `system` | An info notice box (sky info icon). If the message has hook notices, each renders as a box titled "Lifecycle hook" with the notice as markdown. Otherwise the message text renders as markdown in the box. | `AP/components/ChatConversation/ConversationTimeline.tsx:85-110`, `AP/components/ChatConversation/ConversationTimeline.tsx:260-286` |

Hidden rows (`AP/components/ChatConversation/messageHelpers.ts:135-161`):

- Messages that only contain tool results (including provider-executed results).
- Messages that only contain `context-file` and `skill` parts (metadata).
- Any non-user message with nothing renderable.

Consecutive messages that only contain `read_file` calls are merged into one row (`AP/components/ChatConversation/messageHelpers.ts:222-321`).

### 4.2 Part types

Part types on the wire: `context-file`, `file`, `file-reference`, `hook-context`, `hook-notice`, `reasoning`, `skill`, `skill-invocation`, `source`, `text`, `tool-call`, `tool-result`, `workspace-file-reference` (`site/src/api/typesGenerated.ts:3087-3100`).

| Part | Rendering | Citation |
|---|---|---|
| `text` | Markdown. Adjacent text parts are concatenated into one block. In an assistant message, text marked `narration` stays separate from answer text. | `AP/components/ChatConversation/messageParsing.ts:259-267`, `AP/components/ChatConversation/blockUtils.ts:25-51` |
| `reasoning` | A collapsible "Thinking" block (section 4.3). | `AP/components/ChatConversation/messageParsing.ts:268-272` |
| `tool-call` | A tool card (section 5). A provider-executed call other than `web_search` renders nothing. | `AP/components/ChatConversation/messageParsing.ts:273-292` |
| `tool-result` | Merged into the matching tool card. `is_error` decides the error state; a truthy `error` field also counts, except on a sub-agent result whose status is `completed` or `reported`. | `AP/components/ChatConversation/messageParsing.ts:297-313`, `AP/components/ChatConversation/messageParsing.ts:34-70` |
| `file` | Attachment card or inline image (section 4.8). Skipped when it has neither `data` nor `file_id`. | `AP/components/ChatConversation/messageParsing.ts:314-319` |
| `source` | With a `tool_call_id` matching a call in the same message, it becomes one of that web search's found pages. Otherwise it becomes a citation, collected into the turn's "Sources" pill. | `AP/components/ChatConversation/messageParsing.ts:320-354` |
| `file-reference` | In a user message, an inline chip showing the file base name and line range. In an assistant block list it is a small box "{file_name}:{start}" or "{file_name}:{start}{U+2013}{end}". | `AP/components/ChatConversation/UserMessageContent.tsx:61-76`, `AP/components/ChatConversation/MessageBlocks.tsx:166-179` |
| `skill-invocation` | In a user message, an inline skill chip. | `AP/components/ChatConversation/UserMessageContent.tsx:48-59` |
| `workspace-file-reference` | In a user message, a chip with the file name, path and size, in a row below the text. | `AP/components/ChatConversation/UserMessageContent.tsx:146-157` |
| `hook-notice` | A "Lifecycle hook" notice box under the message. | `AP/components/ChatConversation/messageParsing.ts:365-370`, `AP/components/ChatConversation/ConversationTimeline.tsx:346-353` |
| `context-file`, `skill` | Not rendered in the timeline. They feed the context indicator. | `AP/components/ChatConversation/messageParsing.ts:355-364` |
| `hook-context` | NOT FOUND: no case for `hook-context` in `parseMessageContent` (`AP/components/ChatConversation/messageParsing.ts:258-383`) or in `applyMessagePartToStreamState` (`AP/components/ChatConversation/streamState.ts:30-292`). The `ChatMessagePart` union the client is typed against has no member for it (`site/src/api/typesGenerated.ts:3072-3084`). INFERRED: it never reaches the client. | `site/src/api/typesGenerated.ts:3087-3100` |

A user message's layout is: the text with inline chips, then a row of file attachments, then a row of workspace file chips (`AP/components/ChatConversation/UserMessageContent.tsx:122-158`). User text preserves single line breaks (`AP/components/ChatConversation/UserMessageContent.tsx:124-127`).

### 4.3 "Thinking" block

- Header label (`AP/components/ChatConversation/thinkingTitle.ts:8`, `AP/components/ChatConversation/thinkingTitle.ts:314-335`):
  - If the reasoning text starts with a heading: "Thinking about {heading with a lowercased first letter}", and the heading is removed from the body.
  - Otherwise a plain-text preview of the reasoning, cut to 100 graphemes with "…" appended when cut (`AP/components/ChatConversation/thinkingTitle.ts:9`, `AP/components/ChatConversation/thinkingTitle.ts:296-312`).
  - "Thinking" when there is no usable preview.
- Body: the reasoning as markdown in small secondary text (`AP/components/ChatConversation/MessageText.tsx:113-119`).
- Expanded or collapsed is governed by the user preference `thinking_display_mode` (default `auto`) (`AP/components/ChatConversation/MessageBlocks.tsx:104-105`, `AP/components/ChatConversation/MessageText.tsx:37-51`):
  - `always_expanded`: open.
  - `always_collapsed`: closed.
  - `auto`: open while that block is streaming, closed afterwards.
  - `preview`: open while streaming but limited to a 6 rem tall box that auto-scrolls to its end, closed afterwards (`AP/components/ChatConversation/MessageText.tsx:55-56`, `AP/components/ChatConversation/MessageText.tsx:79-88`, `AP/components/ChatConversation/MessageText.tsx:108-111`).
- A manual toggle overrides the mode. In `auto` and `preview` the override is reset when streaming starts or stops (`AP/components/ChatConversation/MessageText.tsx:25-35`, `AP/components/ChatConversation/MessageText.tsx:53`).
- A thinking block counts as streaming only while it is the last block of the live row (`AP/components/ChatConversation/MessageBlocks.tsx:130-135`, `AP/components/ChatConversation/MessageBlocks.tsx:157-161`).

### 4.4 Collapsible step groups

- Controlled by the user preference `collapse_assistant_steps` (settings switch named "Collapse assistant steps") (`AP/components/ChatConversation/ConversationTimeline.tsx:461`, `AP/components/CollapseAssistantStepsSettings.tsx:34`). When off, every row renders in full.
- When on, the agent's work between a prompt and its answer (thinking, tool calls, narration) is folded into a "working block" with one summary row and a chevron (`AP/components/ChatConversation/ConversationTimeline.tsx:474-489`, `AP/components/ChatConversation/workingBlockGrouping.ts:30-64`, `AP/components/ChatConversation/workingBlockGrouping.ts:582-590`).
- Summary label while live: "Working", or "Working for {elapsed}" with a fixed-width elapsed time such as "45s", "19m 05s" or "2h 07m". A block that may be missing unloaded older rows reads "Working for at least {elapsed}" (`AP/components/ChatConversation/WorkingBlockDisclosure.tsx:25-68`).
- Summary label when complete: "Worked for {duration} ({n} step(s))", "Worked for {duration}", "Completed {n} step(s)" or "Completed". A partial block adds "at least " before the duration and " or more" after the step count (`AP/components/ChatConversation/WorkingBlockDisclosure.tsx:29-32`, `AP/components/ChatConversation/WorkingBlockDisclosure.tsx:70-82`).
- The step count is distinct visible tools plus hidden provider calls, not rows (`AP/components/ChatConversation/workingBlockGrouping.ts:58-59`).
- Blocks start collapsed. Expanding one shows its rows indented behind a left border. Expansion is remembered in page state per block and survives the live-to-complete handoff (`AP/components/ChatConversation/ConversationTimeline.tsx:433-435`, `AP/components/ChatConversation/ConversationTimeline.tsx:674-728`, `AP/components/ChatConversation/WorkingBlockDisclosure.tsx:141-151`).
- While `requires_action`, the turn is treated as parked: it has not ended, but it is not "working" (`AP/components/ChatConversation/ConversationTimeline.tsx:476-481`).
- In this mode, rows that only contain agent attachments are hidden and their attachments are collected into a pill on the turn (`AP/components/ChatConversation/ConversationTimeline.tsx:745-747`, `AP/components/ChatConversation/ConversationTimeline.tsx:729-738`).

### 4.5 "Edit message"

- Available on user messages to the owner, when no request is pending and the message is not a pending row. Shown on hover or focus with accessible name "Edit message" (`AP/AgentChatPage/AgentChatPageView.tsx:592-594`, `AP/AgentChatPage/AgentChatPageView.tsx:683-685`, `AP/components/ChatConversation/ConversationTimeline.tsx:358-360`, `AP/components/ChatConversation/MessageActions.tsx:93-100`).
- Pressing it loads the message into the composer: text parts are concatenated verbatim, skill and file-reference chips are restored in place, attachments whose media type is on the allowlist and workspace file references are preloaded as already uploaded chips (`AP/components/ChatConversation/messageParsing.ts:389-427`, `AP/components/ChatPageContent.tsx:544-589`). Workspace file references are only kept when they belong to the currently bound workspace (`AP/components/ChatPageContent.tsx:628-635`).
- The compose draft that was in the composer is kept in memory and restored on cancel or after a successful save (`AP/hooks/useConversationEditingState.ts:355-363`, `AP/hooks/useConversationEditingState.ts:281-286`).
- Banner in the composer: "Editing will delete all subsequent messages and restart the conversation here." with a close button "Cancel editing". The Send button is named "Save edit" (`AP/components/AgentChatInput.tsx:1053-1077`, `AP/components/AgentChatInput.tsx:947`).
- While editing, every message after the edited one is dimmed to 40 percent opacity and made inert (`AP/components/ChatConversation/ConversationTimeline.tsx:506-520`, `AP/components/ChatConversation/ConversationTimeline.tsx:293-299`).
- Built-in slash commands are not offered while editing (`AP/components/ChatPageContent.tsx:927-929`).
- Save calls `PATCH /api/v2/chats/{chat}/messages/{message}` with `{content, model_config_id?, reasoning_effort?, mcp_server_ids}` (`AP/components/ChatConversation/submitChatTurn.ts:324-352`, `site/src/api/api.ts:3566-3576`).
  - `model_config_id` is sent only when the original message's model is no longer available (the picker's model is used) or when the original is selectable and the picker shows a different one. Otherwise it is omitted so the server keeps the original (`AP/components/ChatConversation/submitChatTurn.ts:106-136`).
  - `reasoning_effort` is sent only if the user changed it during this edit (`AP/components/ChatConversation/submitChatTurn.ts:97-104`).
- What happens to later messages: optimistically, the edited message and everything after it disappear, the streaming reply is hidden and the new content shows as a pending user message (`AP/components/ChatConversation/chatStore.ts:806-819`). The server deletes the edited message and all later ones and emits `history_reset` with `from_message_id`; the client then drops its copies and receives the replacement message and a new turn over the stream (`AP/components/ChatConversation/useChatStore.ts:293-304`, `coderd/x/chatd/ARCHITECTURE.md:1395`). A pending edit also clears pending non-queue actions, because the server clears the queue on edit (`AP/components/ChatConversation/chatStore.ts:528-530`).
- On failure the composer returns to the edit with its text, the failure row is shown and the chat record is refetched (`AP/hooks/useConversationEditingState.ts:435-448`, `AP/components/ChatConversation/submitChatTurn.ts:241-246`).

### 4.6 "Copy message"

- A copy button with accessible name "Copy message" sits under a message. It copies the concatenated markdown text of the message (`AP/components/ChatConversation/MessageActions.tsx:127-134`, `AP/components/ChatConversation/MessageActions.tsx:165-172`, `AP/components/ChatConversation/ConversationTimeline.tsx:251-254`).
- It is offered when the message has non-blank text, has no file attachments and no workspace file references, and either is a user message or ends with a text block (so the button never sits under a tool card) (`AP/components/ChatConversation/messageHelpers.ts:192-200`).
- On user messages Copy is always visible while Edit and the jump buttons show on hover or focus (`AP/components/ChatConversation/MessageActions.tsx:73`, `AP/components/ChatConversation/MessageActions.tsx:92-93`).
- Under an assistant answer the same bar also holds the turn's attachment pill ("Attachments ({n})") and the web "Sources ({n})" pill (`AP/components/ChatConversation/MessageActions.tsx:163-176`, `AP/components/ChatConversation/TurnAttachments.tsx:88`, `AP/components/ChatElements/tools/WebSearchSources.tsx:40`).

### 4.7 Markdown and code rendering

- Renderer: Streamdown with its default remark plugins. Raw HTML is not parsed: only the sanitize and harden rehype plugins run, so HTML-like text in model output renders as escaped text (`AP/components/ChatElements/Response.tsx:40-48`).
- User messages additionally keep single line breaks (`AP/components/ChatElements/Response.tsx:60-63`).
- Streaming mode enables incomplete-markdown repair; committed text uses static mode (`AP/components/ChatElements/Response.tsx:404-405`).
- Links open in a new tab with `rel="noopener noreferrer"` (`AP/components/ChatElements/Response.tsx:177-181`). `localhost` URLs in messages are rewritten to the workspace port-forward subdomain when a wildcard host and a workspace agent are known (`AP/AgentChatPage/AgentChatPage.tsx:714-725`, `site/src/utils/portForward.ts:62-90`).
- Fenced code blocks render in a syntax-highlighted file viewer with a "Copy code" button. The language comes from the `language-*` class, default `text` (`AP/components/ChatElements/Response.tsx:288-339`).
- Fenced blocks with language `mermaid` render as diagrams (`AP/components/ChatElements/Response.tsx:302`, `AP/components/ChatElements/MermaidDiagram.tsx:1`).
- Task list checkboxes render as read-only check marks (`AP/components/ChatElements/Response.tsx:221-229`).
- Tables are not height limited (`AP/components/ChatElements/Response.tsx:410-414`).
- Markdown images from external hosts are not loaded automatically. A placeholder button reads "{alt}: external image from {host}" with "Load", accessible name "Load external image from {host}". Sources with no resolvable host show "Blocked image" (`AP/components/ChatElements/MarkdownImage.tsx:9-58`).

### 4.8 File and image attachment display

- Fallback names when a file part has no name: "Attached image", "Pasted text" (for `text/plain`), "Attached file" (`AP/components/ChatConversation/AttachmentBlocks.tsx:128-133`).
- Images render inline and open a lightbox on tap. Text attachments open a text preview dialog ("View {name}" or "View text attachment"). Other files are a card with "Download file" (`AP/components/ChatConversation/AttachmentBlocks.tsx:279-280`, `AP/components/ChatConversation/AttachmentBlocks.tsx:479`, `AP/components/ChatConversation/AttachmentBlocks.tsx:613`).
- File bytes come from `GET /api/v2/chats/files/{file}` or from inline base64 `data` (`AP/utils/chatAttachments.ts:14-28`).
- Failure states: "Image expired" and "Image failed to load", "Attachment expired" and "Attachment failed to load". A 404 on the file URL means expired (`AP/components/ChatConversation/AttachmentBlocks.tsx:207-214`, `AP/utils/chatAttachments.ts:43-48`).
- On iOS in standalone (home screen) mode, downloads use the system share sheet instead of navigating, because a Quick Look navigation has no reliable way back. The native client should present a share sheet or Quick Look preview (`AP/utils/chatAttachments.ts:170-187`).
- SVG is an allowed attachment but is never drawn inline (`AP/utils/chatAttachments.ts:226-232`).

### 4.9 Timestamps

- NOT FOUND: per-message timestamps in the transcript. No `created_at` formatting exists in `AP/components/ChatConversation/*.tsx` or `AP/components/ChatElements/*.tsx` (searched for `created_at`, `relativeTime`, `formatDistance`, `dayjs`, `toLocaleTimeString`).
- Timestamps are used only for durations: tool-call `created_at` drives the live elapsed time of a running command and the working block's duration (`AP/components/ChatElements/tools/ExecuteTool.tsx:207-222`, `AP/components/ChatConversation/workingBlockGrouping.ts:532`).
- The chat's "Created:" and "Updated:" dates appear in the Summary tab (section 7.3).

### 4.10 `chat_summarized` and `chat_cleared` markers

Both arrive as tool calls and render as full-width rows through the tool registry (`AP/components/ChatElements/tools/Tool.tsx:1199-1200`).

- `chat_summarized`: label "Summarizing…" while running, then "Summarized", or "Summarized (manual)" when the source is `manual` (a `/compact`). Collapsed by default. Expanding shows the summary as markdown in a box capped at 16 rem. Error tooltip fallback: "Failed to summarize conversation" (`AP/components/ChatElements/tools/ChatSummarizedTool.tsx:19-52`, `AP/components/ChatElements/tools/Tool.tsx:662-688`).
- `chat_cleared`: a static row "Context cleared" with no expandable content. Error tooltip fallback: "Failed to clear conversation context" (`AP/components/ChatElements/tools/ChatClearedTool.tsx:5-19`).
- Both act as context boundaries for the context usage indicator (section 3.11).

### 4.11 Empty transcript

- When there are no rows and the live status is idle, centred secondary text reads "Start a conversation with your agent." (`AP/components/ChatConversation/LiveStreamTail.tsx:12-25`).

---

## 5. Tool cards

### 5.1 Shared card behaviour

- Dispatch: a tool name that is a sub-agent lifecycle name goes to the sub-agent renderer; otherwise the name is looked up in the registry; otherwise the generic renderer is used (`AP/components/ChatElements/tools/Tool.tsx:1178-1206`, `AP/components/ChatElements/tools/Tool.tsx:1250-1252`).
- Tool status is `running`, `completed` or `error` (`AP/components/ChatConversation/types.ts:38`).
- Header: an icon, a one-line label that truncates, a status slot and a chevron. The header is a toggle only when the card has content (`AP/components/ChatElements/tools/ToolCall.tsx:103-104`, `AP/components/ChatElements/tools/ToolCall.tsx:156-170`).
- Running: a spinner with accessible name "Tool call running" (`AP/components/ChatElements/tools/ToolCall.tsx:314-323`).
- Failed (status `error`, or `is_error`, once not running): a warning icon whose tooltip is the card's error message, or "Tool call failed" when none (`AP/components/ChatElements/tools/ToolCall.tsx:159`, `AP/components/ChatElements/tools/ToolCall.tsx:310-330`).
- A tool call rewritten by a lifecycle hook (`hook_rewritten`) gets a small badge above the card: "Modified by policy" (`AP/components/ChatElements/tools/ToolCall.tsx:60-83`).
- Three view states exist: `collapsed`, `preview` (content visible in a height-capped box) and `expanded`. The header toggle only switches between collapsed and expanded (`AP/components/ChatElements/tools/ToolCall.tsx:28-36`, `AP/components/ChatElements/tools/ToolCall.tsx:146-170`).
- Two user preferences set the default view of shell and diff cards: `shell_tool_display_mode` (client default `always_collapsed`) and `code_diff_display_mode` (client default `auto`). `auto` uses the tool's own default, `always_expanded` forces expanded, `always_collapsed` forces collapsed (`AP/components/ChatConversation/MessageBlocks.tsx:106-109`, `AP/components/ChatElements/tools/displayMode.ts:6-22`).
- Scrollable content boxes are capped at 16 rem (`max-h-64`) unless noted.
- An `execute` call with an empty command renders nothing. Running `wait`, `message` and `interrupt` sub-agent rows render nothing until their target `chat_id` is known (`AP/components/ChatElements/tools/toolVisibility.ts:78-128`).
- A streaming placeholder card named "Tool" (running) is shown for a tool block whose call has not resolved yet (`AP/components/ChatConversation/MessageBlocks.tsx:194-216`).

### 5.2 Registry table

"Default" is the state on first render. "Collapsed" with no content means the header is static.

| Tool name | Label while running | Label when done | Label on error | Input fields shown | Output fields shown | Default | Actions | Citation |
|---|---|---|---|---|---|---|---|---|
| `execute` | "Ran {command}" with a spinner, or "Started {command} in the background" | "Ran {command}" plus " for {duration}", or "Started {command} in the background" | "Failed to run {command}". Tooltip: the error text or "Command failed" | `command` (or a summary from `parsed_commands`) | `output`, `error` or `message`, `wall_duration_ms` or `duration_ms` | Per `shell_tool_display_mode`; in `auto`, preview when there is output, the call is running, backgrounded or killed, else collapsed | "Copy command"; signal icon with "Killed (SIGKILL)" or "Terminated (SIGTERM)" | `AP/components/ChatElements/tools/ExecuteTool.tsx:55-137`, `AP/components/ChatElements/tools/ExecuteTool.tsx:149-173` |
| `process_output` | "Checking {command}" or "Process output" | "Checked {command}" or "Process output" | "Failed {command}" when the exit code is non-zero. Tooltip: error text or "Failed to read process output" | none | `output`, `command`, `exit_code`, `running`, `error` or `message` | Per `shell_tool_display_mode`; in `auto`, preview when there is output | "Copy output"; "exit {code}" badge; signal icon | `AP/components/ChatElements/tools/ProcessOutputTool.tsx:36-156`, `AP/components/ChatElements/tools/Tool.tsx:272-305` |
| `process_signal` | "Killing process…", "Terminating process…" or "Sending signal…" | "Killed process {id}" or "Terminated process {id}" (first 8 characters of `process_id`) | "Failed to kill process {id}", "Failed to terminate process {id}" or "Failed to signal process {id}". A result with `success` false is promoted to an error | `signal`, `process_id`; full input JSON under "Input" | full result JSON under "Output" | Collapsed | none | `AP/components/ChatElements/tools/ToolLabel.tsx:12-48`, `AP/components/ChatElements/tools/Tool.tsx:1116-1126` |
| `read_file` | "Reading {basename}…" | "Read {basename}" | Same label. Tooltip and inline text: error or "Failed to read file" | `path` | `content` in a file viewer | Collapsed | none. Consecutive calls merge into "Reading {n} files…" and "Read {n} files" | `AP/components/ChatElements/tools/ReadFileTool.tsx:40-108`, `AP/components/ChatElements/tools/ReadFilesTool.tsx:35-37`, `AP/components/ChatConversation/blockUtils.ts:80-118` |
| `write_file` | "Writing {basename}…" | "Wrote {basename}" | "Failed to write {basename}". Detail text shown in the card | `path` and the file content as an all-additions diff | none on success; `error` or `message` on failure | Per `code_diff_display_mode`; `auto` is collapsed | none | `AP/components/ChatElements/tools/WriteFileTool.tsx:21-90` |
| `edit_files` | "Editing {basename}…", "Editing {n} files…" or "Editing files…" | "Edited {basename}", "Edited {n} files" or "Edited files" | "Failed to edit {subject}". Detail text shown; no diff | `files[].path`, `files[].edits` | Per-file diff from the server result when present | Per `code_diff_display_mode`; `auto` is preview | none | `AP/components/ChatElements/tools/EditFilesTool.tsx:22-99`, `AP/components/ChatElements/tools/Tool.tsx:392-423` |
| `create_workspace` | "Creating workspace…" | "Created {name}", "Created workspace" or "Workspace {name} already exists" | "Failed to create {name}" (or "workspace"); quota errors use the result `title` or "Workspace quota reached" | none | `workspace_name`, `owner_name`, `build_id`, `created`, `error` or `reason`; build log and agent startup log | Expanded while running, collapsed after | "View workspace" link | `AP/components/ChatElements/tools/CreateWorkspaceTool.tsx:35-88`, `AP/components/ChatElements/tools/Tool.tsx:200-209`, `AP/components/ChatElements/tools/Tool.tsx:427-452` |
| `start_workspace` | "Starting workspace…" | "Started {name}" or "Started workspace" | "Failed to start {name}"; quota override as above | none | `workspace_name`, `build_id`, `no_build`, `error` or `reason`; build log and agent startup log | Expanded while running | none | `AP/components/ChatElements/tools/WorkspaceLifecycleTool.tsx:27-61`, `AP/components/ChatElements/tools/Tool.tsx:1128-1153` |
| `stop_workspace` | "Stopping workspace…" | "Stopped {name}" or "Stopped workspace" | "Failed to stop {name}" | none | Same as start, build log only | Expanded while running | none | `AP/components/ChatElements/tools/WorkspaceLifecycleTool.tsx:27-61` |
| `list_templates` | "Listing templates…" | "Listed 1 template" or "Listed {n} templates" | Tooltip: error or "Failed to list templates" | none | `templates[]`, `count` | Collapsed | none | `AP/components/ChatElements/tools/ListTemplatesTool.tsx:21-46`, `AP/components/ChatElements/tools/Tool.tsx:558-578` |
| `list_agents` | "Listing agents" | "Listed {shown} of {total} agents" or "Listed 0 agents" | Tooltip: error or "Failed to list agents" | none | `agents[]`, `total` | Collapsed | none | `AP/components/ChatElements/tools/ListAgentsTool.tsx:24-38`, `AP/components/ChatElements/tools/Tool.tsx:580-606` |
| `list_subagent_models` | "Listing subagent models…" | "Listed {n} subagent model(s)" | Tooltip: error or "Failed to list subagent models" | none | `models[]` (name falls back to "Unknown model") | Collapsed | none | `AP/components/ChatElements/tools/ListSubagentModelsTool.tsx:27`, `AP/components/ChatElements/tools/ListSubagentModelsTool.tsx:114-126` |
| `read_template` | "Reading template…" | "Read template {name}" or "Read template" | Tooltip: error or "Failed to read template" | none | `template.display_name` or `template.name` | Static, no content | none | `AP/components/ChatElements/tools/ReadTemplateTool.tsx:15-31`, `AP/components/ChatElements/tools/Tool.tsx:626-645` |
| `read_skill` | "Reading skill {name}…" | "Read skill {name}" | Tooltip: error or "Failed to read skill" | `name` | `body` as markdown | Collapsed | none | `AP/components/ChatElements/tools/ReadSkillTool.tsx:13-41`, `AP/components/ChatElements/tools/Tool.tsx:319-339` |
| `read_skill_file` | "Reading {name}/{path}…" | "Read {name}/{path}" (falls back to the name, the path, or "skill file") | Tooltip: error or "Failed to read skill" | `name`, `path` | `content` as markdown | Collapsed | none | `AP/components/ChatElements/tools/Tool.tsx:341-366` |
| `find_tools` | "Searching tools: {terms}" | "Matched {n} tool(s): {names}" or "No tools matched: {terms}" | "Failed to search tools: {terms}" | `queries`, `names` | `matches[].name`, `matches[].description` | Collapsed | none. Falls back to the generic card on malformed args or result | `AP/components/ChatElements/tools/FindToolsTool.tsx:29-65`, `AP/components/ChatElements/tools/Tool.tsx:1060-1108` |
| `chat_summarized` | "Summarizing…" | "Summarized" or "Summarized (manual)" | Tooltip: error or "Failed to summarize conversation" | `source` | `summary` | Collapsed | none | `AP/components/ChatElements/tools/ChatSummarizedTool.tsx:19-52` |
| `chat_cleared` | "Context cleared" | "Context cleared" | Tooltip: error or "Failed to clear conversation context" | none | none | Static | none | `AP/components/ChatElements/tools/ChatClearedTool.tsx:5-19` |
| `ask_user_question` | "Asking for clarification..." | The question form, or "Asked: {question}" lines once answered | The error text or "Failed to ask questions" | `questions[]` | `questions[]` echoed in the result | Always open | "Back", "Next", "Submit" | `AP/components/ChatElements/tools/AskUserQuestionTool.tsx:533-695` |
| `propose_plan` | "Proposing {filename}…" | "Proposed {filename}" with the plan rendered below | Tooltip: error, "Failed to load plan" or "Failed to propose plan" | `path` (default `PLAN.md`) | `content` or `file_id` | Always open | "Copy plan", "Implement" | `AP/components/ChatElements/tools/ProposePlanTool.tsx:36-139`, `AP/components/ChatElements/tools/Tool.tsx:731-759` |
| `advisor` | "Consulting the advisor" | "Consulted the advisor" or "Advisor limit reached" | "Failed to consult the advisor" | `question` | `advice`, `type`, streamed reasoning | Expanded while running, collapsed after | none | `AP/components/ChatElements/tools/AdvisorTool.tsx:29-141` |
| `computer` | "Taking screenshot…" or "Using the computer…" | "Screenshot", "Press key", or the humanized action name | Tooltip: error, "Failed to take screenshot" or "Computer action failed" | `action` | image (`data`, `mime_type`), `text` or `output`, `attachment_name` | Expanded when there is an image | image opens a lightbox | `AP/components/ChatElements/tools/ComputerTool.tsx:30-78`, `AP/components/ChatElements/tools/Tool.tsx:806-874` |
| `web_search` (provider executed only) | "Searching for {queries}", "Searching the web", "Opening {url}", "Searching {url} for {pattern}" | "Searched for {queries}", "Searched the web", "Opened {url}", "Searched {url} for {pattern}". A call with no result: "Did not finish searching ..." | "Failed to search ..." or "Failed to open {url}". Tooltip: error or "Web search failed" | `queries` or `query`, `type`, `url`, `pattern` | found pages from tagged `source` parts; "1 page" or "{n} pages" | Collapsed | page pills link out | `AP/components/ChatElements/tools/WebSearchTool.tsx:16-152`, `AP/components/ChatElements/tools/Tool.tsx:1155-1167` |
| `acp_spawn_agent` | "Spawning {agent} {title}" | "Spawned {agent} {title}" | Error text inside the card | `prompt` | `harness_display_name`, `error` | Expanded | none | `AP/components/ChatElements/tools/ACPTool.tsx:43-48`, `AP/components/ChatElements/tools/ACPTool.tsx:77-125` |
| `acp_message_agent` | "Messaging {agent} {title}" | "Messaged {agent} {title}" | Error text inside the card | `message` | `error` | Expanded | none | `AP/components/ChatElements/tools/ACPTool.tsx:43-48`, `AP/components/ChatElements/tools/ACPTool.tsx:208-217` |
| `acp_wait_agent` | "Waiting for {agent} {title}" | "Waited for {agent} {title}" | Error text inside the card | none | `messages` transcript, or `output` or `response`, `timed_out` | Expanded | none | `AP/components/ChatElements/tools/ACPTool.tsx:128-207` |
| `acp_interrupt_agent` | "Interrupting {agent} {title}" | "Interrupted {agent} {title}" | Error text inside the card | none | `error` | Expanded | none | `AP/components/ChatElements/tools/ACPTool.tsx:43-48` |
| `spawn_agent`, `spawn_explore_agent`, `spawn_computer_use_agent`, `spawn_subagent` (legacy) | "Spawning {title}" | "Spawned {title}" plus " with {model}, {effort} thinking" | "Failed to spawn {title}" or "Timed out spawning {title}" | `prompt`, `title`, `type`, `model_config_id`, `reasoning_effort` | `chat_id`, `status`, `title` | Collapsed | "View agent" | `AP/components/ChatElements/tools/subagentDescriptor.ts:46-62`, `AP/components/ChatElements/tools/SubagentTool.tsx:26-107` |
| `wait_agent` | "Waiting for {title}" | "Waited for {title}", or "Used the computer {title}" for a computer-use agent | "Failed waiting for {title}" or "Timed out waiting for {title}" | `chat_id` | `status`, `report`, `timed_out`, `recording_file_id`, `thumbnail_file_id` | Collapsed | "View agent", "View recording" | `AP/components/ChatElements/tools/SubagentTool.tsx:36-41`, `AP/components/ChatElements/tools/SubagentTool.tsx:68-81` |
| `message_agent` | "Messaging {title}" | "Messaged {title}" | "Failed to message {title}" or "Timed out messaging {title}" | `chat_id`, `message` | `status` | Collapsed | "View agent" | `AP/components/ChatElements/tools/SubagentTool.tsx:42-47` |
| `interrupt_agent`, `close_agent` (legacy) | "Interrupting {title}" | "Interrupted {title}" | "Failed to interrupt {title}" or "Timed out interrupting {title}" | `chat_id` | `status` | Collapsed | "View agent" | `AP/components/ChatElements/tools/SubagentTool.tsx:48-53` |
| Any other name (MCP and dynamic tools, `process_list`, `attach_file`, non-provider `web_search`) | The model's `model_intent` with a capital first letter if present; else "Listing processes" for `process_list`, "Attached {name}" for `attach_file`, the humanized MCP tool name ("linear__list_issues" with slug "linear" becomes "List issues"), or the raw tool name | Same | Same. Tooltip: `error` or `message`, else "{Display name} failed" | Full args as JSON under "Input" | Result as JSON under "Output", a file viewer for file-like results, or media | Collapsed | none | `AP/components/ChatElements/tools/Tool.tsx:960-1048`, `AP/components/ChatElements/tools/ToolLabel.tsx:63-87`, `AP/components/ChatElements/tools/utils.ts:70-78`, `AP/components/ChatElements/tools/utils.ts:668-682` |

For MCP tools the generic card also shows the MCP server's icon and display name, looked up by `mcp_server_config_id` (`AP/components/ChatElements/tools/Tool.tsx:999-1002`, `AP/components/ChatElements/tools/Tool.tsx:1021-1035`).

### 5.3 `execute` and process tools

- The command label prefers a summary built from `parsed_commands`: each entry is the program name, or "program verb" for a fixed set of multi-verb tools (git, gh, kubectl, docker, podman, npm, pnpm, yarn, go, cargo, make, helm, terraform, systemctl, brew), deduplicated when adjacent and joined by ", " (`AP/components/ChatElements/tools/utils.ts:694-732`, `AP/components/ChatElements/tools/ExecuteTool.tsx:157-161`).
- Duration comes from `wall_duration_ms` or `duration_ms` and is formatted as "{n}ms", "{n}s", "{n}m" or "{n}h" with one decimal. It is omitted for a backgrounded command (`AP/components/ChatElements/tools/toolVisibility.ts:45-48`, `AP/components/ChatElements/tools/utils.ts:82-104`, `AP/components/ChatElements/tools/ExecuteTool.tsx:64`).
- Backgrounded means the result has `backgrounded: true`, or (for older transcripts) the result has a `background_process_id` and the args asked for `run_in_background` or the command ends in a single `&` (`AP/components/ChatElements/tools/toolVisibility.ts:49-67`).
- Body: a terminal-styled box with the full command, then the output block and, in red, the error block. While running and not backgrounded it shows a live elapsed time anchored to the tool call's `created_at` (`AP/components/ChatElements/tools/ExecuteTool.tsx:124-134`, `AP/components/ChatElements/tools/ExecuteTool.tsx:175-232`).
- Output streams into the card while the tool runs through `tool-result` deltas (section 2.4).
- An `execute` result with `canceled: true` is shown as killed. An `execute` or `process_output` card whose process was later signalled by a successful `process_signal` call (matched by process ID) gets the kill or terminate icon (`AP/components/ChatConversation/messageParsing.ts:465-497`).
- `process_output` reports `running: true` when the process outlived the poll. That only changes label tense; the row does not animate for it (`AP/components/ChatElements/tools/ProcessOutputTool.tsx:23-28`, `AP/components/ChatElements/tools/Tool.tsx:286-290`).

### 5.4 File read, write and edit

- `read_file`: collapsed row "Read {basename}". Expanding shows the content in a read-only syntax-highlighted viewer with horizontal and vertical scroll (`AP/components/ChatElements/tools/ReadFileTool.tsx:14-38`, `AP/components/ChatElements/tools/ReadFileTool.tsx:60-108`).
- `write_file`: the diff is synthesized from the call args (the whole file as additions) and shown as a unified diff with a file header. On error no diff is shown, because the args-derived diff would misrepresent the content as written (`AP/components/ChatElements/tools/WriteFileTool.tsx:47-50`, `AP/components/ChatElements/tools/Tool.tsx:368-390`).
- `edit_files`: one diff box per file. The diff comes from the server result's per-path diff text when present, otherwise it is built from the args' edits. On error no diff is shown (`AP/components/ChatElements/tools/Tool.tsx:399-411`).
- Diff boxes are capped at 16 rem in preview and 80 percent of the viewport height when fully expanded (`AP/components/ChatElements/tools/WriteFileTool.tsx:71-75`, `AP/components/ChatElements/tools/EditFilesTool.tsx:78-82`).

### 5.5 `create_workspace`, `start_workspace`, `stop_workspace`

- While running the card is expanded and streams the workspace build log (accessible name "Workspace build log") and, for create and start, the agent startup log (header "Agent startup") (`AP/components/ChatElements/tools/CreateWorkspaceTool.tsx:53-62`, `AP/components/ChatElements/tools/CreateWorkspaceTool.tsx:83-86`, `AP/components/ChatElements/tools/WorkspaceBuildLogSection.tsx:132`, `AP/components/ChatElements/tools/WorkspaceAgentLogSection.tsx:96-100`). The backend does not wait for an agent after a stop build, so stop shows the build log only (`AP/components/ChatElements/tools/WorkspaceLifecycleTool.tsx:55-58`).
- Logs remain available after completion when the result has a `build_id`. A result with `no_build` has no logs (`AP/components/ChatElements/tools/WorkspaceLifecycleTool.tsx:41`).
- `create_workspace` shows an external-link icon named "View workspace" that navigates to `/@{owner_name}/{workspace_name}` once finished (`AP/components/ChatElements/tools/CreateWorkspaceTool.tsx:37-39`, `AP/components/ChatElements/tools/CreateWorkspaceTool.tsx:71-81`).
- When a result for one of these tools finishes streaming, the client refetches the chat record (for `create_workspace`, which changes the chat's workspace binding) and workspace queries (`AP/components/ChatConversation/useChatToolInvalidations.ts:32-102`).

### 5.6 Sub-agent tools

Chat sub-agents (`spawn_agent` family):

- Title resolution: the `title` in the result or args, else the title recorded for that child chat ID elsewhere in the transcript, else the variant's fallback with a capital first letter: "Sub-agent", "Explore agent" or "Computer use sub-agent" (`AP/components/ChatElements/tools/Tool.tsx:496-511`, `AP/components/ChatElements/tools/subagentDescriptor.ts:21-44`).
- Variant: from `type` (or legacy `subagent_type`) in result or args, else from the spawn tool name, else inferred from an earlier call for the same child, else `general` (`AP/components/ChatElements/tools/subagentDescriptor.ts:135-143`).
- Status: the live status of the child chat from the parent's stream (a `status` event whose `chat_id` is the child) overrides the status in the tool result. `completed` and `reported` mean success; `pending`, `running` and `awaiting` mean running unless the tool call itself already completed (`AP/components/ChatElements/tools/Tool.tsx:483-515`, `AP/components/ChatElements/tools/utils.ts:110-152`). Live overrides are only applied while the row is part of the live stream (`AP/components/ChatConversation/MessageBlocks.tsx:237-239`).
- Timeout: a result with `timed_out: true`, or an error containing "timed out", shows a clock icon and the "Timed out ..." label (`AP/components/ChatElements/tools/Tool.tsx:518-532`, `AP/components/ChatElements/tools/SubagentTool.tsx:118-120`).
- "View agent": an external-link icon in the header with accessible name "View agent". It navigates to `/agents/{childChatId}` and keeps the current query string. It is only shown when the child chat ID is URL safe (`AP/components/ChatElements/tools/SubagentTool.tsx:187`, `AP/components/ChatElements/tools/SubagentTool.tsx:224-234`, `AP/utils/navigation.ts:20-38`).
- Expanding the row shows up to three markdown boxes: the spawn `prompt` ("Subagent prompt"), the `message` sent ("Subagent response") and the child's `report` ("Subagent report") (`AP/components/ChatElements/tools/SubagentTool.tsx:254-290`).
- Spawn rows that pinned a model show " with {model label}, {effort} thinking". The model label is fetched from the organization model endpoint by ID (`AP/components/ChatElements/tools/SubagentTool.tsx:89-104`, `AP/components/ChatElements/tools/SubagentTool.tsx:170-182`).
- Computer-use sub-agents: while running the label is "Using the computer...". A completed wait shows a recording thumbnail ("View recording") when the result has `recording_file_id` (`AP/components/ChatElements/tools/SubagentTool.tsx:68-70`, `AP/components/ChatElements/tools/SubagentTool.tsx:246-253`, `AP/components/ChatElements/tools/RecordingPreview.tsx:91`). The inline live desktop preview is disabled on the conversation page (`showDesktopPreviews={false}`) (`AP/components/ChatPageContent.tsx:219-246`).

ACP agents (`acp_*`):

- Header: the action verb, a badge with the agent name (the result's `harness_display_name`, else the session's display name, else the harness ID, else "ACP agent"), then the session's prompt as title (`AP/components/ChatElements/tools/ACPTool.tsx:83-90`, `AP/components/ChatElements/tools/ACPTool.tsx:112-122`).
- `acp_wait_agent` body: a scrollable "Agent activity" log (capped at 24 rem) of the nested agent's transcript, rendered with the same tool cards, thinking blocks and text blocks. Empty states: "Waiting for agent activity..." and "No agent activity returned." A timed-out wait adds "Wait timed out. The agent is still running." A completed wait adds the note "The root agent sees the final text reply, not the full transcript." (`AP/components/ChatElements/tools/ACPTool.tsx:128-207`).
- Spawn and message bodies show the prompt or message as markdown (`AP/components/ChatElements/tools/ACPTool.tsx:208-212`).
- ACP cards have no "View agent" link (`AP/components/ChatElements/tools/ACPTool.tsx:105-126`).

### 5.7 `ask_user_question`

Model:

- Args: `questions[]`, each `{header, question, options[{label, description}]}`. The server asks the model for 2 to 4 options per question and tells it not to add an "Other" option because the UI provides one (`AP/components/ChatElements/tools/AskUserQuestionTool.tsx:15-19`, `coderd/x/chatd/chattool/askuserquestion.go:75-79`).
- The server tool simply returns the questions as JSON. It is an ordinary tool call, not a client-executed tool (`coderd/x/chatd/chattool/askuserquestion.go:104-122`).
- The client reads questions from the args and falls back to the result (`AP/components/ChatElements/tools/Tool.tsx:700-710`).
- Any option the model labelled "other" (case-insensitive) is filtered out (`AP/components/ChatElements/tools/AskUserQuestionTool.tsx:53-58`).

Selection:

- Single select only. Each question is a radio group. NOT FOUND: multi-select. There is no checkbox mode in `AskUserQuestionTool.tsx`.
- The first option is preselected (`AP/components/ChatElements/tools/AskUserQuestionTool.tsx:60-73`).
- An "Other" radio with description "Share a different answer." is always appended. Selecting it reveals a text input (placeholder "Describe another answer"), which must be non-blank (`AP/components/ChatElements/tools/AskUserQuestionTool.tsx:216-253`, `AP/components/ChatElements/tools/AskUserQuestionTool.tsx:80-92`).
- Fallback copy: option label "Option {n}", option description "No description provided.", header "Question {n}", question text "No question provided." (`AP/components/ChatElements/tools/AskUserQuestionTool.tsx:45-51`, `AP/components/ChatElements/tools/AskUserQuestionTool.tsx:198-199`).
- The question line reads "Asking: {question}" (`AP/components/ChatElements/tools/AskUserQuestionTool.tsx:304-305`).
- More than one question is a wizard: one question at a time with "Question {i} of {n}", "Back" and "Next". The last step shows "Submit" (`AP/components/ChatElements/tools/AskUserQuestionTool.tsx:283-291`, `AP/components/ChatElements/tools/AskUserQuestionTool.tsx:421-434`, `AP/components/ChatElements/tools/AskUserQuestionTool.tsx:634-670`).

When the form is interactive: the tool call is completed, nothing is streaming, it is the latest `ask_user_question` in the transcript with no user message after it, no answer has been submitted, and a send is currently possible (composer not disabled, no request pending) (`AP/components/ChatElements/tools/AskUserQuestionTool.tsx:409-414`, `AP/components/ChatConversation/ConversationTimeline.tsx:552-582`, `AP/components/ChatConversation/MessageBlocks.tsx:245-248`, `AP/components/ChatPageContent.tsx:177`, `AP/AgentChatPage/AgentChatPageView.tsx:268`, `AP/AgentChatPage/AgentChatPageView.tsx:696-698`). Otherwise the options are shown disabled.

Submit:

- Button "Submit", then "Submitting..." with a spinner while pending (`AP/components/ChatElements/tools/AskUserQuestionTool.tsx:657-667`).
- The answer is sent as an ordinary user message. Text format (`AP/components/ChatElements/tools/AskUserQuestionTool.tsx:75-78`, `AP/components/ChatElements/tools/AskUserQuestionTool.tsx:108-121`):
  - One question: the chosen option's label, or `Other: {text}`.
  - Several questions: one line per question, `{i}. {header}: {answer}`, joined by newlines.
- Request: `POST /api/v2/chats/{chat}/messages` with `content: [{"type": "text", "text": "<answer text>"}]`, the current `model_config_id`, `reasoning_effort` and `mcp_server_ids`, and no `busy_behavior` (`AP/AgentChatPage/AgentChatPage.tsx:788-793`, `AP/components/ChatConversation/submitChatTurn.ts:355-363`, `AP/utils/chatInputContent.ts:92-94`).
- A failed submit shows the error message, or "Failed to submit your answer.", under the form (`AP/components/ChatElements/tools/AskUserQuestionTool.tsx:123-133`, `AP/components/ChatElements/tools/AskUserQuestionTool.tsx:624-632`).
- After the answer is stored as a user message, the card switches to the answered state: each question reads "Asked: {question}" with no options, and the answer is visible as the next user bubble (`AP/components/ChatElements/tools/AskUserQuestionTool.tsx:399-403`, `AP/components/ChatElements/tools/AskUserQuestionTool.tsx:580-589`). A box "Submitted answer" with the text (or "No answer recorded.") is shown only while the card is still the latest unanswered question (`AP/components/ChatElements/tools/AskUserQuestionTool.tsx:403`, `AP/components/ChatElements/tools/AskUserQuestionTool.tsx:615-622`).
- Typing a normal message in the composer instead also counts as the answer: the first user message after the question is recorded as its response text (`AP/components/ChatConversation/ConversationTimeline.tsx:570-581`).

How `requires_action` clears: it is not involved. INFERRED: the turn that called `ask_user_question` ends normally and the chat is `waiting` when the form is interactive, because interactivity requires that nothing is streaming and the answer is delivered with a plain `POST /api/v2/chats/{chat}/messages`. See section 2.9 for `requires_action`.

Other states: "Asking for clarification..." while the call is running, "No questions available." when there are none, and the error text or "Failed to ask questions" on error (`AP/components/ChatElements/tools/AskUserQuestionTool.tsx:533-573`, `AP/components/ChatElements/tools/AskUserQuestionTool.tsx:676-688`).

### 5.8 `propose_plan`

- The plan text comes from the result's `content`. If that is empty and the result has a `file_id`, the text is fetched from `GET /api/v2/chats/files/{file}` (`AP/components/ChatElements/tools/ProposePlanTool.tsx:36-54`, `site/src/api/api.ts:3273-3278`).
- The plan renders as markdown directly under the header row. It is not collapsible (`AP/components/ChatElements/tools/ProposePlanTool.tsx:75-88`).
- States: "Loading plan…" while fetching, "No plan content." when empty (`AP/components/ChatElements/tools/ProposePlanTool.tsx:125-138`).
- "Copy plan": a copy button (visible on hover or focus) that copies the plan markdown to the clipboard (`AP/components/ChatElements/tools/ProposePlanTool.tsx:90-94`).
- "Implement": a button with accessible name and tooltip "Implement plan". It is shown when the call completed without error, the plan has content and a send is currently possible. While pending it reads "Implementing..." (`AP/components/ChatElements/tools/ProposePlanTool.tsx:66-71`, `AP/components/ChatElements/tools/ProposePlanTool.tsx:95-122`, `AP/AgentChatPage/AgentChatPageView.tsx:693-695`).
- What "Implement" does: `POST /api/v2/chats/{chat}/messages` with the text "Implement the plan." and `plan_mode: ""`, which clears the chat's plan mode in the same request. On success the client also clears `plan_mode` in its cached chat record and list entries (`AP/AgentChatPage/AgentChatPage.tsx:795-801`, `AP/components/ChatConversation/submitChatTurn.ts:361`, `AP/components/ChatConversation/submitChatTurn.ts:378-380`, `AP/AgentChatPage/AgentChatPage.tsx:376-388`).

### 5.9 `computer`

- Result shapes: an array of blocks (`{type: "image", data, mime_type}`, `{type: "text", text}`) or a single record with `data`, `mime_type`, `text` or `output`. `attachment_file_id` suppresses the inline image and shows "Attached {attachment_name}" or "Attached screenshot" instead (`AP/components/ChatElements/tools/Tool.tsx:821-861`).
- The screenshot is a base64 image shown inline (alt "Screenshot from computer tool"). Tapping it opens an in-app lightbox, not a new tab (`AP/components/ChatElements/tools/ComputerTool.tsx:16-20`, `AP/components/ChatElements/tools/ComputerTool.tsx:63-68`).
- Text-only results render in a bordered monospace box (`AP/components/ChatElements/tools/ComputerTool.tsx:69-75`).

### 5.10 `web_search`

- Only provider-executed calls get this card. A client dynamic tool that happens to be named `web_search` uses the generic card (`AP/components/ChatElements/tools/Tool.tsx:1155-1167`).
- Action parsing: `{type: "open_page", url}`, `{type: "find_in_page", url, pattern}`, otherwise a search with `queries` (or a single `query`) (`AP/components/ChatElements/tools/WebSearchTool.tsx:11-30`).
- State: failed if `is_error`; running while the call is running; "unfinished" if the message ended with no result; otherwise finished (`AP/components/ChatElements/tools/WebSearchTool.tsx:32-54`).
- Expanding lists the queries in full and the found pages as pills. A pill shows a favicon fetched from `https://www.google.com/s2/favicons?domain={hostname}&sz=16` and the page title or host and path (`AP/components/ChatElements/tools/WebSearchTool.tsx:136-149`, `AP/components/ChatElements/tools/WebSearchSources.tsx:103-164`).
- Citations that are not tied to a search call are collected into the turn's "Sources ({n})" pill under the answer (`AP/components/ChatElements/tools/WebSearchSources.tsx:40`, `AP/components/ChatConversation/MessageActions.tsx:174`).
- Other provider-executed tools render no card at all (`AP/components/ChatConversation/messageParsing.ts:84-91`).

### 5.11 `advisor`

- Body: the question in italics ("No question provided." when blank), a divider, then one of (`AP/components/ChatElements/tools/AdvisorTool.tsx:29-137`):
  - Error: "Advisor request failed." and the error or "Advisor could not return guidance."
  - Limit: "Advisor limit reached." and "You have reached the advisor limit for this turn."
  - Waiting with no reasoning yet: "Reviewing context and preparing guidance."
  - Streaming: a "Thinking" section with the streamed reasoning, and an "Advice" section once advice text exists.
  - Done: the advice as markdown, or "Advisor returned no guidance."
- Reasoning is transient. It arrives as `reasoning_delta` on the tool result and is dropped when the final result arrives (`AP/components/ChatConversation/streamState.ts:172-176`).

---

## 6. Top bar

Component: `ChatTopBar` (`AP/components/ChatTopBar.tsx:117`). Left to right:

| Element | Behaviour | Citation |
|---|---|---|
| "Back" (arrow) | Only below the `sm` breakpoint and not when embedded. Navigates to `/agents`, keeping the query string. | `AP/components/ChatTopBar.tsx:226-241` |
| "Expand sidebar" | Only at `sm` and wider, when the chat list sidebar is collapsed. | `AP/components/ChatTopBar.tsx:242-253` |
| Parent breadcrumb | For a sub-agent chat: the parent chat's title as a link to `/agents/{parentId}`, then a chevron. | `AP/components/ChatTopBar.tsx:262-281` |
| Title | The chat title, truncated. It is a live region, so title changes are announced. | `AP/components/ChatTopBar.tsx:256-284` |
| "Shared chat" icon | A users icon when `chat.shared` is true. | `AP/components/ChatTopBar.tsx:285-290` |
| "Open agent actions" (vertical ellipsis) | The actions menu. Hidden when embedded or when the chat has no title yet. | `AP/components/ChatTopBar.tsx:214-215`, `AP/components/ChatTopBar.tsx:294-334` |
| PR chip | One PR: a link chip with the PR state icon and the PR title (or "#{n}", or "PR"); below `sm` only the number. Several PRs: a chip "{n} PRs" that opens a menu of links. Hidden at `lg` and wider while the right panel is open. | `AP/components/ChatTopBar.tsx:217-222`, `AP/components/ChatTopBar.tsx:336-364`, `AP/components/ChatTopBar.tsx:400-424` |
| "Share chat" | Only for a root chat the user owns and may share. Opens the sharing popover. | `AP/components/ChatTopBar.tsx:133-149`, `AP/components/ChatTopBar.tsx:367-372`, `AP/components/ChatTopBar.tsx:95-114` |
| "Toggle overview" | Shows or hides the overview card. Only when the right panel is closed, full-width chat is off and the page is not embedded. | `AP/AgentChatPage/AgentChatPageView.tsx:251-262`, `AP/components/ChatOverviewCard.tsx:63-70` |
| "Toggle panel" | Opens or closes the right panel. Not when embedded. | `AP/components/ChatTopBar.tsx:374-389` |

### 6.1 Title editing

- There is no inline title editing in the top bar. The title is a plain heading (`AP/components/ChatTopBar.tsx:282-284`).
- Renaming goes through the actions menu item "Rename chat", which opens a shared dialog titled "Rename chat" with a text field named "Chat title", a "Generate" button, "Cancel" and "Save" (`AP/components/ChatActionsMenuItems.tsx:495-499`, `AP/components/ChatsSidebar/dialogs/RenameChatDialog.tsx:252`, `AP/components/ChatsSidebar/dialogs/RenameChatDialog.tsx:271`, `AP/components/ChatsSidebar/dialogs/RenameChatDialog.tsx:298`, `AP/components/ChatsSidebar/dialogs/RenameChatDialog.tsx:324`, `AP/components/ChatsSidebar/dialogs/RenameChatDialog.tsx:338`).
- Save: `PATCH /api/v2/chats/{chat}` with `{"title": "<text>"}`, then the chat record and lists are refetched (not patched locally). Failure toast: "Failed to rename chat." (`site/src/api/queries/chats.ts:2315-2331`, `AP/AgentsPageLayout.tsx:238-243`).
- Generate: `POST /api/v2/chats/{chat}/title/propose` returns a suggested title for the field. Failure: "Failed to generate a new title." (`site/src/api/queries/chats.ts:2298-2308`, `site/src/api/api.ts:3548-3553`, `AP/components/ChatsSidebar/dialogs/RenameChatDialog.tsx:194`).
- Rename is not offered on an archived chat or to a non-owner (`AP/components/ChatTopBar.tsx:319-323`, `AP/components/ChatActionsMenuItems.tsx:108-117`).
- Title changes made by the server (generated titles) arrive through the chat list watch stream and update the heading (`AP/AgentsPageLayout.tsx:370-382`, `AP/AgentsPageLayout.tsx:413-417`).

### 6.2 Workspace pill

The workspace pill is not in the top bar. It is in the composer's badge row, next to the model selector (`AP/components/AgentChatInput.tsx:1351-1367`). The badge row holds, in order, the "Planning" badge, one workspace badge and the MCP badge. Badges that do not fit collapse into an overflow button named "+{n} more item(s)" that opens a popover named "More chat tools" (`AP/components/ChatToolBadges.tsx:87-111`, `AP/components/ChatToolBadges.tsx:155-164`).

The workspace badge has three variants (`AP/components/ChatToolBadges.tsx:91-104`, `AP/components/ChatToolBadges.tsx:296-386`):

- Workspace, agent and chat ID all known: the full workspace pill with a menu, described below.
- Workspace known but its agent is not resolved yet: a status icon and the workspace name as a link to `/@{owner}/{workspace}` (new tab), with the status label as tooltip and a dismiss button "Remove workspace {name}".
- A workspace was picked but is not the linked one yet: a monitor icon, the name and the same dismiss button.

The full pill:

- Face: a status icon, the workspace name and a chevron. Accessible name "{name} workspace menu" (`AP/components/WorkspacePill.tsx:140-157`).
- Status label (tooltip on non-touch viewports): "Workspace {status}" in lower case, with " (unhealthy)" appended when the workspace is unhealthy (`AP/components/StatusIcon.tsx:58-62`, `AP/components/WorkspacePill.tsx:160-163`).
- Status values (`site/src/utils/workspace.tsx:194-266`, `AP/components/StatusIcon.tsx:33-55`):

| Source | Status text | Icon type |
|---|---|---|
| Build status unknown | "Loading" | active |
| Build `running`, agent lifecycle `created` or `starting` | "Preparing" | active |
| Build `running`, agent lifecycle `start_error` or `start_timeout` | "Startup failed" | warning |
| Build `running` otherwise | "Running" | success |
| Build `starting` | "Starting" | active |
| Build `stopping` | "Stopping" | inactive |
| Build `stopped` | "Stopped" | inactive |
| Build `deleting` | "Deleting" | danger |
| Build `deleted` | "Deleted" | danger |
| Build `canceling` | "Canceling" | inactive |
| Build `canceled` | "Canceled" | inactive |
| Build `failed` | "Failed" | error |
| Build `pending` | A label derived from the provisioner job | active |

- Icons: a monitor for success, a monitor with a dot for active, a paused monitor for inactive, a crossed monitor for error, danger and warning. An unhealthy workspace always uses the warning type (`AP/components/StatusIcon.tsx:13-23`, `AP/components/StatusIcon.tsx:58`).
- Tapping opens a menu above the composer (`AP/components/WorkspacePill.tsx:167-280`):
  - "VS Code" and "VS Code Insiders" (if the agent enables them): generate an API key with `POST /api/v2/users/me/keys`, then open a `vscode://` deep link carrying owner, workspace, agent, folder, token and chat ID. Disabled unless the workspace is running. Failure toast: "Failed to open {label}." (`AP/components/WorkspacePill.tsx:79-81`, `AP/components/WorkspacePill.tsx:285-345`, `site/src/api/api.ts:577-583`).
  - One item per non-hidden workspace app.
  - "Terminal" (if the agent enables the web terminal): opens the full terminal page in a new window (`AP/components/WorkspacePill.tsx:347-369`).
  - "Ports" or "Ports ({n})" (if port forwarding is available): a sub-menu with "Listening ports", "Shared ports", "No open ports detected." and "Manage sharing" (`AP/components/WorkspacePillPorts.tsx:60-63`, `AP/components/WorkspacePillPorts.tsx:163-216`).
  - "Copy SSH command": copies `ssh {agent}.{workspace}.{owner}.{hostname_suffix}` (`AP/components/WorkspacePill.tsx:69-73`, `AP/components/WorkspacePill.tsx:371-386`).
  - "View workspace": opens `/@{owner}/{workspace}` in a new tab (`AP/components/WorkspacePill.tsx:259-264`).
  - "Detach workspace" (destructive): unbinds the workspace from the chat (section 3.7) (`AP/components/WorkspacePill.tsx:265-276`).
- The live workspace state comes from the workspace watch WebSocket (section 1.2).

### 6.3 Share button

- Popover title "Chat sharing". It lists members and groups with access (columns "Member" and "Role", role "Read"), has an "Add member" control, a per-row menu with "Remove", and a "Copy link" button that copies `{origin}/agents/{chatId}` (label becomes "Copied") (`AP/components/ChatSharingPopover.tsx:66`, `AP/components/ChatSharingPopover.tsx:90`, `AP/components/ChatSharingPopover.tsx:120`, `AP/components/ChatSharingPopover.tsx:169-180`, `AP/components/ChatSharingPopover.tsx:319`, `AP/components/ChatSharingPopover.tsx:383-392`).
- Empty state: "No shared members or groups yet" and "Add a member or group using the controls above." Loading: "Loading chat sharing" (`AP/components/ChatSharingPopover.tsx:330`, `AP/components/ChatSharingPopover.tsx:351-354`).
- Toasts: "Member added to chat.", "Group added to chat.", "Member removed from chat.", "Group removed from chat." (`AP/components/ChatSharingPopover.tsx:265`, `AP/components/ChatSharingPopover.tsx:281`, `AP/components/ChatSharingPopover.tsx:295`, `AP/components/ChatSharingPopover.tsx:307`).
- Data: `GET /api/v2/chats/{chat}/acl` and `PATCH /api/v2/chats/{chat}/acl` (`site/src/api/api.ts:3281-3293`).

### 6.4 Actions menu

Items for the owner, in order (`AP/components/ChatActionsMenuItems.tsx:465-555`):

1. "Pin agent" or "Unpin agent".
2. "Rename chat" (not on an archived chat).
3. Move to project items.
4. "Show subagents ({n})" or "Hide subagents" (when provided by the caller).
5. "Mark as read" or "Mark as unread" (when provided by the caller).
6. Separator, then "Copy ID" (toast "Chat ID copied to clipboard."). When the chat has a head branch this becomes a "Copy" sub-menu with "Copy ID" and "Copy branch" (toast "Branch name copied to clipboard.") (`AP/components/ChatActionsMenuItems.tsx:401-441`).
7. PR links.
8. Separator, then "Archive agent" and, when the chat has a workspace, "Archive & delete workspace". Both are destructive.

- For an archived chat the menu offers "Unarchive agent" instead of rename and archive (`AP/components/ChatActionsMenuItems.tsx:482-493`).
- A non-owner only sees the sub-agent toggle, the copy actions and the PR links (`AP/components/ChatActionsMenuItems.tsx:454-463`).
- Archive is blocked while the chat or any child is `running`, `requires_action` or `interrupting` ("Interrupt or wait for the agent to finish first.") or `paused` ("Finish editing the queued message first."). The live stream status is used for the open chat (`AP/components/ChatActionsMenuItems.tsx:61-93`, `AP/components/ChatActionsMenuItems.tsx:543-551`, `AP/components/ChatTopBar.tsx:209-212`).
- Failure toasts: "Failed to pin agent.", "Failed to unpin agent.", "Failed to archive agent.", "Failed to unarchive agent." (`AP/components/ChatTopBar.tsx:166`, `AP/components/ChatTopBar.tsx:174`, `AP/components/ChatTopBar.tsx:190`, `AP/components/ChatTopBar.tsx:199`).
- A successful archive clears this chat's persisted right panel tabs and last active tab (`AP/components/ChatTopBar.tsx:182-187`).

### 6.5 PR and diff stat display

- The top bar shows PR chips only (section 6 table). Rows of `chat.diff_statuses` without a PR number (branch-only rows) are excluded (`AP/components/ChatTopBar.tsx:217-221`).
- PR state icon and colour: merged (merge icon), closed (closed icon), draft (draft icon), otherwise open (`AP/components/GitPanel/GitPanel.tsx:842-858`).
- Line stats ("+{additions}" and "−{deletions}") are shown in the overview card, the Git panel and the sidebar list, not in the top bar (`AP/components/ChatOverviewCardView.tsx:135-176`, `AP/components/ChatDiffStats.tsx:28-49`).

### 6.6 Banners under the top bar

- Model catalog load error: an error alert (`AP/AgentChatPage/AgentChatPageView.tsx:624-626`).
- Unavailable model notice (section 3.9) (`AP/AgentChatPage/AgentChatPageView.tsx:627-637`).
- Archived chat: "This agent has been archived and is read-only." (`AP/AgentChatPage/AgentChatPageView.tsx:638-643`).

### 6.7 Overview card

When the right panel is closed, a floating card summarizes the chat. Sections, each hidden when empty (`AP/components/ChatOverviewCardView.tsx:95-201`):

- "Cost": the chat tree's total cost, or unavailable. Subtitle "Covers the whole chat" for a sub-agent and "Excludes unpriced usage from {n} request(s)". Opens the Summary tab (`AP/components/ChatOverviewCardView.tsx:117-132`, `AP/components/ChatOverviewCardView.tsx:246-262`).
- "Repositories": one row per repo with the branch (or "No branch") and "+a −d". A row with changes opens the Git tab (`AP/components/ChatOverviewCardView.tsx:135-152`).
- "Pull requests": "#{n} {title}" (title falls back to "Pull request"). Opens the Git tab (`AP/components/ChatOverviewCardView.tsx:154-176`).
- "Subagents · {n} of {m} not idle": up to 5 non-idle children, those in `error` or `requires_action` first, each linking to the child chat. Title falls back to "Untitled subagent" (`AP/components/ChatOverviewCardView.tsx:206-244`).
- "Attachments": file names, opening the Summary tab (`AP/components/ChatOverviewCardView.tsx:180-199`).
- Empty: a "Changes" heading with "+0 −0" (`AP/components/ChatOverviewCardView.tsx:267-293`).
- Lists show 3 rows with a toggle "Show all {n} {section}" and "Show fewer {section}" (`AP/components/ChatOverviewCardView.tsx:39`, `AP/components/ChatOverviewCardView.tsx:338-351`).
- Open state persists for all chats in `localStorage["agents.overview-card-open"]` (default open) (`AP/utils/overviewCardStorage.ts:2-15`).

---

## 7. Right panel

### 7.1 Open, close, size and persistence

- Open state: `localStorage["agents.right-panel-open"]` holds `"true"` or `"false"`. Default closed. It is one global preference, not per chat (`AP/components/RightPanel/RightPanel.tsx:7`, `AP/components/RightPanel/useAgentChatPanelPreference.ts:13-15`, `AP/components/RightPanel/useAgentChatPanelPreference.ts:36-40`).
- Below the `lg` breakpoint (1023 px and narrower) the panel and the chat are mutually exclusive. A panel left open on a wide window is suppressed when the window is narrow, without changing the saved preference. An explicit toggle overrides the suppression (`AP/components/RightPanel/useAgentChatPanelPreference.ts:16-34`, `site/src/utils/mobile.ts:39`). When open on a narrow viewport the panel covers the whole screen and the chat column is hidden (`AP/components/RightPanel/RightPanel.tsx:370-375`, `AP/AgentChatPage/AgentChatPageView.tsx:609`).
- Width: `localStorage["agents.right-panel-width"]` in pixels. Default 480, minimum 360, maximum 70 percent of the window width and never so wide that the chat column falls below its minimum (360 px at `sm` and wider) (`AP/components/RightPanel/RightPanel.tsx:8-41`, `AP/components/RightPanel/RightPanel.tsx:43-53`, `AP/components/RightPanel/RightPanel.tsx:301-303`, `AP/AgentChatPage/AgentChatPageView.tsx:601`).
- Resize: drag the left edge (only at `lg` and wider). Dragging more than 80 px past the maximum snaps to expanded (the panel covers the chat). Dragging more than 80 px below the minimum closes the panel and resets the width to the default. Dragging to within 80 px of the left viewport edge collapses the chat list sidebar (`AP/components/RightPanel/RightPanel.tsx:14`, `AP/components/RightPanel/RightPanel.tsx:124-164`, `AP/components/RightPanel/RightPanel.tsx:268-280`).
- If the main area becomes too narrow for the chat minimum plus the panel minimum, the chat list sidebar is collapsed automatically (`AP/components/RightPanel/RightPanel.tsx:305-358`).
- Expanded state is page state only (not persisted) and is toggled by "Expand panel" and "Collapse panel" (`AP/AgentChatPage/AgentChatPageView.tsx:270`, `AP/components/ChatsSidebar/tabs/SidebarTabView.tsx:336`).
- "Close panel" closes it (`AP/components/ChatsSidebar/tabs/SidebarTabView.tsx:318`, `AP/components/ChatsSidebar/tabs/SidebarTabView.tsx:360`).

Per-chat persistence (all `localStorage`, none written for an archived chat) (`AP/AgentChatPage/AgentChatPageView.tsx:307-330`):

| Key | Value | Citation |
|---|---|---|
| `agents.last-active-tab.{chatId}` | The active tab ID. | `AP/utils/sidebarTabStorage.ts:1-14` |
| `agents.right-panel-tabs.{chatId}` | JSON array of user tabs (terminal, workspace app, port). | `AP/utils/rightPanelTabStorage.ts:9-40` |
| `agents.right-panel-singleton-tabs.{chatId}` | JSON array of shown singleton tabs out of `browser`, `desktop`, `debug`. | `AP/utils/rightPanelTabStorage.ts:42-81` |
| `agents.default-terminal-hidden.{chatId}` | `"true"` when the built-in Terminal tab was closed. | `AP/utils/rightPanelTabStorage.ts:83-103` |

Other persisted panel preferences: `agents.diff-view-style` (`unified` or `split`, default `unified`) (`AP/components/DiffViewer/DiffViewer.tsx:57-58`, `AP/components/DiffViewer/DiffViewer.tsx:319-329`).

### 7.2 Tab model

Tab order (`AP/AgentChatPage/AgentChatPageView.tsx:804-887`):

1. "Summary" (always, not closable).
2. "Git" (always, not closable).
3. "Debug", "Browser", "Desktop" (singletons, shown only when both supported and enabled by the user, closable).
4. User tabs, rightmost: the built-in "Terminal", extra terminals, workspace app tabs, port tabs (closable).

- If the saved active tab no longer exists, the first tab is active (`AP/components/ChatsSidebar/tabs/getEffectiveTabId.ts:5-14`).
- Each closable tab has a close button "Close {label} tab" (`AP/components/ChatsSidebar/tabs/SidebarTabView.tsx:443`). The tab strip scrolls with "Scroll tabs left" and "Scroll tabs right" (`AP/components/ChatsSidebar/tabs/SidebarTabView.tsx:380`, `AP/components/ChatsSidebar/tabs/SidebarTabView.tsx:460`).
- The add control has two parts (`AP/components/RightPanel/RightPanelAddTabControl.tsx:118-247`):
  - A plus button "New terminal tab". Disabled unless the chat has a workspace with an agent and the latest build is `running`.
  - A chevron "Add panel" that opens a menu:
    - Check items "Browser", "Desktop", "Debug", only those currently supported. Selecting toggles the tab.
    - "New terminal".
    - One item per non-hidden workspace app (except the built-in browser app). A command app opens a terminal tab that runs the command. An embeddable app opens an app tab. Other apps behave as normal app links.
    - A "Ports" sub-menu when port forwarding is available. Picking a port opens a port preview tab.
- Singleton support (`AP/AgentChatPage/AgentChatPageView.tsx:360-380`):
  - Browser: the workspace agent has an app with slug `agent-browser` that is embeddable and whose health is `healthy` or `disabled` (`site/src/modules/apps/apps.ts:306-327`).
  - Desktop: the `chat-virtual-desktop` experiment is on and the chat has a workspace (`AP/AgentChatPage/AgentChatPage.tsx:209`, `AP/AgentChatPage/AgentChatPage.tsx:911`, `AP/AgentChatPage/AgentChatPageView.tsx:362`).
  - Debug: the user's debug logging setting is enabled (`AP/AgentChatPage/AgentChatPage.tsx:210-212`).
- A saved singleton choice survives the panel losing support, so the tab returns when support returns (`AP/AgentChatPage/AgentChatPageView.tsx:374-378`).
- User tabs are validated on every render: terminals need a workspace and an agent; app tabs need the app to still exist and be embeddable; port tabs need the agent to still offer port forwarding (`AP/utils/rightPanelTabs.ts:120-154`).
- Opening an app or port that already has a tab activates the existing tab (`AP/AgentChatPage/AgentChatPageView.tsx:483-565`).

### 7.3 "Summary" tab

Data: `GET /api/v2/chats/{chat}` and, when the AI Gateway feature is visible, `GET /api/v2/chats/{rootChat}/cost` (30 s stale time). Both only run while the tab is visible (`AP/components/ChatSummaryPanel.tsx:27-40`, `site/src/api/queries/chats.ts:3161-3171`, `site/src/api/api.ts:3468-3477`).

Fields, in order:

| Field | Content | Citation |
|---|---|---|
| Summary text | `chat.summary` rendered as inline markdown limited to lists (links render as plain text). Empty: "No summary yet.", or for a sub-agent "Summary pending agent completion." | `AP/components/ChatSummary.tsx:41-47`, `AP/components/ChatSummary.tsx:90-115` |
| "Created:" | `chat.created_at`, medium date format. | `AP/components/ChatSummary.tsx:50-52` |
| "Updated:" | `chat.updated_at`, medium date format. | `AP/components/ChatSummary.tsx:53-55` |
| "Cost:" | Only when the AI Gateway feature is visible. A skeleton while loading ("Loading cost"), "Unavailable" on error, the formatted total cost of the whole chat tree, or "-". A tooltip explains unpriced requests. | `AP/components/ChatSummary.tsx:56-73` |
| Sub-agent cost note | "Cost covers this agent's whole chat, including the chat that started it and any other subagents." | `AP/components/ChatSummary.tsx:76-81` |
| "Attachments" | Files in the chat's messages, newest first, grouped "From the agent" and "From you". States: "Loading attachments", "No attachments yet.", and an error "Failed to get attachments" with retry. | `AP/components/ChatAttachments.tsx:69-93`, `AP/components/AttachmentsErrorAlert.tsx:22`, `AP/components/ChatSummaryPanel.tsx:42-57` |

Attachments from messages not loaded in the transcript come from `GET /api/v2/chats/{chat}/attachments?before_id={oldestLoadedId}` (`site/src/api/queries/chats.ts:1559-1582`, `site/src/api/api.ts:3518-3532`).

### 7.4 "Git" tab

Git stream (`AP/hooks/useGitWatcher.ts:46-193`):

- A two-way WebSocket to `/api/v2/chats/{chat}/stream/git`, connected only while the workspace agent status is `connected`. Reconnect cap is 30 s instead of 10 s.
- Server messages are JSON with a `type`:
  - `changes`: `repositories[]`, each `{repo_root, branch, remote_origin, unified_diff, removed}`. The first `changes` message on a connection is the full state and replaces what was held. Later messages are per-repo upserts; `removed: true` deletes that repo.
  - `error`: `message`, logged to the console only.
- Client message: `{"type": "refresh"}`.
- The hook also tracks "ever dirty" repo roots for the chat (a repo that had a non-empty diff at some point) so a repo does not vanish from the switcher when its diff becomes empty.

Repo list and view switcher:

- The remote tab exists when `chat.diff_statuses` is not empty. Local entries are the repos that currently have added or deleted lines plus ever-dirty repos still known to the watcher, sorted by root path (`AP/components/GitPanel/GitPanel.tsx:73-87`, `AP/components/GitPanel/GitPanel.tsx:266-271`).
- Switcher entries (`AP/components/GitPanel/GitPanel.tsx:191-237`, `AP/components/GitPanel/GitPanel.tsx:364-383`):
  - A tracked ref with a PR: state pill "Open", "Draft", "Merged" or "Closed" and identifier "PR #{n}". In the menu: "PR #{n}" plus the PR title (`AP/components/GitPanel/GitPanel.tsx:817-822`).
  - A tracked ref without a PR: state pill "Branch" and the branch name. In the menu: "Branch" plus the branch name.
  - A local repo: state pill "Working" and the repo folder name. In the menu: "Working" plus the folder name.
  - When the chat tracks more than one remote origin, remote entries are prefixed with "{repo} · ".
- With one entry the switcher is a static label. With more it is a dropdown named "Switch git view". With none it reads "No changes" (`AP/components/GitPanel/GitPanel.tsx:572-629`).
- Initial view: the first local repo when there is no remote entry, otherwise the primary ref (`chat.diff_status`). If the active view becomes invalid it falls back to the first local repo, then the primary ref (`AP/components/GitPanel/GitPanel.tsx:148-189`, `AP/components/GitPanel/GitPanel.tsx:273-283`).

Toolbar (`AP/components/GitPanel/GitPanel.tsx:416-479`):

- "View PR": a link button to the PR URL in a new tab, only for a remote view with a PR number (`AP/components/GitPanel/GitPanel.tsx:340-342`, `AP/components/GitPanel/GitPanel.tsx:542-549`).
- "Unified diff" and "Split diff": a two-button toggle. Disabled with title "Git is not set up for this chat" when there is no git context. The choice is saved to `agents.diff-view-style`.
- "Refresh": refetches the chat record and the diff contents and sends `{"type": "refresh"}` on the git socket. If the socket is not open, an error toast reads "Unable to refresh git status." with description "Connection lost. Reconnecting…" (`AP/components/GitPanel/GitPanel.tsx:296-310`).
- A PR title row under the toolbar for a PR view (`AP/components/GitPanel/GitPanel.tsx:482-500`).

Remote view:

- Sub-header: base branch, an arrow, head branch with a "Copy branch name" button (tooltip becomes "Copied"), and the "+a −d" badge (`AP/components/DiffViewer/RemoteDiffPanel.tsx:26-49`, `AP/components/DiffViewer/RemoteDiffPanel.tsx:121-155`).
- Diff data: `GET /api/v2/chats/{chat}/diff` with optional query `origin` and `branch` to select a ref. The response's `diff` is a unified diff string that the client parses (`site/src/api/api.ts:3641-3654`, `AP/components/DiffViewer/RemoteDiffPanel.tsx:76-85`).
- Empty states: "Waiting for Git status" with "Checking the workspace for Git repositories.", "No pushed changes yet" with "Once commits are pushed, the branch diff will appear here.", and "Git is not set up for this chat." with "Git status will appear here once a Git repository is detected in the workspace." (`AP/components/GitPanel/GitPanel.tsx:89-94`, `AP/components/GitPanel/GitPanel.tsx:694-719`).

Local ("Working") view:

- Header: the branch (or folder name for a detached HEAD), the repo root path, the "+a −d" badge and the "Commit" button (`AP/components/GitPanel/GitPanel.tsx:780-810`, `AP/components/GitPanel/gitViews.ts:55-64`).
- Diff data: the repo's `unified_diff` string from the git stream, parsed client side. Line counts are computed by counting lines starting with `+` (not `+++`) and `-` (not `---`) (`AP/components/DiffViewer/LocalDiffPanel.tsx:14-31`, `AP/components/GitPanel/gitViews.ts:25-38`).
- Empty: "No file changes." (`AP/components/DiffViewer/LocalDiffPanel.tsx:26`).
- "Commit": disabled when the repo has no diff. It does not run git. It inserts this exact text into the composer and focuses it (`AP/components/GitPanel/GitPanel.tsx:401-412`, `AP/components/GitPanel/GitPanel.tsx:798-806`):

  ```
  Commit and push the working changes in {repoRoot}. If there are unstaged files, commit them too.
  ```

  If the composer already has text, two newlines are inserted first. If the composer already contains the exact prompt, nothing is inserted.

File tree and list:

- The diff is a vertical list of file diffs with sticky file headers (`AP/components/DiffViewer/DiffViewer.tsx:454`).
- A file tree sidebar is shown next to the diff only when the panel is expanded or the diff container is at least 1000 px wide (`AP/components/DiffViewer/DiffViewer.tsx:67-70`, `AP/components/DiffViewer/DiffViewer.tsx:443`). INFERRED: on a phone-width panel only the flat list is shown.
- The flat list is ordered the same way as the tree's leaves (`AP/components/DiffViewer/DiffViewer.tsx:128-131`, `AP/components/DiffViewer/DiffViewer.tsx:181-184`).
- Default empty message: "No file changes to display." Loading has the accessible name "Loading diff" (`AP/components/DiffViewer/DiffViewer.tsx:396`, `AP/components/DiffViewer/DiffViewer.tsx:413`).

Inline diff comments (`AP/components/DiffViewer/CommentableDiffViewer.tsx:197-347`):

- Creating: tap a line number to select one line, or drag across line numbers to select a range. An inline input opens under the last selected line, on the side where the selection ended (`AP/components/DiffViewer/CommentableDiffViewer.tsx:229-252`, `AP/utils/diffCommentSelection.ts:68-83`).
- The input: placeholder "Add a comment...", hint "Esc to cancel", a round send button with screen reader text "Add to chat". Enter submits, Shift+Enter inserts a newline, Escape cancels. Enter with blank text cancels (`AP/components/DiffViewer/CommentableDiffViewer.tsx:105-165`).
- Submitting does not send anything to the server. It inserts into the composer:
  1. A file-reference chip holding `fileName`, `startLine`, `endLine` and `content`. `content` is the text of the selected lines extracted from the parsed diff, joined by newlines (`AP/components/DiffViewer/CommentableDiffViewer.tsx:25-94`, `AP/components/DiffViewer/CommentableDiffViewer.tsx:294-311`).
  2. The comment text as plain text after the chip (`AP/components/DiffViewer/CommentableDiffViewer.tsx:312-314`).
  Then the composer is focused and the inline input closes.
- There is no text markup format for the comment. The chip is a structured node. It is displayed as the file's base name with a line label `L{start}` or `L{start}-L{end}`, and its tooltip title is `{fileName}:L{start}` or `{fileName}:L{start}-L{end}` (`AP/components/ChatMessageInput/fileReferenceDisplay.ts:14-29`).
- On send, the chip becomes a content part in document order (`AP/utils/chatInputContent.ts:77-86`):

  ```json
  {"type": "file-reference", "file_name": "<path>", "start_line": 12, "end_line": 18, "content": "<selected lines>"}
  ```

- Multi-line ranges: for a selection on one side the range is normalized to `min..max` on that side. For a selection that crosses from the deletions side to the additions side (split view), only the end point is used as both start and end, because the two line numbers refer to different file versions (`AP/utils/diffCommentSelection.ts:109-129`).
- The chip is appended to the first paragraph of the composer, not at the caret (`AP/components/ChatMessageInput/ChatMessageInput.tsx:1201-1225`).
- Editing and removing pending comments: a pending comment is just a chip plus text in the composer draft. The text is edited like any other text. The chip cannot be edited; it can be removed with its remove button ("Remove {title}") or by deleting it with the keyboard. Tapping the chip ("Open {title}") scrolls the remote diff to that file (`AP/components/ChatMessageInput/FileReferenceChip.tsx:135-156`, `AP/components/ChatMessageInput/FileReferenceChip.tsx:193-204`, `AP/components/ChatMessageInput/FileReferenceNode.tsx:158-174`, `AP/components/DiffViewer/RemoteDiffPanel.tsx:87-104`). Because the chips are part of the editor state, they persist with the draft (section 3.14).
- Only one inline input is open at a time. Switching the remote ref remounts the diff and discards an open input (`AP/components/DiffViewer/CommentableDiffViewer.tsx:205-206`, `AP/components/GitPanel/GitPanel.tsx:505-507`).

### 7.5 "Terminal" tabs

- The built-in "Terminal" tab is shown when the chat has a workspace and a resolved agent and the user has not closed it. Its reconnection token is the chat ID, so the same PTY session is reattached on every visit (`AP/AgentChatPage/AgentChatPageView.tsx:387-400`).
- "New terminal tab": adds a tab with a random UUID reconnection token. If the built-in Terminal was closed, the button reopens it instead of creating "Terminal 2" with no "Terminal" (`AP/AgentChatPage/AgentChatPageView.tsx:459-481`).
- Labels: unlabeled terminals are named by position, "Terminal", "Terminal 2", "Terminal 3", and renumber when one is closed. A terminal opened from a command app keeps the app's name and runs the app's command once when the PTY session is first created (`AP/AgentChatPage/AgentChatPageView.tsx:898-920`, `AP/AgentChatPage/AgentChatPageView.tsx:511-535`, `AP/utils/rightPanelTabs.ts:45-51`).
- A new terminal tab is "pending": the panel opens and the tab becomes active only once the terminal has painted its first output, the connection dropped, or 100 ms passed (`AP/components/TerminalPanel.tsx:20-21`, `AP/components/TerminalPanel.tsx:88-112`, `AP/AgentChatPage/AgentChatPageView.tsx:434-451`).
- A terminal holds its WebSocket only while its tab is active (or pending) and the panel is open. After being hidden it stays attached for 30 s, then disconnects (`AP/components/TerminalPanel.tsx:23-24`, `AP/components/TerminalPanel.tsx:56-87`).

Connection (`site/src/utils/terminal.ts:3-54`):

- URL: `wss://{host}/api/v2/workspaceagents/{workspaceAgentId}/pty` (or `ws://`), on the primary API host or on the workspace proxy's path-app URL when one is configured.
- Query parameters:

| Parameter | Value |
|---|---|
| `reconnect` | The tab's reconnection token (UUID; the chat ID for the built-in tab). |
| `client_session_id` | One ID generated per page visit and shared by every terminal of the chat (`AP/AgentChatPage/AgentChatPageView.tsx:302-305`). |
| `command` | Only for command app tabs: the command to run. |
| `height`, `width` | Initial rows and columns. Falls back to 24 by 80 if the terminal has not been measured yet (`site/src/modules/terminal/WorkspaceTerminal.tsx:442-448`). |
| `container`, `container_user` | Not used by the chat panel. |
| `coder_signed_app_token_23db1dde` | Only when connecting through a workspace proxy base URL: a signed token issued by the reconnecting PTY signed token endpoint. |

- Client to server frames are binary: the UTF-8 bytes of a JSON object (`site/src/modules/terminal/WorkspaceTerminal.tsx:75-77`).
  - Input: `{"data": "<keystrokes>"}` (`site/src/modules/terminal/WorkspaceTerminal.tsx:452-454`).
  - Resize: `{"height": <rows>, "width": <cols>}`. Sent on every terminal resize, once right after open and again after each reconnect (`site/src/modules/terminal/WorkspaceTerminal.tsx:455-468`, `site/src/modules/terminal/WorkspaceTerminal.tsx:491-509`, `site/src/modules/terminal/WorkspaceTerminal.tsx:554-571`).
- Server to client frames are raw terminal output bytes (`binaryType = "arraybuffer"`) written straight to the terminal emulator (`site/src/modules/terminal/WorkspaceTerminal.tsx:510`, `site/src/modules/terminal/WorkspaceTerminal.tsx:542-553`).
- Reconnect uses exponential backoff starting at 1 s (`site/src/modules/terminal/WorkspaceTerminal.tsx:488-490`). On error or close, input is disabled and the status becomes disconnected, which surfaces the shared terminal alerts above the terminal (`site/src/modules/terminal/WorkspaceTerminal.tsx:524-541`, `AP/components/TerminalPanel.tsx:152-156`).
- Links printed in the terminal that point at `localhost` are opened through the port-forward URL (`AP/components/TerminalPanel.tsx:132-140`).
- While a terminal is mounted the client reports workspace usage for app `reconnecting-pty` (`AP/components/TerminalPanel.tsx:123-130`).

### 7.6 "Browser" and port previews

Port preview URL (`site/src/utils/portForward.ts:25-55`, `AP/components/RightPanel/PortPreviewPanel.tsx:14-21`):

- Subdomain: `{port}{s}--{agentName}--{workspaceName}--{ownerUsername}`, where `{s}` is the letter `s` for protocol `https` and empty for `http`.
- URL: `{current page protocol}//{wildcardHost with every * replaced by the subdomain}`. The wildcard host is the preferred workspace proxy's wildcard hostname (`AP/AgentChatPage/AgentChatPageView.tsx:237-239`).
- If the result is not a valid URL the client uses `#`.
- The tab shows the label, an "Open port in new tab" link and the page in an iframe. Unavailable messages: "Port previews require a wildcard access URL.", "Port preview will be available once the workspace agent reconnects." and "The wildcard access URL produced an invalid preview URL. Check the deployment's wildcard access URL configuration." (`AP/components/RightPanel/PortPreviewPanel.tsx:24-84`).
- Port forwarding is offered only when a wildcard host exists and the agent's `display_apps` include `port_forwarding_helper` (`site/src/modules/resources/usePortsData.ts:17-24`).
- The same subdomain rule rewrites `localhost` links in chat messages and terminal output (`site/src/utils/portForward.ts:62-90`).

Workspace app URL, used by the "Browser" tab and app tabs (`site/src/modules/apps/apps.ts:131-168`):

- Subdomain app (the app has `subdomain` and `subdomain_name`, and a wildcard host exists): `{protocol}//{wildcardHost with * replaced by app.subdomain_name}/`.
- Path app: `{pathAppBase}/@{owner}/{workspace}.{agent}/apps/{slug}/`.
- The "Browser" tab embeds the `agent-browser` app of the chat's workspace agent. It stays mounted while inactive so the app keeps its state (`AP/AgentChatPage/AgentChatPageView.tsx:838-851`, `AP/components/RightPanel/AppPanel.tsx:11-20`).
- The iframe allows `clipboard-read; clipboard-write` (`site/src/modules/apps/WorkspaceAppFrame.tsx:166`).
- INFERRED: a native client would load these URLs in a web view that carries the user's session for the app subdomain.

### 7.7 "Desktop"

- Gate: the `chat-virtual-desktop` experiment and a bound workspace (`AP/AgentChatPage/AgentChatPage.tsx:209`, `AP/AgentChatPage/AgentChatPageView.tsx:360-362`).
- Transport: a WebSocket to `/api/experimental/chats/{chat}/stream/desktop` carrying the RFB (VNC) protocol in binary frames, rendered with the noVNC client (`site/src/api/api.ts:104-111`, `AP/hooks/useDesktopConnection.ts:1-3`, `AP/hooks/useDesktopConnection.ts:236-243`).
- Reconnect: delay `min(1000 * 2^attempt, 30000)` ms, at most 10 attempts, a connection counts as stable after 3 s, and a connect attempt times out after 30 s (`AP/hooks/useDesktopConnection.ts:44-47`, `AP/hooks/useDesktopConnection.ts:447-454`).
- Status copy: "Connecting to desktop...", "Desktop disconnected. Reconnecting...", "Initializing desktop...", and when popped out "Desktop is open in a separate window." with "Bring back" (`AP/components/RightPanel/DesktopPanel.tsx:106-116`, `AP/components/RightPanel/DesktopPanel.tsx:182`, `AP/components/RightPanel/DesktopPanel.tsx:191`, `AP/components/RightPanel/DesktopPanel.tsx:214`).
- Stopped workspace: "The workspace is stopped. Start it to reconnect to the desktop." with "Start workspace", or "The workspace is stopped and must be updated to the template's active version to start." with "Update and start" (`AP/components/RightPanel/DesktopWorkspaceState.tsx:86-96`).
- Toolbar "Desktop controls": fit or native scale, and "Detach desktop to new window" (`AP/components/RightPanel/DesktopToolbar.tsx:34`, `AP/components/RightPanel/DesktopToolbar.tsx:90`, `AP/components/RightPanel/DesktopPanel.tsx:66`).
- Clipboard shortcuts are translated for the remote desktop (for example macOS Cmd+C is sent as Ctrl+C). Error copy: "Failed to sync the remote clipboard to your local clipboard." and "Clipboard permission denied. Allow clipboard access in your browser settings to paste." (`AP/hooks/useDesktopConnection.ts:127`, `AP/hooks/useDesktopConnection.ts:295-304`, `AP/hooks/useDesktopConnection.ts:326`).

### 7.8 "Debug"

- Visible in the "Add panel" menu only when `GET /api/v2/chats/config/user-debug-logging` reports `debug_logging_enabled` (`AP/AgentChatPage/AgentChatPage.tsx:197`, `AP/AgentChatPage/AgentChatPage.tsx:210-212`, `AP/AgentChatPage/AgentChatPageView.tsx:366-370`).
- Data: `GET /api/experimental/chats/{chat}/debug/runs` and `GET /api/experimental/chats/{chat}/debug/runs/{run}`, polled every 5 s (30 s after an error), only while the tab is visible (`site/src/api/api.ts:3886-3903`, `site/src/api/queries/chats.ts:2342-2343`, `AP/components/RightPanel/DebugPanel/DebugPanel.tsx:110`).
- Empty state: "No debug runs recorded yet", "Debug logging captures LLM request/response data for each chat turn, title generation, and compaction operation." and "Send a message in this chat to start capturing debug data." Loading: "Loading debug runs..." (`AP/components/RightPanel/DebugPanel/DebugPanel.tsx:150-169`).
- Sends, edits, interrupts, promotes and compactions invalidate the debug runs list (`site/src/api/queries/chats.ts:2428-2432`, `site/src/api/queries/chats.ts:2465-2478`).

---

## 8. Sub-agents and embedded views

### 8.1 Child chats from a parent conversation

- A child chat is an ordinary chat with a parent. It opens on the same route and page, `/agents/{childChatId}` (`AP/utils/navigation.ts:4-10`).
- Ways to reach a child from the parent:
  - The "View agent" link on a sub-agent tool card (section 5.6).
  - The "Subagents" section of the overview card (section 6.7).
  - The chat tree in the sidebar (documented with the chat list).
- Inside the parent transcript a child is represented only by its tool cards: spawn, wait, message and interrupt rows with the child's title, status, prompt and final report (section 5.6). The child's own transcript is not embedded.
- Live child status: the parent's stream carries `status` events with the child's `chat_id`. The parent stores them as overrides and uses them on the cards in the live row (`AP/components/ChatConversation/useChatStore.ts:276-282`, `AP/components/ChatConversation/chatStore.ts:628-640`).
- On the child's page the top bar shows the parent's title as a breadcrumb link back to the parent (`AP/components/ChatTopBar.tsx:262-281`).
- A child chat has no Share button, because sharing is only checked for root chats (`AP/components/ChatTopBar.tsx:132-149`).
- The Summary tab of a child shows "Summary pending agent completion." until its report is stored, and its cost is the whole tree's cost (`AP/components/ChatSummary.tsx:45`, `AP/components/ChatSummary.tsx:76-81`, `AP/components/ChatSummaryPanel.tsx:36-40`).
- Archive actions on the parent consider the children's statuses from the chat list cache, which the watch stream keeps fresh (`AP/AgentsPageLayout.tsx:86-92`, `AP/AgentsPageLayout.tsx:513`).
- New children and their status changes arrive through the chat list watch stream (`created` events with `parent_chat_id` add the child under its parent) (`AP/AgentsPageLayout.tsx:384-406`).

### 8.2 ACP agents

- ACP agent sessions are not chats. Their activity is embedded directly in the `acp_wait_agent` card as a nested transcript (section 5.6). There is nothing to navigate to.

### 8.3 Embedded view

- The same conversation page can be embedded in an iframe at `/agents/{chatId}/embed` (used by the VS Code extension) (`AP/AgentEmbedPage/AgentEmbedPage.tsx:88-92`, `AP/AgentEmbedPage/AgentEmbedPage.tsx:146-151`).
- In embedded mode the top bar hides the back button, the actions menu, the Share button and the panel toggle, and the overview card is not available (`AP/components/ChatTopBar.tsx:227`, `AP/components/ChatTopBar.tsx:214-215`, `AP/components/ChatTopBar.tsx:367`, `AP/components/ChatTopBar.tsx:374`, `AP/AgentChatPage/AgentChatPageView.tsx:251`).
- Host protocol over `postMessage` (`AP/AgentEmbedPage/AgentEmbedPage.tsx:24-70`, `AP/AgentEmbedPage/AgentEmbedPage.tsx:148-162`, `AP/AgentEmbedPage/AgentEmbedPage.tsx:203-205`):
  - Host to page: `{type: "coder:vscode-auth-bootstrap", payload: {token}}` supplies the session token. `{type: "coder:set-theme", payload: {theme}}` changes the theme.
  - Page to host: `{type: "coder:chat-ready"}` once the newest messages have loaded, and `{type: "coder:navigate", payload: {url}}` for any navigation that would leave the embed route (the navigation itself is blocked).
- This is relevant to iOS only as evidence that the conversation view is designed to work without the surrounding list UI.

---

## 9. Notifications and attention

### 9.1 Completion sound

- A chime plays when a root chat's status changes from `running` to `waiting` or `paused`, as reported by a `status_change` event on the chat list watch stream. Sub-agent chats never chime (`AP/AgentsPageLayout.tsx:127-131`, `AP/AgentsPageLayout.tsx:342-353`, `AP/utils/chime.ts:120-136`).
- It is suppressed when the user is looking at that chat: the document is visible and the chat is the open one (`AP/utils/chime.ts:138-142`).
- It is off by default. The preference is `localStorage["agents.chime-on-completion"]` (`AP/utils/chime.ts:4-14`).
- Sound: `/chime.mp3` at volume 0.5 (`AP/utils/chime.ts:39-48`).
- With several tabs open only one plays, using a Web Lock named `coder-agent-chime:{chatId}` held for 2 s (`AP/utils/chime.ts:73`, `AP/utils/chime.ts:86-112`).
- The toggle button ("Enable completion sound" and "Disable completion sound") is on the new-chat page header, not on the conversation page (`AP/components/ChimeButton.tsx:25-39`, `AP/AgentCreatePage/AgentCreatePage.tsx:461`).
- There is no sound for `requires_action` or `error`: the chime requires a completed-turn status (`AP/utils/chime.ts:130-132`).

### 9.2 Browser notifications

- NOT FOUND: any use of the page-level `Notification` API under `AP/` (searched for `new Notification`, `showNotification`, `setAppBadge`).
- Notifications are web push only. The subscribe toggle ("Enable notifications" and "Disable notifications") is on the new-chat page header (`AP/components/WebPushButton.tsx:32-49`, `AP/AgentCreatePage/AgentCreatePage.tsx:462`). The service worker shows the notification and opens or focuses the chat when it is tapped (`site/src/serviceWorker.ts:57-76`, `site/src/serviceWorker.ts:141`).
- When Safari opens a standalone window directly on a chat for a notification, the page first makes the chat list the first history entry and then opens the chat on top, so the back swipe returns to the list (`AP/utils/notificationWindow.ts:30-72`, `AP/utils/notificationWindow.ts:74-107`). The native equivalent is: opening a chat from a notification pushes it onto the list, not replacing the root.

### 9.3 Document title and favicon

- The title is static per chat: `pageTitle(chatTitle, "Agents")` (`AP/AgentChatPage/AgentChatPage.tsx:810-812`).
- NOT FOUND: title or favicon changes when a chat finishes or needs attention (searched `AP/` for `favicon` and `document.title`; the only `favicon` hits are web search source icons).
- While the Agents pages are mounted the page injects PWA metadata and sets the web app title to "Agents" (`AP/hooks/useAgentsPWA.ts:14-47`).

### 9.4 Read and unread

- The server marks a chat read for its owner when the chat stream WebSocket connects and again when it disconnects. It moves the read cursor to the latest assistant message. Streams opened by someone other than the owner do not change it (`coderd/exp_chats.go:3895-3931`, `coderd/exp_chats.go:4075-4081`).
- The client sends no request to mark a chat read when it is opened or while messages arrive. The disconnect-time update is what covers messages received while the chat was open.
- Client side, when the open chat changes the page clears `has_unread` for that chat in the cached chat lists straight away and then refetches the lists and searches. This avoids a stale unread dot, because the list is not otherwise refetched until window focus (`AP/AgentsPageLayout.tsx:308-328`).
- Manual toggles "Mark as read" and "Mark as unread" call `PATCH /api/v2/chats/{chat}` with `{"read": true}` or `{"read": false}`, optimistic with rollback (`site/src/api/queries/chats.ts:2107-2163`).
- INFERRED: a native client that keeps the same stream open and close behaviour gets the same read semantics for free. A client that keeps a stream open in the background would keep marking the chat read on disconnect, so it should close the stream when the conversation is not on screen.

---

## 10. Keyboard shortcuts

"Mod" is Cmd on macOS and Ctrl elsewhere unless noted.

Global on the Agents pages (`AP/hooks/useAgentsPageKeybindings.ts:4-48`):

| Keys | Action |
|---|---|
| Mod+N | New agent (navigate to `/agents`). |
| Mod+K | Toggle chat search. |
| Mod+, | Open settings. |

These require no Alt and no Shift.

Composer:

| Keys | Action | Citation |
|---|---|---|
| Enter | Send, when the preference is `enter` and the pointer is not coarse. Otherwise a newline. | `AP/components/ChatMessageInput/ChatMessageInput.tsx:384-420` |
| Shift+Enter | Newline. | `AP/components/ChatMessageInput/ChatMessageInput.tsx:400-415` |
| Cmd or Ctrl+Enter | Send. While the agent is busy and Enter sends, this is "Send after turn". | `AP/components/ChatMessageInput/ChatMessageInput.tsx:390-399`, `AP/components/AgentChatSendButton.tsx:61-66` |
| Option or Alt+Enter | "Send after turn" while the agent is busy and Enter does not send. | `AP/components/ChatMessageInput/ChatMessageInput.tsx:394`, `AP/components/AgentChatSendButton.tsx:67-71` |
| Enter on an empty composer | Promote the first "After turn" queued message (section 3.3). | `AP/components/AgentChatInput.tsx:788-802` |
| Escape | Cancel the message edit, else interrupt the running agent. Inside the prompt cycle it restores the draft. In the skills menu it closes the menu. | `AP/components/AgentChatInput.tsx:851-878`, `AP/components/ChatMessageInput/SkillsTriggerPlugin.tsx:186` |
| ArrowUp, ArrowDown | Cycle previous prompts when the composer is empty (section 3.15). In the skills menu, move the highlight. | `AP/components/AgentChatInput.tsx:889-945`, `AP/components/ChatMessageInput/SkillsTriggerPlugin.tsx:206-216` |
| Enter or Tab in the skills menu | Insert the highlighted item. | `AP/components/ChatMessageInput/SkillsTriggerPlugin.tsx:147-185` |
| `/` | Open the skills and commands menu. | `AP/utils/skills.ts:87-99` |
| Cmd or Ctrl+Shift+V | Paste as inline text, bypassing the large-paste-to-attachment conversion. | `AP/components/ChatMessageInput/ChatMessageInput.tsx:205-227` |

Transcript and panels:

| Keys | Action | Citation |
|---|---|---|
| ArrowUp, ArrowDown, PageUp, PageDown, Home, End, Space in the transcript | Scroll, and release follow-bottom. | `site/src/vendor/message-scroller/types.ts:28-37` |
| Enter in an inline diff comment | Add the comment to the chat. Shift+Enter is a newline, Escape cancels. | `AP/components/DiffViewer/CommentableDiffViewer.tsx:126-139` |
| Enter in a question card | Next question, or Submit on the last one (form submit). | `AP/components/ChatElements/tools/AskUserQuestionTool.tsx:519-531` |
| Ctrl or Cmd+0 | Desktop tab: fit scale. | `AP/hooks/useZoomShortcuts.ts:10-18` |
| Ctrl or Cmd+1 | Desktop tab: native scale. | `AP/hooks/useZoomShortcuts.ts:10-18` |

NOT FOUND: keyboard shortcuts for toggling the right panel, switching tabs, stopping the agent outside the composer, or jumping to the latest message (searched `AP/` for `keydown` and `onKeyDown` handlers; the files that register them are the composer, the skills plugin, the diff comment input, the search dialog, the sidebar resize frame, the desktop hooks and the global keybindings hook).

---

## 11. Error and empty states

| Situation | Copy and behaviour | Citation |
|---|---|---|
| Missing chat ID in the route, chat record 404, or no chat data | Top bar with no chat and centred text "Chat not found". | `AP/AgentChatPage/AgentChatPage.tsx:835-851`, `AP/AgentChatPage/AgentChatPage.tsx:924-928`, `AP/AgentChatPage/AgentChatPageView.tsx:1054-1068` |
| Chat record or newest messages failed to load (not 404) | Heading "Failed to load chat", the API error message or "The chat could not be loaded.", an optional detail line, and a "Try again" button that refetches whichever load failed. | `AP/AgentChatPage/AgentChatPageErrorView.tsx:25-42`, `AP/AgentChatPage/AgentChatPage.tsx:839-847` |
| Empty transcript, idle | "Start a conversation with your agent." | `AP/components/ChatConversation/LiveStreamTail.tsx:20-23` |
| Older history fetch failed | "Retry loading earlier messages" button. | `AP/components/ChatMessageScroller.tsx:89-101` |
| Stream message could not be parsed | Failure row with "Failed to parse a chat stream update. Reconnecting." and an automatic reconnect. | `AP/components/ChatConversation/useChatStore.ts:228-239` |
| Turn failed | Failure row titled by error kind (section 2.10). Fallback message "Chat processing failed." | `AP/components/ChatConversation/useChatStore.ts:366-370`, `AP/components/ChatConversation/chatStatusHelpers.ts:26-58` |
| Send, edit or promote rejected | Failure row with the API message or "An unexpected error occurred."; the draft is restored. | `AP/AgentChatPage/AgentChatPage.tsx:530-553`, `AP/hooks/useConversationEditingState.ts:428-450` |
| Stream dropped mid-turn | "Reconnecting" callout with "Chat stream disconnected. Reconnecting…" | `AP/components/ChatConversation/liveStatusModel.ts:10-11` |
| Provider retry | Retry callout with "Retrying in {s}s" and "Attempt {n}". | `AP/components/ChatConversation/ChatStatusCallout.tsx:70-82` |
| Queued for capacity | Warning under the transcript (section 2.8). | `AP/components/ChatConversation/QueuedForCapacityCallout.tsx:71-77` |
| Archived chat | Banner "This agent has been archived and is read-only." and no composer. | `AP/AgentChatPage/AgentChatPageView.tsx:638-643`, `AP/AgentChatPage/AgentChatPageView.tsx:706` |
| Viewer is not the owner | Read-only composer with "This chat is owned by {owner}. It is read-only." The owner label is the owner's name, else "@{username}", else "another user". Editing and queue actions are unavailable. | `AP/components/ReadOnlyChatComposer.tsx:89-92`, `AP/components/ReadOnlyChatComposer.tsx:140`, `AP/AgentChatPage/AgentChatPageView.tsx:592-594`, `AP/components/ChatPageContent.tsx:733-759` |
| No usable model | Composer disabled, model selector placeholder per section 3.1, warning strip per section 3.9, setup notice per section 3.16. | `AP/AgentChatPage/AgentChatPage.tsx:512-517` |
| AI Gateway disabled | Composer disabled, the chat stream is not opened, notice "AI Gateway is disabled. Enable it in your deployment config to chat with Coder Agents." | `AP/AgentChatPage/AgentChatPage.tsx:390`, `AP/AgentChatPage/AgentChatPage.tsx:512-517`, `AP/components/ChatConversation/useChatStore.ts:152-154`, `AP/components/AgentSetupNotice.tsx:66-72` |
| Uploads still running on send | Toast "Wait for file uploads to finish before sending." | `AP/components/ChatPageContent.tsx:768-771` |
| Unsupported or unroutable file | Toasts in section 3.6. | `AP/components/AgentChatInput.tsx:631-643` |
| Upload failed | Error chip with the API message and detail, or "Upload failed". | `AP/utils/fileAttachmentLimits.ts:19-27`, `AP/components/AttachmentPreview.tsx:205-212` |
| Attachment gone | "Image expired", "Attachment expired", "Image failed to load", "Attachment failed to load". | `AP/components/ChatConversation/AttachmentBlocks.tsx:207-214` |
| Queued message races | "Queued message was already sent or removed." | `AP/AgentChatPage/AgentChatPage.tsx:123-126` |
| Queue permission check failed | Error alert with "Retry queue permissions". | `AP/components/ChatPageContent.tsx:938-954` |
| Plan mode or workspace update failed | Toasts "Failed to update plan mode." and "Failed to update workspace." | `AP/AgentChatPage/AgentChatPage.tsx:361`, `AP/AgentChatPage/AgentChatPage.tsx:373` |
| `/compact` or `/clear` failed | Toasts "Failed to compact chat." and "Failed to clear chat." | `AP/components/ChatConversation/submitChatTurn.ts:179`, `AP/components/ChatConversation/submitChatTurn.ts:188` |
| Voice input failed | "Mic access denied" or "Voice input failed". | `AP/components/AgentChatInput.tsx:1413-1415` |
| Git tab with no git | "Git is not set up for this chat." and related states (section 7.4). | `AP/components/GitPanel/GitPanel.tsx:89-94`, `AP/components/GitPanel/GitPanel.tsx:697-705` |
| Git refresh while disconnected | Toast "Unable to refresh git status." with "Connection lost. Reconnecting…" | `AP/components/GitPanel/GitPanel.tsx:300-305` |
| Summary tab | "No summary yet.", "Summary pending agent completion.", "No attachments yet.", "Failed to get attachments", cost "Unavailable". | `AP/components/ChatSummary.tsx:45`, `AP/components/ChatSummary.tsx:61`, `AP/components/ChatAttachments.tsx:93`, `AP/components/AttachmentsErrorAlert.tsx:22` |
| Port preview unavailable | Three messages in section 7.6. | `AP/components/RightPanel/PortPreviewPanel.tsx:74-83` |
| Debug tab empty | "No debug runs recorded yet" (section 7.8). | `AP/components/RightPanel/DebugPanel/DebugPanel.tsx:160-167` |
| Tool card failed with no message | Tooltip "Tool call failed", or the per-tool fallbacks in section 5.2. | `AP/components/ChatElements/tools/ToolCall.tsx:311` |
| Access to Coder Agents revoked | Alert titled "Permission required" with "You don't have permission to use Coder Agents. Your existing chats are kept and reappear when your access is restored. Contact your Coder administrator, then refresh this page.", a "Refresh" button and "View docs". INFERRED: shown by the surrounding pages rather than by the conversation view itself; it was not traced to a call site on this route. | `AP/components/ChatAccessDeniedAlert.tsx:11-30` |

---

## 12. Things looked for and not found

- A visible "Jump to latest" label. The control exists as an icon button named "Scroll to bottom" (section 1.6).
- Per-message timestamps (section 4.9).
- Multi-select in `ask_user_question` (section 5.7).
- A web client path that submits dynamic tool results or reacts to `action_required` (section 2.9).
- Inline title editing in the top bar (section 6.1).
- A workspace pill in the top bar. It lives in the composer (section 6.2).
- "AI spend" in the composer. It lives in the sidebar footer (section 3.12).
- A markup text format for inline diff comments. Comments become structured `file-reference` parts (section 7.4).
- Favicon or title changes on completion, and page-level browser notifications (sections 9.2 and 9.3).
- Shortcuts for the right panel, tabs or scroll-to-bottom (section 10).
- A rendering path for the `hook-context` part type (section 4.2).
