# 01. Product brief

## What this is

A native iOS app for Coder Agents and basic workspace management. It is a
shell client: it connects to a Coder deployment that already exists, signs the
user in through that deployment's own OAuth2 server, and then talks to the same
HTTP and WebSocket API the web dashboard talks to.

The app owns no business logic. Everything the user sees is state held by the
deployment. If the app is deleted and reinstalled, nothing is lost except the
sign-in and a few device preferences.

## The five rules

1. **Shell client.** The user types a deployment URL. The app discovers the
   deployment's OAuth2 server, signs in with the authorization code flow and
   PKCE in the system browser sheet, and stores tokens in the Keychain. The app
   never sees a password and ships no deployment-specific configuration.
2. **Mimic the web frontend.** Every client interaction makes the same request
   the current web frontend makes: same endpoint, same body, same follow-up
   refetch or optimistic update, same user-facing strings where a string
   exists. The web source at the pinned commit is the specification. Documents
   03 to 08 are a reading of that source with file and line citations.
3. **Native components first.** Anything iOS already provides is the system
   component: Liquid Glass tab bar and toolbar buttons, inset grouped lists,
   segmented pickers, sheets with detents, context menus, swipe actions,
   switches, forms, confirmation dialogs, share sheet. Coder's brand is carried
   by color, type, the logo and content, never by custom chrome.
4. **Hand off what does not fit a phone.** Flows that need template
   parameters, admin rights or a large screen open the dashboard in the system
   browser. The app does not half-implement them.
5. **Degrade by capability, not by version guesswork.** Features are shown when
   the deployment reports them (build info, experiments, permission checks,
   presence of an endpoint), and hidden with an explanation when it does not.

## Who uses it and for what

A developer or platform engineer who already uses Coder Agents on the web and
is away from the desk. The jobs, in priority order:

1. See which agents are working, which finished, and which have something
   new to read.
2. Answer an agent's question or approve its plan.
3. Read what an agent did: messages, commands, file edits, the diff.
4. Steer: send a follow-up, queue a message, interrupt, comment on diff lines.
5. Start an agent on a new task from a project.
6. Check a workspace and start, stop or restart it.

## Scope

### In scope for version 1

| Area | Included |
|---|---|
| Onboarding | Deployment URL entry, reachability and capability check, OAuth2 sign-in, notification and Face ID opt-in, multiple saved deployments, sign out with token revocation |
| Agents list | Sections (Pinned, Projects, Shared with you, Chats), grouping, filters, search, unread state, sub-agent nesting, archived chats |
| Chat actions | Mark read or unread, pin, rename with generated title, move to project, share, copy ID and branch, open pull request, archive, archive and delete workspace |
| Conversation | History, live stream, tool cards, thinking, plans, questions, queued messages, interrupt, attachments, model selection, plan first, skills menu, MCP selection, context usage |
| Right panel | Git (working, branch, pull request views), diff viewer with line comments, Commit, Terminal |
| Projects | List, project page, create and edit, instructions, skills, access |
| Settings | Account and deployment, the user-level Agents settings sections, device settings |
| Workspaces | List, filter, status, start, stop, restart, update, cancel build, retry build, detail, build log, schedule extension, apps and ports |
| Form factors | iPhone, iPhone Duo closed, iPhone Duo opened |

### Deferred (designed for, not required in version 1)

| Item | Why deferred |
|---|---|
| Right panel "Browser", "Desktop", port previews in-app | Need embedded web views and a VNC client. Version 1 opens them in the system browser. |
| Right panel "Summary" tab content | Drawn only as a tab. Its content is specified in document 07 from the web source; no visual design exists yet. |
| Right panel "Debug" | Developer feature behind a debug setting. |
| Push notifications | The deployment has no push delivery today. See document 12. |
| Voice input | Use the system keyboard dictation in version 1. |
| iPad and Mac Catalyst | The opened Duo layout is the basis for both. |

### Out of scope (hand off to the dashboard)

Admin AI settings (providers, models, spend, governance), template authoring,
creating a workspace when the template needs parameters, workspace settings,
change version, duplicate, delete workspace, audit, users and groups.

## Milestones

Each milestone is shippable to internal testers and has a definition of done in
`AGENTS.md`.

| # | Milestone | Depends on |
|---|---|---|
| M0 | Project skeleton, design kit, API client, models with fixture tests | none |
| M1 | Onboarding and OAuth2, bootstrap, account switching, sign out | M0 |
| M2 | Agents list (read only) with live updates | M1 |
| M3 | Conversation: history, stream, rendering of all message parts and tools | M2 |
| M4 | Composer: send, queue, steer, interrupt, attachments, model, plan first, question answers | M3 |
| M5 | Chat actions, sharing, search, filters | M2 |
| M6 | Right panel: Git, diff viewer, line comments, Commit | M4 |
| M7 | Workspaces list, actions, detail, build log | M1 |
| M8 | Projects and settings | M5 |
| M9 | Terminal | M6, M7 |
| M10 | iPhone Duo opened layout and keyboard support polish | M6, M7 |
| M11 | Notifications | backend work, see document 12 |

## Success criteria

- A user who knows the web product finds every list section, status, label and
  action where they expect it and with the same wording.
- A network trace of the app performing an interaction matches a trace of the
  web dashboard performing the same interaction, apart from the auth header and
  the documented deviations in document 12.
- No custom control exists where a system control would do.
- The app is usable with VoiceOver, Dynamic Type up to the largest
  accessibility size, and a hardware keyboard.
