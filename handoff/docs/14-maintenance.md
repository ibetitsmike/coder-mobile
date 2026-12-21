# 14. Maintenance: staying in step with the web frontend

The app has no specification of its own for behaviour. Its specification is
the web frontend and server in coder/coder. This document explains how to keep
the two aligned over years.

## The pin

Everything in this package was read at:

```
repository  github.com/coder/coder
commit      5f61a045ab6c50b93603b520fea62f2911ac232a
date        2026-11-19
```

The app repository should record its own pin in a file (for example
`CONTRACT_PIN`) holding the coder/coder commit its contract tests and fixtures
were last verified against. Moving the pin is a deliberate, reviewed change.

## Where the truth lives

| Topic | Source of truth in coder/coder |
|---|---|
| Wire types | `codersdk/*.go`, generated into `site/src/api/typesGenerated.ts` |
| Chat types and client | `codersdk/chats.go` |
| REST calls the web makes | `site/src/api/api.ts` |
| Query keys, invalidation, optimistic updates | `site/src/api/queries/chats.ts`, `site/src/api/queries/workspaces*.ts` |
| Agents UI behaviour | `site/src/pages/AgentsPage/**` |
| Chat stream semantics | `coderd/x/chatd/ARCHITECTURE.md` |
| Server routes and middleware | `coderd/coderd.go` and the handler files it mounts |
| OAuth2 provider | `coderd/oauth2provider/**`, `codersdk/oauth2*.go`, `site/static/oauth2allow.html` |
| Request authentication | `coderd/httpmw/apikey.go` |
| Workspaces UI | `site/src/pages/WorkspacesPage/**`, `site/src/pages/WorkspacePage/**`, `site/src/utils/workspace.tsx` |
| Experiments and feature gates | `codersdk/deployment.go` (experiment names), the navbar gating code |

Documents 03 to 08 cite exact files and lines at the pin. When a document and
the source disagree, the source wins and the document is corrected.

## Drift check

Run weekly, and before moving the pin:

```bash
git -C coder diff --stat <pin>..origin/main -- \
  codersdk/chats.go codersdk/oauth2*.go codersdk/workspaces.go \
  codersdk/workspacebuilds.go codersdk/workspaceagents.go \
  site/src/api/api.ts site/src/api/queries/chats.ts \
  site/src/pages/AgentsPage coderd/x/chatd/ARCHITECTURE.md \
  coderd/oauth2provider site/src/pages/WorkspacesPage \
  site/src/pages/WorkspacePage site/src/utils/workspace.tsx
```

Then regenerate the type subsets and diff them against the committed copies:

```bash
python3 tools/extract_types.py coder/site/src/api/typesGenerated.ts reference/types <new-commit>
```

```bash
git diff --stat reference/types
```

Classify each change:

| Kind of change | Action |
|---|---|
| New optional field | Add to the model. No behaviour change needed. |
| New enum value (status, tool name, part type, event type) | The app already tolerates it as `unknown`. Decide whether it needs a designed treatment. |
| New endpoint called by the web | Decide if the feature belongs in the app. If yes, implement following the web. |
| Changed request body, path or query | Must be mirrored before the app supports that server version. |
| Changed invalidation or optimistic update | Mirror it. |
| Changed user-facing string | Update the string catalog. |
| Endpoint moved from `/api/experimental` to `/api/v2` | Support both for the supported version window (see below). |
| Removed endpoint or field | Check the supported version window before removing from the app. |

## Supporting more than one server version

Deployments upgrade on their own schedule, so the app meets servers older and
newer than its pin.

- State a minimum supported server version. Enforce it in the onboarding
  capability check with a clear message, never a crash.
- Newer servers: unknown enum values and extra fields are tolerated by design
  (document 02). Unknown tool calls render as a generic tool card; unknown
  message parts render as a collapsed "Unsupported content" row that still
  shows raw text when present.
- Older servers: gate features on capability, not version string, wherever
  the server exposes one (experiments list, permission check, a 404 on a
  feature endpoint).
- When a route exists in two places across the window, try the newer path and
  fall back on 404, and delete the fallback once the window passes.

## Experimental routes

At the pin, several routes the app needs live under `/api/experimental/`
(projects, project skills, desktop stream, debug runs). Experimental routes
may change without notice. Each use is isolated in `CoderAPI` behind one
function so a move is a one-line change, and each is listed in document 12.

## Keeping the design in step

- `design/canvas-source/` holds the design canvas files. `design/screens/`
  and `design/html/` are generated from them by `tools/render.mjs`.
- When a screen changes, update the canvas file, re-render, and update the
  matching section of document 10 in the same change.
- New screens follow the component map in document 09. If a new screen seems
  to need a custom control, check first whether the web's control has a system
  equivalent on iOS.

## Ownership

| Area | Suggested owner |
|---|---|
| Contract pin, drift check, `CoderAPI`, `CoderModels` | One named maintainer; this is the part that rots silently |
| Stream reducer and conversation rendering | Same team that owns the web conversation page, or in close contact with it |
| OAuth2 and Keychain | Security reviewed on every change |
| Design kit and screens | Design |

## When the web team changes something

Ask the web team to treat the following as changes that need a note to the
app's maintainers: a new tool, a new message part type, a new chat status, a
change to the stream protocol, a change to the send or queue request, and any
change under `coderd/oauth2provider`. A label on coder/coder pull requests
(for example `affects-mobile`) is enough.
