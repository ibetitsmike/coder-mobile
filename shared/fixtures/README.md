# Captured fixtures

Anonymized captures of real responses from a Coder deployment
(`v2.39.4-devel`, newer than the handoff pin), taken with an OAuth2 access
token obtained through dynamic client registration and PKCE. Free text such
as titles, message text, tool arguments and results is replaced with
`[redacted N chars]`; emails are `user@example.com`; user, workspace,
template, project and model names are synthetic. Identifiers and timestamps use
consistent sample values so related responses still refer to the same records. The probe
client was deleted afterwards.

| File | HTTP status |
|---|---|
| `appearance/captured-local.json` | 200 |
| `authcheck-createChat/captured-local.json` | 200 |
| `buildinfo/captured-local.json` | 200 |
| `chat-cost/captured-local-priced.json` | 200 |
| `chat-cost/captured-local-unpriced.json` | 200 |
| `chat-messages/no-children.json` | 200 |
| `chat/no-children.json` | 200 |
| `chat-messages/with-children.json` | 200 |
| `chat/with-children.json` | 200 |
| `chat-messages/with-diff-status.json` | 200 |
| `chat/with-diff-status.json` | 200 |
| `chats-limit50/captured-local.json` | 200 |
| `chat-models/captured-local.json` | 200 |
| `chat-projects/captured-local.json` | 200 |
| `chat-watch/created.json` | WebSocket frame |
| `chat-watch/deleted.json` | WebSocket frame |
| `chat-watch/status_change.json` | WebSocket frame |
| `chat-watch/summary_change.json` | WebSocket frame |
| `chat-watch/title_change.json` | WebSocket frame |
| `chats-sidebar-default/captured-local.json` | 200 |
| `entitlements/captured-local.json` | 200 |
| `experiments/captured-local.json` | 200 |
| `oauth2-register/captured-local.json` | 201 |
| `organizations/captured-local.json` | 200 |
| `users-me/captured-local.json` | 200 |
| `well-known-oauth-authorization-server/captured-local.json` | 200 |
| `workspace-detail/captured-local.json` | 200 |
| `workspaces-owner-me/captured-local.json` | 200 |

## M2 captures

Captured later the same day with an admin session token, same redaction, and
empty strings left empty. Sources: `GET /api/experimental/chats/projects`,
`GET /api/v2/organizations/{default}/chats/models`,
`GET /api/v2/chats?limit=50&offset=0&q=archived:false source:created_by_me`,
and the first frame of each kind from `GET /api/v2/chats/watch` while one
throwaway chat was created with a one-line prompt (GLM default model), retitled
with `PATCH {title}`, archived, unarchived and archived again. `created` fired
on create and on unarchive, `deleted` on each archive, `status_change` once
(`running` to `waiting`), `summary_change` right after it. No `title_change`
fired for the fallback title at create; the fixture is from the `PATCH`.
`diff_status_change`, `chat_summary_change`, `action_required`,
`context_dirty` and `project_change` were not triggered; write those from
`reference/types`.

## M3 captures

Chat stream frames from `GET /api/v2/chats/{id}/stream?snapshot_version=N`,
saved as a JSON array of frames in arrival order (each frame is the array the
server sent). Captured on one new chat attached to a throwaway workspace with
the GLM default model; the chat was archived afterwards. Prompts and workspace
output were written for the capture, so text, tool args and tool results are
not redacted. Only emails and token-shaped strings would be scrubbed (none found).

| File | Content |
|---|---|
| `chat-stream/turn-text.page.json` | `GET /messages?limit=50` before the first turn (empty chat, `snapshot_version` present) |
| `chat-stream/turn-text.json` | stream opened on the idle chat, then one text answer with reasoning, until `status` `waiting` (11 frames) |
| `chat-stream/turn-tools.page.json` | newest page before the second turn (`snapshot_version` 7) |
| `chat-stream/turn-tools.json` | turn with `execute`, `read_file` and `edit_files` calls and results, `args_delta` parts, then a short text (40 frames) |
| `chat-stream/reconnect.json` | a second socket opened about 12 s into the tools turn with the pre-turn `snapshot_version` 7: replay `message` events with `snapshot_version`, `status`, `preview_reset`, then live parts to the end (38 frames) |
| `chat-messages/older-page.json` | `before_id` page (50 messages, `has_more` true) of a long real chat, string values redacted as above, empty strings kept |

Not captured: a turn with an `error` or `retry` event; write those from
`reference/types`.

## Calls inside a `bash` call

`chat-nested-calls/` is written by hand, not captured. The shapes follow
`site/src/testHelpers/forkNestedCalls.ts` and `codersdk/fork_chat_nested_calls.go`
in ibetitsmike/coder (`4c3dc3a5c3`), and the rules are in `DECISIONS.md` O17.

- `cases.json`: one short chat for each rule. `messages` is the history, oldest
  first, and `nested_calls` is what the journal has for it. `reads` lists the
  assistant messages whose calls the app asks for. `expected` has the open
  question or plan and the IDs that are answered or closed. `reply` is the text
  to send when the user picks the top level `answer`, or null when the app must
  not send one.
- `cards.json`: one journal entry for each rule about the cards inside a `bash`
  card. `bash` is the result of the `bash` call, and `expected` is the card: its
  tool, input and result, and the quiet lines below it. `server` is the MCP
  server's ID.
- `page-1.json` and `page-2.json`: two pages of one snapshot.

## Hidden characters

`hidden-characters/cases.json` is written by hand, not captured. It has the
cases of the rule for hidden characters (`DECISIONS.md` P100): `text`, the
UTF-16 offsets where a hidden character starts (`hidden`), what a diff, a code
block or a path shows (`shown`, one replacement character for each UTF-16
unit, so all offsets stay), and what is left of a text that came from another
app or a link (`shared`).
A byte order mark at the start counts as the start of a file here. In the text
of a link and in inline code it is hidden there too.

## docs/12 "First thing to do" result

| Check | Result |
|---|---|
| G1 buildinfo.oauth2_provider | `True` |
| G2 registration_endpoint present | `True` |
| DCR status | `201` |
| DCR has client_secret | `False` |
| authorize POST status | `302` |
| callback scheme ok | `True` |
| state echoed | `True` |
| token exchange status | `200` |
| token scope | `coder:all` |
| expires_in | `86399` |
| users-me | `200` |
| organizations | `200` |
| experiments | `200` |
| entitlements | `200` |
| appearance | `200` |
| authcheck-createChat | `200` |
| G3 createChat with coder:all | `{'createChat': True}` |
| chats-limit50 | `200` |
| workspaces-owner-me | `200` |
| chat count | `21` |
| diff_status sample keys | `['additions', 'changed_files', 'changes_requested', 'chat_id', 'deletions', 'pull_request_draft', 'pull_request_title']` |
| chat with-children | `200` |
| messages with-children | `200` |
| chat with-diff-status | `200` |
| messages with-diff-status | `200` |
| chat no-children | `200` |
| messages no-children | `200` |
| workspace detail | `200` |
| 404 status | `404` |
| 401 status | `401` |
| G6 query token status | `401` |
| G6 message | `OAuth2 access token in the URL query string was ignored.` |
| G15 watch WS (header, no Origin) | `connected` |
| watch first frame | `none within 8s (ok)` |
| authorize POST status | `302` |
| callback scheme ok | `True` |
| state echoed | `True` |
| token exchange status | `200` |
| token scope | `coder:all` |
| expires_in | `86399` |
| G4 first token after second exchange | `401` |
| refresh status | `200` |
| G5 old access after refresh | `401` |
| G5 old refresh reuse | `400` |
| new access works | `200` |
| revoke status | `200` |
| access after revoke | `401` |
| delete client (RFC 7592) | `204` |
