# Coder for iOS: implementation handoff

This package contains everything needed to build and maintain a native iOS
client for Coder Agents and basic workspace management.

- **What the app is:** a shell client. The user enters the URL of an existing
  Coder deployment, signs in through that deployment's OAuth2 server, and the
  app then uses the same API as the web dashboard.
- **The governing rule:** every client interaction mimics what the current web
  frontend does. The web source is the specification.
- **Who this is for:** an engineer or coding agent implementing the app, and
  the maintainers who keep it working as the web product changes.

If you are a coding agent, read `AGENTS.md` next.

## Pinned source

All behaviour in this package was read from:

```
repository  github.com/coder/coder
commit      5f61a045ab6c50b93603b520fea62f2911ac232a   (2026-11-19)
```

Citations in the documents are `path:line` at that commit.

## Contents

```
README.md                      this file
AGENTS.md                      instructions and rules for the implementing agent
docs/
  01-product-brief.md          what the app is, scope, milestones
  02-architecture.md           recommended app structure and technical decisions
  03-auth-oauth2.md            sign-in contract: discovery, registration, PKCE, tokens, bootstrap
  04-api-agents.md             every REST endpoint the web uses for Agents
  05-realtime.md               chat, watch, git and desktop streams; reconnect rules
  06-behavior-list-projects-settings.md   web behaviour: chat list, actions, sharing, projects, new chat, settings
  07-behavior-conversation.md  web behaviour: conversation page, composer, tools, right panel
  08-workspaces.md             workspace list, status model, actions, build logs, terminal
  09-design-system.md          color, type, native component map, icons, status vocabulary
  10-screens.md                screen by screen specification, linked to designs and endpoints
  11-adaptive-layout.md        iPhone, iPhone Duo closed and opened, fold transitions
  12-gaps-and-open-questions.md  server gaps, deviations from the web, decisions needed
  13-testing-and-quality.md    test layers, fixtures, trace parity, release checklist
  14-maintenance.md            keeping the app in step with the web over time
design/
  index.html                   gallery of all screens
  screens/                     32 PNG renders
  html/                        the same screens as inspectable HTML
  screens.json                 machine-readable screen index
  tokens.json                  design tokens
  kit/                         stylesheet, brand tokens, fonts used by the HTML
  assets/logos/                Coder wordmark
  canvas-source/               design canvas source files
reference/
  types/                       wire types extracted verbatim from the pinned commit
  snapshots/                   copies of the key source files at the pinned commit
tools/
  render.mjs                   regenerates design/html and design/screens
  extract_types.py             regenerates reference/types
```

## Reading order

| If you want to | Read |
|---|---|
| Understand the product in ten minutes | `docs/01`, then open `design/index.html` |
| Start implementing | `AGENTS.md`, `docs/02`, then the milestone's documents |
| Implement sign-in | `docs/03`, screens 01 to 06 in `docs/10` |
| Implement the chat list | `docs/04`, `docs/05`, `docs/06`, the Agents list screens in `docs/10` |
| Implement the conversation | `docs/05`, `docs/07`, the conversation and panel screens in `docs/10` |
| Implement workspaces | `docs/08`, the Workspaces screens in `docs/10` |
| Know what is unresolved | `docs/12` |
| Maintain the app after a server release | `docs/14` |

## How the documents relate

Three kinds of document, with different authority:

1. **Contract and behaviour (03 to 08).** A reading of the coder/coder source
   with citations. Authoritative for what goes over the network and how the
   client reacts. If one of these disagrees with the source at the pinned
   commit, the source is right and the document has a bug.
2. **Design (09 to 11, `design/`).** Authoritative for layout, visual
   treatment and which native component is used. Not authoritative for data
   or behaviour.
3. **Recommendations (02, 13, 14).** Good defaults. Change them with reason.

When design and web behaviour seem to conflict, behaviour comes from the web
and layout comes from the design. `docs/12` lists every place where the design
deliberately differs from the web and why.

## Status of this package

- The design covers 32 screens across onboarding, Agents, Workspaces and both
  iPhone Duo states. It has had one round of review comments from the product
  owner (native Liquid Glass tab bar, native components throughout).
- No iOS code exists yet.
- Some prerequisites are on the server side and are not solved by this
  package. They are listed at the top of `docs/12`.

## Licences

- `reference/snapshots/` and `reference/types/` are copies of files from
  coder/coder, which is licensed under AGPL-3.0, as the app is. They are
  reference copies; the app does not build them.
- Lay Grotesk and FT System Mono are commercial fonts and are not
  distributed with this source. `design/kit/fonts/` may hold them in a
  licensed checkout; without them the kit and the app use Geist.
- Geist and Geist Mono are under the SIL Open Font License.
