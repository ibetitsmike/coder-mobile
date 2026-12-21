# Instructions for the implementing agent

You are building a native iOS client for Coder Agents from this package. Read
this file fully before writing code.

## Ground rules

1. **The web frontend is the specification.** For every interaction you
   implement, find the web code that performs it (documents 03 to 08 cite the
   file and line) and make the same request with the same body, then apply the
   same cache invalidation or optimistic update. Do not design new behaviour.
2. **Never invent an endpoint, field, enum value, scope or string.** If a
   document does not answer your question, read the source at the pinned
   commit. If the source does not answer it, stop and record the question in
   your hand-back notes. A guess that happens to compile is worse than a gap.
3. **Verify before you rely.** Documents 03 to 08 were produced by reading the
   source and can contain errors. Before implementing an endpoint, open the
   cited file and confirm method, path, parameters and types. Anything marked
   `INFERRED` must be verified. Anything marked `NOT FOUND` is an open
   question, not permission to improvise.
4. **Use native components.** Document 09 maps every element of the design to
   a system component. If you are about to write a custom control, check that
   table first. The complete list of permitted custom views is in that
   document. No hand-rolled tab bars, navigation bars, sheets, menus, toggles,
   pickers or glass effects.
5. **Behaviour from the web, layout from the design.** When they seem to
   conflict, see document 12. If the conflict is not listed, the web wins for
   data and behaviour, the design wins for layout, and you record the conflict.
6. **Tolerate the future.** Every enum decodes unknown values. Unknown tools,
   message parts and stream events render as generic fallbacks. The app must
   keep working against a server newer than the pin.
7. **Secrets.** Tokens live only in the Keychain. Never log tokens, message
   content, file content or terminal output. Never add a setting that weakens
   TLS validation.
8. **Do not solve server gaps in the client.** Document 12 lists what the
   server does not provide. Do not work around those with polling loops,
   scraping, or by borrowing browser session cookies. Build the feature up to
   the gap and stop.

## Source precedence

When two sources disagree, the higher one wins:

1. coder/coder at the pinned commit (`README.md` states the commit).
2. Documents 03 to 08.
3. `reference/types/*.ts` (verbatim extracts, same authority as 1).
4. Design (`design/`, documents 09 to 11) for layout and visuals only.
5. Documents 02, 13, 14 (recommendations).

## Before you start

Confirm with the product owner, or record as assumptions, the items under
"Decisions needed before coding" in document 12. The ones that block the first
milestones are: where the app's repository lives, the bundle identifier and
redirect URI scheme, the minimum iOS version, and whether the target
deployments have the OAuth2 provider enabled.

You need access to:

- A checkout of coder/coder at the pinned commit.
- A development deployment to test against (`./scripts/develop.sh` in
  coder/coder), started with the OAuth2 provider enabled as described in
  document 03.

## Build order

Follow the milestones in document 01. Do not start a milestone until the one
it depends on meets its definition of done.

| Milestone | Read first | Done when |
|---|---|---|
| M0 Skeleton | 02, 09 | Packages build. Design tokens, fonts and status glyphs exist in `DesignKit`. Models for chats, messages and workspaces decode fixtures. Request builders have golden tests. |
| M1 Onboarding and auth | 03, 10 (screens 01 to 06) | A user can enter a URL, pass the capability check, sign in, see their identity, sign out with revocation, and switch between two saved deployments. Token refresh is single-flight and tested. Every error in document 03's error table has a screen state. |
| M2 Agents list | 04, 05, 06 | List loads, sections and grouping match the web, the watch stream updates rows live, unread and status rules match, pull to refresh works, sub-agents nest. |
| M3 Conversation read path | 05, 07 | History paginates, the stream reducer passes replay tests, every tool in the tool table renders, reconnect resumes without duplicates. |
| M4 Composer | 07 | Send, send during turn, send after turn, queue edit, delete and promote, interrupt, attachments, model selection, plan first, question answers and plan approval produce requests identical to the web's. The software keyboard's Return key never sends. |
| M5 Chat actions | 06 | Every action in the web's menu exists with the same enablement rules, confirmations and optimistic updates. Sharing works. Search and filters match. |
| M6 Right panel | 07, 11 | Git views, diff viewer, line comments inserted into the composer in the web's exact format, Commit inserts the web's exact text. Sheet on compact, sidebar on regular. |
| M7 Workspaces | 08 | List with filter, status and badges; start, stop, restart, update, cancel and retry send the web's requests; detail stays live; build log streams. |
| M8 Projects and settings | 06 | Project list, page, create and edit, instructions, skills, access. Each user settings section reads and writes the web's endpoints. |
| M9 Terminal | 08 | PTY session connects, input, resize and reconnect work, extra keys row present. |
| M10 Regular layout polish | 11 | Fold and unfold cases in document 11 pass. Hardware keyboard shortcuts work. |

## How to implement one feature

1. Read its section in document 10 and look at the screen PNGs.
2. Read the behaviour section it links to (06, 07 or 08) and the endpoint
   sections (03, 04, 05).
3. Open the cited web files and confirm.
4. Write the request builder and its golden test.
5. Write the cache declaration (keys, invalidations, optimistic update) and
   its test.
6. Build the view from native components.
7. Add loading, empty, error and permission states.
8. Check compact and regular layouts, VoiceOver, Dynamic Type.
9. In the pull request description, list the web files mirrored.

## Strings

Copy user-facing strings verbatim from the web (documents 06, 07 and 08 quote
them). Keep them in a string catalog keyed by a stable identifier. Do not
reword, even to fit: adjust layout instead. The onboarding and device-only
screens have no web equivalent; their copy is in the design files and document
10 and follows the Coder voice (direct, technical, second person, no emoji,
Title Case for headings and buttons, sentence case for body).

## What to hand back

At the end of each milestone, write a short note containing:

- What was implemented and the web files it mirrors.
- Any place the source contradicted a document in this package (so the
  document can be corrected).
- Any `INFERRED` or `NOT FOUND` item you resolved, with the citation.
- Open questions for the product owner.
- Deviations from the web that you had to make, to be added to document 12.

## Things that look optional and are not

- The onboarding capability check. Deployments without the OAuth2 provider
  enabled are common; the user must be told what to ask their administrator.
- Unknown-value tolerance in every enum.
- Resume parameters on stream reconnect. Without them messages duplicate.
- Namespacing device preferences by deployment and user.
- The unread count badge when the chat list is hidden on the opened Duo.
- Opening a chat stream only while its conversation is on screen. Connecting
  and disconnecting marks the chat read on the server.
- One OAuth2 client registration per app install. The server keeps one token
  per client and user, so a shared client ID signs the user's other device
  out.
- Sign out revoking the token on the server.
