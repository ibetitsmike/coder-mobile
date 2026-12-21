"""Extract self-contained subsets of site/src/api/typesGenerated.ts.

Usage: python3 extract_types.py <typesGenerated.ts> <outDir> <commit>
Each output file holds the seed declarations plus every declaration they
reference, copied verbatim, so the subset can be read on its own.
"""
import re
import sys

src, out_dir, commit = sys.argv[1], sys.argv[2], sys.argv[3]
text = open(src, encoding="utf-8").read()

# A chunk starts at a "// From <file>" line and runs to the next one.
parts = re.split(r"(?m)^(?=// From )", text)
chunks = [p for p in parts if p.startswith("// From ")]
decl = re.compile(r"(?m)^export (?:interface|type|const) (\w+)")
by_name, chunk_names = {}, []
for idx, c in enumerate(chunks):
    names = decl.findall(c)
    chunk_names.append(names)
    for n in names:
        by_name.setdefault(n, idx)

ident = re.compile(r"\b[A-Z][A-Za-z0-9_]*\b")


def closure(seed_pred):
    todo = [i for i, names in enumerate(chunk_names) if any(seed_pred(n) for n in names)]
    seen = set()
    while todo:
        i = todo.pop()
        if i in seen:
            continue
        seen.add(i)
        for tok in set(ident.findall(chunks[i])):
            j = by_name.get(tok)
            if j is not None and j not in seen:
                todo.append(j)
    return sorted(seen)


def write(name, title, seed_pred):
    idxs = closure(seed_pred)
    seeds = sorted(n for names in chunk_names for n in names if seed_pred(n))
    header = (
        f"// {title}\n"
        f"// Verbatim subset of site/src/api/typesGenerated.ts at coder/coder commit {commit}.\n"
        "// Generated from the Go SDK (codersdk) by 'guts'. Do not edit: regenerate with\n"
        "// tools/extract_types.py when the pinned commit changes.\n"
        f"// {len(idxs)} declarations blocks; seeds: {len(seeds)}.\n\n"
    )
    with open(f"{out_dir}/{name}", "w", encoding="utf-8") as f:
        f.write(header + "".join(chunks[i] for i in idxs))
    print(name, len(idxs), "blocks")


AGENT = re.compile(r"Chat|MCPServer")
write("agents.ts", "Coder Agents (chats, projects, models, MCP) wire types", lambda n: bool(AGENT.search(n)))

WS = {
    "Workspace", "WorkspacesResponse", "WorkspacesRequest", "WorkspaceBuild", "CreateWorkspaceBuildRequest",
    "WorkspaceStatus", "WorkspaceTransition", "WorkspaceAgent", "WorkspaceApp", "WorkspaceResource",
    "ProvisionerJob", "ProvisionerJobLog", "WorkspaceAgentMetadata", "WorkspaceAgentListeningPortsResponse",
    "PutExtendWorkspaceRequest", "UpdateWorkspaceAutostartRequest", "UpdateWorkspaceTTLRequest",
    "UpdateWorkspaceDormancy", "ServerSentEvent", "WorkspaceBuildParameter", "TemplateVersionParameter",
    "WorkspaceAgentLog", "WorkspaceBuildTimings", "CancelWorkspaceBuildParams", "WorkspaceHealth",
}
write("workspaces.ts", "Workspace management wire types", lambda n: n in WS)

AUTH = {
    "BuildInfoResponse", "User", "Organization", "AuthorizationRequest", "AuthorizationResponse",
    "AuthorizationCheck", "AuthorizationObject", "Experiment", "Response", "ValidationError",
    "APIKey", "APIKeyScope",
}
write("auth.ts", "OAuth2, identity and bootstrap wire types", lambda n: n.startswith("OAuth2") or n in AUTH)
