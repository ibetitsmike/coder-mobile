# Reference

Copies of source material from coder/coder at commit
`5f61a045ab6c50b93603b520fea62f2911ac232a`. They are here so the package can
be read without a checkout, and so a future maintainer can diff today's
contract against tomorrow's. The live repository at the pinned commit remains
the authority.

These files are AGPL-3.0 licensed, as the app is. They are reference copies
for reading; the app does not build them.

## `types/`

Verbatim subsets of `site/src/api/typesGenerated.ts`, which is generated from
the Go SDK (`codersdk`). Each file contains its seed types plus everything
they reference, so it can be read on its own.

| File | Seeds | Use for |
|---|---|---|
| `types/agents.ts` | every type whose name contains `Chat` or `MCPServer` | Chats, messages, parts, stream events, projects, models, MCP, queue, diff, cost |
| `types/workspaces.ts` | `Workspace`, `WorkspaceBuild`, `WorkspaceAgent`, `WorkspaceApp`, `ProvisionerJob`, build request and schedule types | Workspace list, detail, builds, logs, agents, apps |
| `types/auth.ts` | every `OAuth2*` type, `User`, `Organization`, `BuildInfoResponse`, authorization check types, `Experiment`, the error envelope | Sign-in and bootstrap |

Regenerate with:

```bash
python3 tools/extract_types.py <coder>/site/src/api/typesGenerated.ts reference/types <commit>
```

Enum types appear as string unions followed by a constant array of the same
values, for example `ChatStatus` and `ChatStatuses`. Use the array as the list
of known values and decode anything else as unknown.

## `snapshots/`

| File | Why it is here |
|---|---|
| `codersdk/chats.go` | The authoritative chat types with doc comments, and the Go client methods that show request construction |
| `codersdk/oauth2.go`, `codersdk/oauth2_validation.go` | OAuth2 client registration types and the redirect URI rules for native apps |
| `site/src/api/api.ts` | Every REST and stream call the web makes |
| `site/src/api/queries/chats.ts` | Query keys, invalidations and optimistic updates for Agents |
| `site/src/api/typesGenerated.ts` | The full generated type file the subsets were cut from |
| `site/static/oauth2allow.html` | The consent page the user sees during sign-in |
| `coderd/x/chatd/ARCHITECTURE.md` | Chat daemon architecture: turn lifecycle, statuses, stream semantics |

The Agents UI source (`site/src/pages/AgentsPage/**`) is not copied: it is
large and changes often. Documents 06 and 07 cite it by path and line; read it
in the repository.
