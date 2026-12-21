#!/usr/bin/env python3
"""Builds the demo deployment's fixtures.

Run from ios/ and compare with ../shared/demo/assets/demo before copying
changes. Some fixtures have hand-authored fields and extra scenarios.

    out=$(mktemp -d)
    python3 tools/demo/build_fixtures.py \\
        --out "$out" \\
        --workspace-template ../shared/fixtures/workspace-detail/captured-local.json

Every shape comes from ../shared/fixtures/ or the pinned web source; every name, title
and message is written for the demo. Identifiers are derived from fixed names,
and times are offsets from ANCHOR, which DemoFixtures.swift moves to the
current time, so the output is the same on every run.
"""
import argparse, copy, datetime, difflib, json, os, struct, uuid, zlib

parser = argparse.ArgumentParser()
parser.add_argument("--out", required=True, help="directory the JSON files are written to")
parser.add_argument("--workspace-template", required=True, help="a captured Workspace used for its shape")
args = parser.parse_args()

NS = uuid.UUID("6f1d2a44-3c5b-4e8e-9a51-0d0c0de0de00")
ANCHOR = datetime.datetime(2026, 1, 1, 12, 0, 0, tzinfo=datetime.timezone.utc)
OUT = args.out

def uid(name):
    return str(uuid.uuid5(NS, name))

def ago(**kw):
    t = ANCHOR - datetime.timedelta(**kw)
    return t.strftime("%Y-%m-%dT%H:%M:%S.%f") + "Z"

def write(name, value):
    with open(os.path.join(OUT, name + ".json"), "w") as f:
        json.dump(value, f, indent=2, ensure_ascii=False)
        f.write("\n")

USER_ID = uid("user")
ORG_ID = uid("org")
USERNAME = "demo"
USER_NAME = "Demo User"
MODEL_FAST = uid("model-fast")
MODEL_DEEP = uid("model-deep")
PROVIDER = uid("provider")
BASE = "https://demo.coder.invalid"

# Bootstrap, models and workspaces.


write("buildinfo", {
    "external_url": "https://github.com/coder/coder",
    "version": "v2.39.0",
    "dashboard_url": BASE,
    "telemetry": False,
    "oauth2_provider": True,
    "workspace_proxy": False,
    "agent_api_version": "1.0",
    "provisioner_api_version": "1.20",
    "upgrade_message": "",
    "deployment_id": uid("deployment"),
    "webpush_public_key": "",
})

write("user", {
    "id": USER_ID,
    "username": USERNAME,
    "name": USER_NAME,
    "email": "demo@example.com",
    "created_at": ago(days=90),
    "updated_at": ago(minutes=5),
    "last_seen_at": ago(minutes=5),
    "status": "active",
    "login_type": "password",
    "organization_ids": [ORG_ID],
    "roles": [],
    "has_ai_seat": True,
})

write("experiments", [])

features = [
    "access_control", "advanced_template_scheduling", "agent_runtime_hours", "ai_governance_user_limit", "aibridge",
    "appearance", "audit_log", "boundary", "browser_only", "connection_log", "control_shared_ports", "custom_roles",
    "external_provisioner_daemons", "external_token_encryption", "high_availability", "managed_agent_limit",
    "multiple_external_auth", "multiple_organizations", "scim", "service_accounts", "template_rbac", "user_limit",
    "user_role_management", "workspace_batch_actions", "workspace_external_agent", "workspace_prebuilds",
    "workspace_proxy",
]
write("entitlements", {
    "features": {name: {"entitlement": "entitled", "enabled": True} for name in features},
    "warnings": [],
    "errors": [],
    "has_license": True,
    "trial": False,
    "require_telemetry": False,
    "refreshed_at": ago(minutes=30),
})

write("organizations", [{
    "id": ORG_ID,
    "name": "demo",
    "display_name": "Demo",
    "icon": "",
    "description": "The organization of the built-in demo.",
    "created_at": ago(days=120),
    "updated_at": ago(days=120),
    "is_default": True,
    "default_org_member_roles": ["organization-workspace-access", "agents-access"],
}])

efforts = ["none", "minimal", "low", "medium", "high", "xhigh", "max"]
def model(id, name, display, default, limit, out):
    return {
        "id": id, "organization_id": ORG_ID, "ai_provider_id": PROVIDER, "model": name, "display_name": display,
        "enabled": True, "is_default": default, "context_limit": limit, "compression_threshold": 75,
        "model_config": {"max_output_tokens": out, "reasoning_effort": {"default": "medium", "max": "max"}},
        "reasoning_efforts": efforts,
        "created_at": ago(days=60), "updated_at": ago(days=60),
    }
write("chat-models", {
    "models": [
        model(MODEL_FAST, "demo-fast", "Demo Fast", True, 200000, 16384),
        model(MODEL_DEEP, "demo-deep", "Demo Deep", False, 400000, 32000),
    ],
    "providers": [{
        "id": PROVIDER, "type": "openai-compat", "display_name": "Demo models", "icon": "", "enabled": True,
        "has_api_key": True, "has_user_api_key": False, "has_effective_api_key": True, "allow_user_api_key": False,
        "available": True,
    }],
    "unsupported_providers": [],
})

write("preferences", {
    "thinking_display_mode": "auto",
    "shell_tool_display_mode": "auto",
    "code_diff_display_mode": "auto",
    "collapse_assistant_steps": False,
    "agent_chat_send_shortcut": "enter",
})

template = json.load(open(args.workspace_template))
STOPPED_AGENTS = {}

# A provisioner job's run time; the timings' provisioner phases end with it.
PROVISION_SECONDS = 4


def workspace(key, name, template_name, display, days_old, used_minutes, status, transition, version_name="v12"):
    w = copy.deepcopy(template)
    wid, build, job, res, vol, agent, src = (uid(f"{key}-{part}") for part in
        ["workspace", "build", "job", "resource", "volume", "agent", "logsource"])
    # Two workspaces share a template name, so ids derive from it.
    tmpl, active = uid("template-" + template_name), uid("version-" + template_name)
    # A build on an older version than v12 makes the workspace outdated.
    version = active if version_name == "v12" else uid(f"version-{template_name}-{version_name}")
    w.update({
        "id": wid, "created_at": ago(days=days_old), "updated_at": ago(days=days_old), "owner_id": USER_ID,
        "owner_name": USERNAME, "owner_avatar_url": "", "organization_id": ORG_ID, "organization_name": "demo",
        "template_id": tmpl, "template_name": template_name, "template_display_name": display, "template_icon": "",
        "template_active_version_id": active, "name": name, "last_used_at": ago(minutes=used_minutes),
        "outdated": version != active,
    })
    b = w["latest_build"]
    started = dict(hours=used_minutes // 60 + 2)
    b.update({
        "id": build, "created_at": ago(**started), "updated_at": ago(**started), "workspace_id": wid,
        "workspace_name": name, "workspace_owner_id": USER_ID, "workspace_owner_name": USERNAME,
        "template_version_id": version, "template_version_name": version_name, "build_number": 4,
        "transition": transition, "initiator_id": USER_ID, "initiator_name": USERNAME, "reason": "initiator",
        "status": status,
    })
    j = b["job"]
    j.update({
        "id": job, "created_at": ago(**started), "started_at": ago(**started),
        "completed_at": ago(**started, seconds=-PROVISION_SECONDS),
        "worker_id": uid("provisioner"), "file_id": uid(f"{key}-file"), "tags": {"owner": "", "scope": "organization"},
        "organization_id": ORG_ID, "initiator_id": USER_ID, "input": {"workspace_build_id": build},
        "metadata": {"template_version_name": "", "template_id": "00000000-0000-0000-0000-000000000000",
                     "template_name": "", "template_display_name": "", "template_icon": ""},
    })
    container, volume = b["resources"]
    container.update({"id": res, "created_at": ago(**started), "job_id": job, "workspace_transition": transition})
    volume.update({"id": vol, "created_at": ago(**started), "job_id": job, "workspace_transition": transition})
    a = container["agents"][0]
    a.update({
        "id": agent, "created_at": ago(**started), "updated_at": ago(minutes=used_minutes),
        "first_connected_at": ago(**started), "last_connected_at": ago(minutes=used_minutes),
        "disconnected_at": None, "started_at": ago(**started), "ready_at": ago(**started), "resource_id": res,
        "environment_variables": {}, "version": "v2.39.0", "api_version": "1.0",
        # No terminal, editor or SSH helper: the demo has no agent to reach.
        "display_apps": ["port_forwarding_helper"],
        "latency": {"Demo Relay": {"preferred": True, "latency_ms": 12.5}},
        "troubleshooting_url": BASE + "/troubleshooting",
        "log_sources": [{"workspace_agent_id": agent, "id": src, "created_at": ago(**started),
                         "display_name": "Startup Script", "icon": "/emojis/25b6-fe0f.png"}],
        "scripts": [{"id": uid(f"{key}-script"), "log_source_id": src, "log_path": "coder-startup-script.log",
                     "script": "#!/bin/sh\nset -e\ngit -C \"$HOME/" + name + "\" pull --ff-only\n", "cron": "",
                     "run_on_start": True, "run_on_stop": False, "start_blocks_login": False, "timeout": 0,
                     "display_name": "Startup Script", "resource_address": "", "exit_code": 0, "status": "ok"}],
    })
    if status == "stopped":
        # The agent a start of this workspace brings back.
        STOPPED_AGENTS[wid] = container["agents"]
        container["agents"] = []
        w["health"] = {"healthy": True, "failing_agents": []}
    return w

workspaces = [
    workspace("storefront", "storefront-api", "docker-go", "Go on Docker", 21, 4, "running", "start"),
    workspace("mobile", "mobile-app", "docker-node", "Node on Docker", 9, 95, "running", "start"),
    workspace("docs", "docs-site", "docker-node", "Node on Docker", 40, 60 * 26, "stopped", "stop", version_name="v11"),
]
write("workspaces", workspaces)
write("stopped-agents", STOPPED_AGENTS)
WS = {w["name"]: {"id": w["id"], "build": w["latest_build"]["id"],
                  "agent": (w["latest_build"]["resources"][0].get("agents") or [{}])[0].get("id")}
      for w in workspaces}

# Workspace detail: templates, versions, builds, logs, timings, regions.

# Keys in the same order as the workspaces above.
KEYS = ["storefront", "mobile", "docs"]

# Provisioner log stages, from provisionerd/runner/runner.go at the pin.
LOG_SOURCE = "provisioner_daemon"


def timeline(**kw):
    """A datetime ANCHOR minus the offsets, for lines with rising times."""
    return ANCHOR - datetime.timedelta(**kw)


templates = {}
template_versions = {}
for key, w in zip(KEYS, workspaces):
    if w["template_name"] in templates:
        continue
    version_id = uid("version-" + w["template_name"])
    templates[w["template_name"]] = {
        "id": w["template_id"],
        "created_at": ago(days=60),
        "updated_at": ago(days=30),
        "organization_id": ORG_ID,
        "organization_name": w["organization_name"],
        "organization_display_name": "Demo",
        "organization_icon": "",
        "name": w["template_name"],
        "display_name": w["template_display_name"],
        "icon": w["template_icon"],
        "active_version_id": version_id,
        "description": "A " + w["template_display_name"].lower() + " template for the demo.",
        "build_time_stats": {
            "start": {"P50": 42000, "P95": 61000},
            "stop": {"P50": 18000, "P95": 24000},
        },
        "deprecated": False,
        "deprecation_message": "",
        "require_active_version": w["template_require_active_version"],
        "allow_user_cancel_workspace_jobs": w["template_allow_user_cancel_workspace_jobs"],
    }
    template_versions[version_id] = {
        "id": version_id,
        "template_id": w["template_id"],
        "created_at": ago(days=60),
        "updated_at": ago(days=30),
        "name": "v12",
        "message": "Refresh the base image and pin the toolchain.",
        "archived": False,
    }
# The version docs-site was last built on, before v12.
for w in workspaces:
    b = w["latest_build"]
    if b["template_version_id"] != w["template_active_version_id"]:
        template_versions[b["template_version_id"]] = {
            "id": b["template_version_id"],
            "template_id": w["template_id"],
            "created_at": ago(days=90),
            "updated_at": ago(days=60),
            "name": b["template_version_name"],
            "message": "Node 20 base image.",
            "archived": False,
        }
write("templates", list(templates.values()))
write("template-versions", template_versions)

FLIP = {"start": "stop", "stop": "start"}


def fmt(t):
    return t.strftime("%Y-%m-%dT%H:%M:%S.%f") + "Z"


# ANCHOR is aware; the written strings parse back naive.
NAIVE_ANCHOR = ANCHOR.replace(tzinfo=None)


def used_hours(w):
    """Hours ago of the latest build, since its created_at is within a day."""
    b0 = datetime.datetime.strptime(w["latest_build"]["created_at"], "%Y-%m-%dT%H:%M:%S.%fZ")
    delta = NAIVE_ANCHOR - b0
    return delta.days * 24 + delta.seconds // 3600


def workspace_days_old(w):
    created = datetime.datetime.strptime(w["created_at"], "%Y-%m-%dT%H:%M:%S.%fZ")
    return (NAIVE_ANCHOR - created).days


build_log_id = [20000]


def build_log_lines(base, stages):
    lines = []
    for stage, outputs in stages:
        lines.append({"id": build_log_id[0] + len(lines), "created_at": fmt(base + datetime.timedelta(seconds=len(lines))),
                      "log_source": LOG_SOURCE, "log_level": "info", "stage": stage, "output": ""})
        for out in outputs:
            lines.append({"id": build_log_id[0] + len(lines), "created_at": fmt(base + datetime.timedelta(seconds=len(lines))),
                          "log_source": "provisioner", "log_level": "info", "stage": stage, "output": out})
    build_log_id[0] += len(lines)
    return lines


def apply_stage(transition):
    return {"start": "Starting workspace", "stop": "Stopping workspace"}[transition]


def terraform_lines(transition):
    if transition == "start":
        return [
            "Plan: 2 to add, 0 to change, 0 to destroy.",
            "docker_volume.home_volume: Plan to create",
            "docker_container.workspace: Plan to create",
        ], [
            "docker_volume.home_volume: Creating...",
            "docker_volume.home_volume: Creation complete after 0s [id=demo-volume]",
            "docker_container.workspace: Creating...",
            "docker_container.workspace: Provisioning with 'docker'...",
            "docker_container.workspace: Creation complete after 1s [id=demo-container]",
            "Apply complete! Resources: 2 added, 0 changed, 0 destroyed.",
        ]
    return [
        "Plan: 0 to add, 0 to change, 2 to destroy.",
        "docker_container.workspace: Plan to destroy",
        "docker_volume.home_volume: Plan to destroy",
    ], [
        "docker_container.workspace: Destroying... [id=demo-container]",
        "docker_container.workspace: Destruction complete after 0s",
        "docker_volume.home_volume: Destroying... [id=demo-volume]",
        "docker_volume.home_volume: Destruction complete after 0s",
        "Apply complete! Resources: 0 added, 0 changed, 2 destroyed.",
    ]


def older_build(w, key, n, transition, reason, days_back):
    """A previous build, a deep copy of the latest with its own ids and times."""
    b = copy.deepcopy(w["latest_build"])
    bid, jid = uid(f"{key}-build-{n}"), uid(f"{key}-job-{n}")
    t = ago(days=days_back, hours=1)
    b.update({
        "id": bid, "created_at": t, "updated_at": t, "build_number": n,
        "transition": transition, "reason": reason, "status": "running" if transition == "start" else "stopped",
    })
    b["job"].update({
        "id": jid, "created_at": t, "started_at": t,
        "completed_at": ago(days=days_back, hours=1, seconds=-PROVISION_SECONDS),
        "input": {"workspace_build_id": bid},
    })
    for i, r in enumerate(b["resources"]):
        r["id"] = uid(f"{key}-resource-{n}-{i}")
        r["created_at"] = t
        r["job_id"] = jid
        r["workspace_transition"] = transition
        if transition == "stop":
            r["agents"] = []
        for a in r.get("agents") or []:
            aid = uid(f"{key}-agent-{n}-{i}")
            a.update({"id": aid, "resource_id": r["id"], "created_at": t, "updated_at": t,
                      "first_connected_at": t, "last_connected_at": t, "disconnected_at": None,
                      "started_at": t, "ready_at": t})
            for s in a["log_sources"]:
                s.update({"workspace_agent_id": aid, "id": uid(f"{key}-logsource-{n}-{i}"), "created_at": t})
            for s in a["scripts"]:
                s["log_source_id"] = a["log_sources"][0]["id"]
    return b


workspace_builds = {}
for key, w in zip(KEYS, workspaces):
    builds = [copy.deepcopy(w["latest_build"])]
    days_old = workspace_days_old(w)
    transition = w["latest_build"]["transition"]
    for n in (3, 2, 1):
        transition = FLIP[transition]
        builds.append(older_build(w, key, n, transition,
                                  "autostop" if transition == "stop" else "autostart",
                                  days_old - (n - 1) * 3))
    workspace_builds[w["id"]] = builds
write("workspace-builds", workspace_builds)

# Terraform-like output for every build, grouped by stage like the web's
# WorkspaceBuildLogs. A stage header line has empty output.
PLAN = "Planning Infrastructure"
build_logs = {}
for key, w in zip(KEYS, workspaces):
    for b in workspace_builds[w["id"]]:
        n = b["build_number"]
        if n == 4:
            base = timeline(hours=used_hours(w))
        else:
            base = timeline(days=workspace_days_old(w) - (n - 1) * 3, hours=1)
        plan, apply = terraform_lines(b["transition"])
        stages = [
            ("Setting up", ["Acquiring terraform", "Terraform ready"]),
            (PLAN, plan),
            (apply_stage(b["transition"]), apply),
        ]
        build_logs[b["id"]] = build_log_lines(base, stages)
write("build-logs", build_logs)


# Timings for the latest build of each workspace.
build_timings = {}
for key, w in zip(KEYS, workspaces):
    b = w["latest_build"]
    job_id = b["job"]["id"]
    start = timeline(hours=used_hours(w))
    end = start + datetime.timedelta(seconds=PROVISION_SECONDS)
    agent = (b["resources"][0].get("agents") or [None])[0]
    timings = {
        "provisioner_timings": [
            {"job_id": job_id, "started_at": fmt(start), "ended_at": fmt(start + datetime.timedelta(seconds=1)),
             "stage": "init", "source": "docker", "action": "init", "resource": ""},
            {"job_id": job_id, "started_at": fmt(start + datetime.timedelta(seconds=1)),
             "ended_at": fmt(start + datetime.timedelta(seconds=2)), "stage": "plan",
             "source": "docker", "action": "plan", "resource": ""},
            {"job_id": job_id, "started_at": fmt(start + datetime.timedelta(seconds=2)),
             "ended_at": fmt(end), "stage": "apply", "source": "docker", "action": "create",
             "resource": "docker_volume.home_volume"},
            {"job_id": job_id, "started_at": fmt(start + datetime.timedelta(seconds=3)),
             "ended_at": fmt(end), "stage": "apply", "source": "docker", "action": "create",
             "resource": "docker_container.workspace"},
        ],
        "agent_script_timings": [],
        "agent_connection_timings": [],
    }
    if agent:
        timings["agent_script_timings"] = [{
            "started_at": fmt(end), "ended_at": fmt(end + datetime.timedelta(seconds=2)), "exit_code": 0,
            "stage": "start", "status": "ok", "display_name": "Startup Script",
            "workspace_agent_id": agent["id"], "workspace_agent_name": agent["name"],
        }]
        timings["agent_connection_timings"] = [{
            "started_at": fmt(end + datetime.timedelta(seconds=2)), "ended_at": fmt(end + datetime.timedelta(seconds=3)),
            "stage": "connect", "workspace_agent_id": agent["id"], "workspace_agent_name": agent["name"],
        }]
    build_timings[b["id"]] = timings
write("build-timings", build_timings)

# Startup script logs for the running workspaces' agents, on the log source
# workspace() created for each.
AGENT_LOGS = {
    "storefront": [
        "+ set -e",
        "+ git -C /home/coder/storefront-api pull --ff-only",
        "From " + BASE + "/demo/storefront-api",
        "   4c1d9aa..71f3c05  main       -> origin/main",
        "Updating 4c1d9aa..71f3c05",
        "Fast-forward",
        "+ make dev",
        "storefront-api listening on port 8080",
        "checkout migrations up to date",
    ],
    "mobile": [
        "+ set -e",
        "+ git -C /home/coder/mobile-app pull --ff-only",
        "From " + BASE + "/demo/mobile-app",
        "Already up to date.",
        "+ npm install",
        "added 412 packages in 9s",
        "+ npm run dev",
        "mobile-app dev server listening on port 3000",
    ],
}
agent_logs, listening_ports = {}, {}
agent_log_id = [3000]
for key, w in zip(KEYS, workspaces):
    agent = (w["latest_build"]["resources"][0].get("agents") or [{}])[0].get("id")
    if not agent:
        continue
    lines = []
    base = timeline(minutes=4)
    for out in AGENT_LOGS[key]:
        agent_log_id[0] += 1
        lines.append({"id": agent_log_id[0], "created_at": fmt(base + datetime.timedelta(seconds=len(lines))),
                      "output": out, "level": "info", "source_id": uid(f"{key}-logsource")})
    agent_logs[agent] = lines
    ports = [{"process_name": key + "-server", "network": "tcp", "port": 8080 if key == "storefront" else 3000}]
    if key == "storefront":
        ports.append({"process_name": "metrics", "network": "tcp", "port": 9090})
    listening_ports[agent] = {"ports": ports}
write("agent-logs", agent_logs)
write("listening-ports", listening_ports)

write("regions", {"regions": [{
    "id": uid("region"), "name": "primary", "display_name": "Primary", "icon_url": "", "healthy": True,
    "path_app_url": BASE, "wildcard_hostname": "",
}]})

write("deployment-ssh", {"hostname_prefix": "coder.", "hostname_suffix": "coder", "ssh_config_options": {}})

write("workspace-quota", {"credits_consumed": 24, "budget": 120})

# Chats, their histories and the scripted replies.

# Sample repositories live on the demo host, which the app never opens.
ORIGIN = BASE + "/demo/"

def file_diff(path, before, after):
    """One file of a git diff. An empty `before` is a new file."""
    body = list(difflib.unified_diff(before, after, "a/" + path if before else "/dev/null", "b/" + path, lineterm="", n=3))
    head = [f"diff --git a/{path} b/{path}"] + ([] if before else ["new file mode 100644"])
    return "\n".join(head + body) + "\n"

def diff_stats(diff):
    lines = diff.split("\n")
    return (sum(l.startswith("+") and not l.startswith("+++") for l in lines),
            sum(l.startswith("-") and not l.startswith("---") for l in lines),
            sum(l.startswith("diff --git") for l in lines))

HANDLER_MAIN = [
    "package checkout", "", "import (", "\t\"net/http\"", "", "\t\"storefront/internal/auth\"", ")", "",
    "// Create places an order for the signed in customer.",
    "func (h *Handler) Create(w http.ResponseWriter, r *http.Request) {",
    "\tcustomer := auth.CustomerFrom(r.Context())",
    "\torder, err := h.orders.Place(r.Context(), customer.ID, decode(r))",
    "\tif err != nil {", "\t\twriteError(w, err)", "\t\treturn", "\t}",
    "\twriteJSON(w, http.StatusCreated, order)", "}",
]
HANDLER_BRANCH = HANDLER_MAIN[:4] + ["\t\"strconv\""] + HANDLER_MAIN[4:11] + [
    "\tdecision, err := h.limiter.Allow(r.Context(), \"checkout:\"+customer.ID)",
    "\tif err != nil {",
    "\t\th.log.Warn(\"checkout limiter unavailable, allowing request\", \"error\", err)",
    "\t} else if !decision.Allowed {",
    "\t\tw.Header().Set(\"Retry-After\", strconv.Itoa(decision.RetryAfterSeconds))",
    "\t\twriteError(w, errTooManyRequests)", "\t\treturn", "\t}",
] + HANDLER_MAIN[11:]
ERRORS_MAIN = [
    "package checkout", "", "import \"errors\"", "", "var (",
    "\terrEmptyCart = errors.New(\"cart is empty\")",
    "\terrOutOfStock = errors.New(\"an item is out of stock\")", ")",
]
ERRORS_BRANCH = ERRORS_MAIN[:7] + ["\terrTooManyRequests = errors.New(\"too many checkout requests\")"] + ERRORS_MAIN[7:]
TEST_BRANCH = [
    "package checkout", "", "import (", "\t\"net/http\"", "\t\"net/http/httptest\"", "\t\"testing\"", ")", "",
    "func TestCreateAllowsUnderTheLimit(t *testing.T) {",
    "\th := newTestHandler(t, allowAll{})",
    "\tres := httptest.NewRecorder()",
    "\th.Create(res, newCheckoutRequest(t))",
    "\tif res.Code != http.StatusCreated {", "\t\tt.Fatalf(\"status = %d, want 201\", res.Code)", "\t}", "}", "",
    "func TestCreateRejectsOverTheLimit(t *testing.T) {",
    "\th := newTestHandler(t, denyAll{retryAfter: 30})",
    "\tres := httptest.NewRecorder()",
    "\th.Create(res, newCheckoutRequest(t))",
    "\tif res.Code != http.StatusTooManyRequests {", "\t\tt.Fatalf(\"status = %d, want 429\", res.Code)", "\t}",
    "\tif got := res.Header().Get(\"Retry-After\"); got != \"30\" {", "\t\tt.Fatalf(\"Retry-After = %q, want 30\", got)", "\t}", "}", "",
    "func TestCreateAllowsWhenTheLimiterIsDown(t *testing.T) {",
    "\th := newTestHandler(t, unavailable{})",
    "\tres := httptest.NewRecorder()",
    "\th.Create(res, newCheckoutRequest(t))",
    "\tif res.Code != http.StatusCreated {", "\t\tt.Fatalf(\"status = %d, want 201\", res.Code)", "\t}", "}",
]
CONFIG_MAIN = [
    "package config", "", "// Checkout holds the checkout service's settings.", "type Checkout struct {",
    "\tCurrency string `env:\"CHECKOUT_CURRENCY\" default:\"USD\"`", "}",
]
CONFIG_BRANCH = CONFIG_MAIN[:5] + ["\t// RateLimit is the number of requests a customer may make each minute.",
                                   "\tRateLimit int `env:\"CHECKOUT_RATE_LIMIT\" default:\"20\"`"] + CONFIG_MAIN[5:]
RATE_LIMIT_DIFF = (file_diff("internal/checkout/errors.go", ERRORS_MAIN, ERRORS_BRANCH)
                   + file_diff("internal/checkout/handler.go", HANDLER_MAIN, HANDLER_BRANCH)
                   + file_diff("internal/checkout/handler_test.go", [], TEST_BRANCH)
                   + file_diff("internal/config/checkout.go", CONFIG_MAIN, CONFIG_BRANCH))

SETTINGS_MAIN = [
    "import { StyleSheet } from \"react-native\";", "",
    "export const styles = StyleSheet.create({",
    "  screen: { flex: 1, backgroundColor: \"#FFFFFF\" },",
    "  row: { padding: 16, backgroundColor: \"#FFFFFF\" },",
    "  title: { fontSize: 17, color: \"#000000\" },",
    "  detail: { fontSize: 15, color: \"#000000\" },",
    "  divider: { height: 1, backgroundColor: \"#000000\" },", "});",
]
SETTINGS_BRANCH = [
    "import { StyleSheet } from \"react-native\";", "import type { Theme } from \"../../theme\";", "",
    "export const makeStyles = (theme: Theme) =>", "  StyleSheet.create({",
    "    screen: { flex: 1, backgroundColor: theme.surface },",
    "    row: { padding: 16, backgroundColor: theme.surfaceRaised },",
    "    title: { fontSize: 17, color: theme.content },",
    "    detail: { fontSize: 15, color: theme.contentSecondary },",
    "    divider: { height: 1, backgroundColor: theme.border },", "  });",
]
SCREEN_MAIN = [
    "import { View } from \"react-native\";", "import { styles } from \"./styles\";", "",
    "export function SettingsScreen() {", "  return <View style={styles.screen}>{rows}</View>;", "}",
]
SCREEN_BRANCH = [
    "import { View } from \"react-native\";", "import { useTheme } from \"../../theme\";", "import { makeStyles } from \"./styles\";", "",
    "export function SettingsScreen() {", "  const styles = makeStyles(useTheme());",
    "  return <View style={styles.screen}>{rows}</View>;", "}",
]
DARK_MODE_DIFF = (file_diff("src/screens/Settings/SettingsScreen.tsx", SCREEN_MAIN, SCREEN_BRANCH)
                  + file_diff("src/screens/Settings/styles.ts", SETTINGS_MAIN, SETTINGS_BRANCH))

next_id = [41000]
messages = {}

def chat(key, title, minutes, workspace=None, unread=False, archived=False, summary=None, pr=None, source="generated",
         model=MODEL_FAST, created_days=None, project=None, about=None):
    cid = uid("chat-" + key)
    updated = ago(minutes=minutes)
    created = ago(days=created_days) if created_days else ago(minutes=minutes + 55)
    c = {"id": cid, "organization_id": ORG_ID, "owner_id": USER_ID, "owner_username": USERNAME, "owner_name": USER_NAME}
    if workspace:
        w = WS[workspace]
        c["workspace_id"] = w["id"]
        c["build_id"] = w["build"]
        if w["agent"]: c["agent_id"] = w["agent"]
    if project: c["project_id"] = uid("project-" + project)
    c.update({
        "root_chat_id": cid, "last_model_config_id": model, "last_reasoning_effort": "medium", "title": title,
        "title_source": source, "title_updated_at": created, "status": "waiting", "last_turn_summary": summary,
        "summary": about,
    })
    status = {"chat_id": cid, "pull_request_title": "", "pull_request_draft": False, "changes_requested": False,
              "additions": 0, "deletions": 0, "changed_files": 0}
    if pr:
        repo, branch, number, state, pr_title, adds, dels, files, commits = pr
        full = {
            "chat_id": cid, "remote_origin": ORIGIN + repo + ".git", "git_branch": branch,
            "url": f"{ORIGIN}{repo}/pull/{number}", "pull_request_state": state, "pull_request_title": pr_title,
            "pull_request_draft": False, "changes_requested": False, "additions": adds, "deletions": dels,
            "changed_files": files, "author_login": USERNAME, "author_avatar_url": "", "base_branch": "main",
            "head_branch": branch, "pr_number": number, "commits": commits, "approved": state == "merged",
            "reviewer_count": 1, "refreshed_at": updated, "stale_at": ago(minutes=minutes - 2),
        }
        status = full
        c["diff_statuses"] = [full]
    c["diff_status"] = status
    c.update({
        "created_at": created, "updated_at": updated, "archived": archived, "shared": False, "pin_order": 0,
        "mcp_server_ids": [], "labels": {}, "has_unread": unread, "context": {"dirty": False}, "client_type": "ui",
        "children": [],
    })
    messages[cid] = []
    return c

class Turn:
    """Appends one turn's messages to a chat, oldest first."""
    def __init__(self, c, minutes, model=MODEL_FAST):
        self.chat, self.minutes, self.model, self.tokens = c, minutes, model, 9000 + len(messages[c["id"]]) * 700
        self.seconds = 0

    def stamp(self, step=4):
        self.seconds += step
        return (ANCHOR - datetime.timedelta(minutes=self.minutes) + datetime.timedelta(seconds=self.seconds)
                ).strftime("%Y-%m-%dT%H:%M:%S.%f") + "Z"

    def add(self, role, content, usage=False):
        next_id[0] += 1
        m = {"id": next_id[0], "chat_id": self.chat["id"]}
        if role == "user": m["created_by"] = USER_ID
        m.update({"model_config_id": self.model, "created_at": self.stamp(), "role": role, "content": content})
        if usage:
            self.tokens += 350
            m["usage"] = {"input_tokens": 240, "output_tokens": 110, "total_tokens": self.tokens,
                          "reasoning_tokens": 40, "cache_read_tokens": self.tokens - 350, "context_limit": 200000}
        messages[self.chat["id"]].append(m)

    def user(self, text):
        self.add("user", [{"type": "text", "text": text}])
        return self

    def tool(self, thinking, name, args, result, parsed=None):
        call_id = "call_" + uid(f"{self.chat['id']}-{next_id[0]}")[:8]
        call = {"type": "tool-call", "tool_call_id": call_id, "tool_name": name, "args": args}
        if parsed: call["parsed_commands"] = parsed
        call["created_at"] = self.stamp(2)
        started = self.stamp(1)
        self.add("assistant", [{"type": "reasoning", "text": thinking, "created_at": started, "completed_at": self.stamp(2)}, call],
                 usage=True)
        self.add("tool", [{"type": "tool-result", "tool_call_id": call_id, "tool_name": name, "result": result,
                           "created_at": self.stamp(1)}])
        return self

    def reply(self, thinking, text):
        started = self.stamp(1)
        self.add("assistant", [{"type": "reasoning", "text": thinking, "created_at": started, "completed_at": self.stamp(3)},
                               {"type": "text", "text": text}], usage=True)
        return self

def execute(command, output, parsed, ms=420):
    return ("execute", {"command": command}, {"success": True, "output": output, "wall_duration_ms": ms}, parsed)

def read(path, lines):
    body = "\n".join(f"{i + 1}\t{line}" for i, line in enumerate(lines))
    return ("read_file", {"path": path}, {"content": body, "file_size": sum(len(l) + 1 for l in lines),
                                          "lines_read": len(lines), "total_lines": len(lines)}, None)

def edit(path, old, new, diff):
    return ("edit_files", {"files": [{"path": path, "edits": [{"old_text": old, "new_text": new}]}]},
            {"ok": True, "files": [{"path": path, "diff": diff}]}, None)

HOME = "/home/coder/"
chats = []

# 1. Rate limiting, with a pull request.
c = chat("rate-limit", "Add rate limiting to the checkout API", 6, "storefront-api", project="storefront",
         about="Checkout now limits each customer to 20 requests a minute and answers 429 with Retry-After. A limiter outage lets orders through. Pull request #128 is open.",
         summary="Added a per-customer limiter to checkout and opened a pull request.",
         pr=("storefront-api", "checkout-rate-limit", 128, "open", "Add per-customer rate limiting to checkout",
             *diff_stats(RATE_LIMIT_DIFF), 3))
chats.append(c)
t = Turn(c, 58)
t.user("Checkout gets hammered by retry loops from a few customers. Add a per-customer rate limit to POST /checkout: "
       "20 requests a minute, 429 with a Retry-After header when exceeded.")
n, a, r, p = read(HOME + "storefront-api/internal/checkout/handler.go", [
    "package checkout", "", "func (h *Handler) Create(w http.ResponseWriter, r *http.Request) {",
    "\tcustomer := auth.CustomerFrom(r.Context())", "\torder, err := h.orders.Place(r.Context(), customer.ID, decode(r))",
    "\tif err != nil {", "\t\twriteError(w, err)", "\t\treturn", "\t}", "\twriteJSON(w, http.StatusCreated, order)", "}"])
t.tool("The handler is the place to look first. I need to see how it identifies the customer before choosing a key for the limiter.", n, a, r)
n, a, r, p = execute("grep -rn \"rate\" internal/ --include=*.go | head", "internal/platform/limiter/limiter.go:12:// Limiter is a sliding window rate limiter backed by Redis.\ninternal/platform/limiter/limiter.go:27:func (l *Limiter) Allow(ctx context.Context, key string) (Decision, error) {\n", [["grep", "rate", "internal/"], ["head"]], 310)
t.tool("There may already be a limiter in the platform packages. Searching before writing a new one.", n, a, r, p)
n, a, r, p = edit(HOME + "storefront-api/internal/checkout/handler.go",
    "\tcustomer := auth.CustomerFrom(r.Context())\n",
    "\tcustomer := auth.CustomerFrom(r.Context())\n\tdecision, err := h.limiter.Allow(r.Context(), \"checkout:\"+customer.ID)\n\tif err != nil {\n\t\twriteError(w, err)\n\t\treturn\n\t}\n\tif !decision.Allowed {\n\t\tw.Header().Set(\"Retry-After\", strconv.Itoa(decision.RetryAfterSeconds))\n\t\twriteError(w, errTooManyRequests)\n\t\treturn\n\t}\n",
    "--- " + HOME + "storefront-api/internal/checkout/handler.go\n+++ " + HOME + "storefront-api/internal/checkout/handler.go\n@@ -3,6 +3,16 @@\n func (h *Handler) Create(w http.ResponseWriter, r *http.Request) {\n \tcustomer := auth.CustomerFrom(r.Context())\n+\tdecision, err := h.limiter.Allow(r.Context(), \"checkout:\"+customer.ID)\n+\tif err != nil {\n+\t\twriteError(w, err)\n+\t\treturn\n+\t}\n+\tif !decision.Allowed {\n+\t\tw.Header().Set(\"Retry-After\", strconv.Itoa(decision.RetryAfterSeconds))\n+\t\twriteError(w, errTooManyRequests)\n+\t\treturn\n+\t}\n \torder, err := h.orders.Place(r.Context(), customer.ID, decode(r))\n \tif err != nil {\n \t\twriteError(w, err)\n")
t.tool("The platform limiter fits. Wire it into the handler, keyed by customer, before the order is placed.", n, a, r)
n, a, r, p = execute("go test ./internal/checkout/... ./internal/platform/limiter/...", "ok  \tstorefront/internal/checkout\t0.412s\nok  \tstorefront/internal/platform/limiter\t0.208s\n", [["go", "test", "./internal/checkout/...", "./internal/platform/limiter/..."]], 2140)
t.tool("Run the checkout and limiter tests, including the new 429 case.", n, a, r, p)
t.reply("Tests pass. Summarize what changed and what the reviewer should look at.",
    "Checkout is now rate limited per customer.\n\n"
    "**What changed**\n\n"
    "- `internal/checkout/handler.go` asks the platform limiter before placing an order, keyed by `checkout:<customer id>`.\n"
    "- Over the limit, the handler answers `429` with a `Retry-After` header in seconds.\n"
    "- `internal/checkout/handler_test.go` covers the allowed path, the 429 path and a limiter outage.\n\n"
    "**Limits**\n\n"
    "| Setting | Value |\n|---|---|\n| Window | 60 seconds, sliding |\n| Requests | 20 per customer |\n| On limiter outage | Fail closed with `503` |\n\n"
    "The limit comes from `CHECKOUT_RATE_LIMIT`, so it can change without a deploy.")
t = Turn(c, 9)
t.user("Fail open instead when Redis is down. Losing orders is worse than a burst. Then open a pull request.")
n, a, r, p = edit(HOME + "storefront-api/internal/checkout/handler.go",
    "\tif err != nil {\n\t\twriteError(w, err)\n\t\treturn\n\t}\n\tif !decision.Allowed {",
    "\tif err != nil {\n\t\th.log.Warn(\"checkout limiter unavailable, allowing request\", \"error\", err)\n\t} else if !decision.Allowed {",
    "--- " + HOME + "storefront-api/internal/checkout/handler.go\n+++ " + HOME + "storefront-api/internal/checkout/handler.go\n@@ -5,10 +5,8 @@\n \tdecision, err := h.limiter.Allow(r.Context(), \"checkout:\"+customer.ID)\n \tif err != nil {\n-\t\twriteError(w, err)\n-\t\treturn\n-\t}\n-\tif !decision.Allowed {\n+\t\th.log.Warn(\"checkout limiter unavailable, allowing request\", \"error\", err)\n+\t} else if !decision.Allowed {\n \t\tw.Header().Set(\"Retry-After\", strconv.Itoa(decision.RetryAfterSeconds))\n")
t.tool("Fail open means a limiter error logs a warning and lets the request through.", n, a, r)
n, a, r, p = execute("git push -u origin checkout-rate-limit && gh pr create --fill", "branch 'checkout-rate-limit' set up to track 'origin/checkout-rate-limit'.\n" + ORIGIN + "storefront-api/pull/128\n", [["git", "push", "origin", "checkout-rate-limit"], ["gh", "pr", "create"]], 3890)
t.tool("Tests still pass with the outage case updated. Push the branch and open the pull request.", n, a, r, p)
t.reply("The pull request is open. Report the link and the behavior change.",
    "Done. A limiter outage now logs a warning and lets the order through, and the outage test asserts a `201` instead of a `503`.\n\n"
    "Pull request #128, \"Add per-customer rate limiting to checkout\", is open: +%d, -%d across %d files." % diff_stats(RATE_LIMIT_DIFF))

# 2. Flaky test, unread.
c = chat("flaky-test", "Fix the flaky cart total test", 125, "storefront-api", unread=True, project="storefront",
         about="The cart total test failed one run in ten because totals were floats. Prices and totals are integer cents now.",
         summary="Found the cause: the test compared floats. Switched the totals to integer cents.")
chats.append(c)
t = Turn(c, 131)
t.user("TestCartTotal fails about one run in ten on CI. Find out why and fix it.")
n, a, r, p = execute("go test ./internal/cart -run TestCartTotal -count=50 | tail -n 6", "--- FAIL: TestCartTotal (0.00s)\n    cart_test.go:48: total = 59.97000000000001, want 59.97\nFAIL\nFAIL\tstorefront/internal/cart\t0.391s\n", [["go", "test", "./internal/cart", "-run", "TestCartTotal", "-count=50"], ["tail", "-n", "6"]], 5120)
t.tool("Reproduce it first. Fifty runs should hit a one in ten failure.", n, a, r, p)
n, a, r, p = read(HOME + "storefront-api/internal/cart/cart.go", ["func (c *Cart) Total() float64 {", "\tvar total float64", "\tfor _, item := range c.items {", "\t\ttotal += item.Price * float64(item.Quantity)", "\t}", "\treturn total", "}"])
t.tool("That is float rounding, and the failure depends on map iteration order. Look at how the total is summed.", n, a, r)
t.reply("The fix is to stop using floats for money.",
    "The test is right and the code is wrong: `Cart.Total` sums `float64` prices, and Go iterates the item map in a random order, so some orders round to `59.97000000000001`.\n\n"
    "I changed prices and totals to integer cents:\n\n"
    "```go\nfunc (c *Cart) Total() Cents {\n\tvar total Cents\n\tfor _, item := range c.items {\n\t\ttotal += item.Price * Cents(item.Quantity)\n\t}\n\treturn total\n}\n```\n\n"
    "`go test ./internal/cart -count=500` now passes every run. The API still renders `59.97`; only the internal type changed.")

# 3. Dark mode, merged pull request.
c = chat("dark-mode", "Dark mode for the settings screen", 60 * 26, "mobile-app", project="mobile",
         about="The settings screen had hard coded colors. It reads the theme now and follows the system appearance. Pull request #61 is merged.",
         summary="Settings now follows the system appearance. The pull request is merged.",
         pr=("mobile-app", "settings-dark-mode", 61, "merged", "Settings screen follows the system appearance",
             *diff_stats(DARK_MODE_DIFF), 2))
chats.append(c)
t = Turn(c, 60 * 27)
t.user("The settings screen ignores dark mode. Every other screen follows the system setting.")
n, a, r, p = execute("grep -rn \"#FFFFFF\\|#000000\" src/screens/Settings | wc -l", "5\n", [["grep", "#FFFFFF\\|#000000", "src/screens/Settings"], ["wc", "-l"]], 180)
t.tool("Other screens read colors from the theme. Settings probably has literals.", n, a, r, p)
t.reply("Five hard coded colors explain it.",
    "Settings had 5 hard coded colors. I replaced them with theme tokens:\n\n"
    "1. Backgrounds use `theme.surface` and `theme.surfaceRaised`.\n"
    "2. Text uses `theme.content` and `theme.contentSecondary`.\n"
    "3. The dividers use `theme.border`.\n\n"
    "Screenshots for both appearances are on the pull request, which is merged.")

# 4. A question with no workspace.
c = chat("deploys", "Explain how deploys reach production", 60 * 74, model=MODEL_DEEP,
         about="How a merge to main reaches production: build, staging, canary, rollout.",
         summary="Explained the path from a merge to production.")
chats.append(c)
t = Turn(c, 60 * 74 + 3, MODEL_DEEP)
t.user("I am new to the team. How does a merged pull request get to production?")
t.reply("No workspace is attached, so answer from the pipeline as the team documents it.",
    "A merge to `main` reaches production in four steps:\n\n"
    "1. **Build.** CI builds one container image per service and tags it with the commit.\n"
    "2. **Staging.** The image deploys to staging on its own and the smoke tests run against it.\n"
    "3. **Canary.** Five percent of production traffic moves to the new image for ten minutes.\n"
    "4. **Rollout.** If error rates hold, the rest follows. If not, the canary rolls back by itself.\n\n"
    "> Nothing needs a person unless the canary fails.\n\n"
    "To see where a change is, open its commit on `main` and follow the checks.")

# 5. Release notes on a stopped workspace.
c = chat("release-notes", "Draft release notes for 4.2", 60 * 24 * 8, "docs-site", source="user",
         about="A draft of the 4.2 release notes, grouped into New and Fixed, in docs/releases/4.2.md.",
         summary="Drafted the 4.2 release notes from the merged pull requests.")
chats.append(c)
t = Turn(c, 60 * 24 * 8 + 4)
t.user("Draft the release notes for 4.2 from what merged since 4.1.")
n, a, r, p = execute("git log v4.1.0..main --merges --oneline | wc -l", "17\n", [["git", "log", "v4.1.0..main", "--merges", "--oneline"], ["wc", "-l"]], 240)
t.tool("Count what merged since the last tag.", n, a, r, p)
t.reply("Seventeen merges. Group them for readers, not by pull request.",
    "## 4.2\n\n### New\n\n- Checkout shows the delivery estimate before payment.\n- Saved carts sync between devices.\n\n"
    "### Fixed\n\n- Totals no longer round differently between the cart and the receipt.\n- The settings screen follows the system appearance.\n\n"
    "The draft is in `docs/releases/4.2.md`.")

# 6. Archived.
c = chat("image-spike", "Spike: try the new image pipeline", 60 * 24 * 20, "mobile-app", archived=True,
         about="A spike on the new image pipeline: faster, but it drops EXIF orientation.",
         summary="The new pipeline is faster but drops EXIF data. Not adopting it yet.")
chats.append(c)
t = Turn(c, 60 * 24 * 20 + 2)
t.user("Try the new image pipeline on the product photos and tell me if it is worth switching.")
t.reply("A short spike, so a short answer.",
    "Not yet. Resizing is about twice as fast, but the pipeline drops EXIF orientation, so portrait photos come out rotated. "
    "Worth another look when that is fixed upstream.")

write("chats", chats)
write("messages", messages)

# Scripted replies to a message the user sends, played in order and repeated.
def step(role, *parts):
    s = {"role": role, "content": list(parts)}
    if role == "assistant":
        s["usage"] = {"input_tokens": 260, "output_tokens": 120, "total_tokens": 14200, "reasoning_tokens": 45,
                      "cache_read_tokens": 13820, "context_limit": 200000}
    return s

def scripted_tool(call_id, thinking, name, args, result, parsed=None):
    call = {"type": "tool-call", "tool_call_id": call_id, "tool_name": name, "args": args}
    if parsed: call["parsed_commands"] = parsed
    return [step("assistant", {"type": "reasoning", "text": thinking}, call),
            step("tool", {"type": "tool-result", "tool_call_id": call_id, "tool_name": name, "result": result})]

replies = []

# 1. A shell command, then a summary.
n, a, r, p = execute("git status --short && git log --oneline -n 3", " M internal/checkout/handler.go\n M internal/checkout/handler_test.go\n4c1d9aa Wire the platform limiter into checkout\n9e02b17 Add Retry-After to the 429 response\n71f3c05 Cover a limiter outage\n", [["git", "status", "--short"], ["git", "log", "--oneline", "-n", "3"]], 260)
replies.append({"summary": "Checked the branch and proposed running the checkout tests.", "steps":
    scripted_tool("call_demo0001", "Check the state of the repository before changing anything.", n, a, r, p) + [
    step("assistant", {"type": "reasoning", "text": "Two files are modified and not committed. Report that and propose the next step."},
         {"type": "text", "text":
          "Here is where the branch stands.\n\n"
          "- Two files have uncommitted changes: `internal/checkout/handler.go` and its test.\n"
          "- The last three commits wire the limiter into checkout, add `Retry-After`, and cover a limiter outage.\n\n"
          "Before going further I would run the package tests:\n\n"
          "```sh\ngo test ./internal/checkout/...\n```\n\n"
          "Say the word and I will run them and commit the result."})]})

# 2. A file read, an edit with a diff, then a summary.
README = HOME + "storefront-api/README.md"
n, a, r, p = read(README, ["# storefront-api", "", "The checkout and cart service.", "", "## Run", "", "    make dev"])
reading = scripted_tool("call_demo0002", "The README is the first thing a new contributor reads. Look at what it says now.", n, a, r)
n, a, r, p = edit(README, "## Run\n\n    make dev", "## Run\n\nYou need Go 1.24 and Docker.\n\n    make dev\n\nThe service listens on port 8080.",
    "--- " + README + "\n+++ " + README + "\n@@ -4,4 +4,8 @@\n \n ## Run\n \n+You need Go 1.24 and Docker.\n+\n     make dev\n+\n+The service listens on port 8080.\n")
editing = scripted_tool("call_demo0003", "The run section has one command and no prerequisites. Add them.", n, a, r)
replies.append({"summary": "Added the prerequisites and the port to the README's run section.", "steps": reading + editing + [
    step("assistant", {"type": "reasoning", "text": "Summarize the change in a table."},
         {"type": "text", "text":
          "I updated the run section of the README.\n\n"
          "| Before | After |\n|---|---|\n| One command with no context | The prerequisites, the command and the port |\n\n"
          "The change is in the working tree and is not committed yet."})]})

# 3. No tools.
replies.append({"summary": "Laid out an approach and asked where to start.", "steps": [
    step("assistant", {"type": "reasoning", "text": "No tool is needed yet. Lay out the approach and ask where to start."},
         {"type": "text", "text":
          "Understood. Here is how I would approach it:\n\n"
          "1. Reproduce the current behavior so there is a baseline.\n"
          "2. Make the smallest change that fixes it, with a test that fails before and passes after.\n"
          "3. Run the full suite and open a pull request.\n\n"
          "I have not changed anything yet. Which part should I start with?"})]})

# 4. A test run, then a summary with a table.
n, a, r, p = execute("go test ./... 2>&1 | tail -n 5", "ok  \tstorefront/internal/cart\t0.391s\nok  \tstorefront/internal/checkout\t0.412s\nok  \tstorefront/internal/config\t0.105s\nok  \tstorefront/internal/platform/limiter\t0.208s\n", [["go", "test", "./..."], ["tail", "-n", "5"]], 6480)
replies.append({"summary": "Ran the test suite. Every package passes.", "steps":
    scripted_tool("call_demo0004", "Run the whole suite so the answer rests on a fresh result.", n, a, r, p) + [
    step("assistant", {"type": "reasoning", "text": "Everything passes. Report the result per package."},
         {"type": "text", "text":
          "The suite is green.\n\n"
          "| Package | Result | Time |\n|---|---|---|\n"
          "| `internal/cart` | pass | 0.39s |\n| `internal/checkout` | pass | 0.41s |\n"
          "| `internal/config` | pass | 0.11s |\n| `internal/platform/limiter` | pass | 0.21s |\n\n"
          "Nothing else needs attention before the next change."})]})
# 5. No tools: a question back.
replies.append({"summary": "Asked two questions before starting.", "steps": [
    step("assistant", {"type": "reasoning", "text": "The request leaves two things open. Ask before doing anything."},
         {"type": "text", "text":
          "Happy to. Two questions first, so I do not guess:\n\n"
          "- Is there a deadline, or is this for when there is time?\n"
          "- Should the change be one pull request, or split so it is easier to review?\n\n"
          "If you would rather I pick, I will keep it small and put it in one pull request."})]})
write("replies", replies)

# What a chat created in the demo starts from. The server fills in the rest.
write("new-chat", chat("new", "", 0))

# Projects, with the icons the server would serve for them.
def project(key, name, description, days, members, groups, everyone):
    return {"id": uid("project-" + key), "organization_id": ORG_ID, "owner_id": USER_ID, "name": name,
            "description": description, "icon": f"/icon/demo-{key}.png", "limit_templates": False, "templates": [],
            "hidden_template_count": 0, "member_count": members, "group_count": groups,
            "shared_with_everyone": everyone, "created_at": ago(days=days), "updated_at": ago(days=days),
            "permissions": {"update": True, "delete": True, "share": False}}
# Another member's project shared with the demo user. Its ids match the
# hand-written project-acls.json, which names its owner.
SHARED_PROJECT = {
    "id": "0b5c7a2e-6f1d-5a3c-8e9b-4d2f6a7c1e05", "organization_id": ORG_ID,
    "owner_id": "5e8a1f3c-2b7d-5c4e-9a6f-8d1b3e5c7a92", "name": "Design system",
    "description": "Shared components and tokens.", "icon": "/icon/github.svg", "limit_templates": False, "templates": [],
    "hidden_template_count": 0, "member_count": 2, "group_count": 0, "shared_with_everyone": False,
    "created_at": ago(days=44), "updated_at": ago(days=44),
    "permissions": {"update": False, "delete": False, "share": False},
}
write("projects", [
    project("storefront", "Storefront", "The checkout and cart service.", 30, 1, 1, True),
    project("mobile", "Mobile app", "The shopping app for phones.", 18, 1, 0, False),
    SHARED_PROJECT,
])
write("project-instructions", {
    uid("project-storefront"): {
        "project_id": uid("project-storefront"),
        "instructions": "Run `go test ./...` before opening a pull request.\nMoney is integer cents, never a float.\n",
        "updated_by": {"id": USER_ID, "username": USERNAME, "name": USER_NAME, "avatar_url": ""},
        "updated_at": ago(days=12),
    },
})

def icon(name, background, mark):
    """A flat 96 px PNG: a disc with a square mark, written without an image library."""
    size, rows = 96, []
    for y in range(size):
        row = bytearray([0])
        for x in range(size):
            dx, dy = x - 47.5, y - 47.5
            if abs(dx) < 17 and abs(dy) < 17: row += bytes(mark) + b"\xff"
            elif dx * dx + dy * dy < 46 * 46: row += bytes(background) + b"\xff"
            else: row += b"\x00\x00\x00\x00"
        rows.append(bytes(row))
    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    with open(os.path.join(OUT, name + ".png"), "wb") as f:
        f.write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", size, size, 8, 6, 0, 0, 0))
                + chunk(b"IDAT", zlib.compress(b"".join(rows), 9)) + chunk(b"IEND", b""))
icon("icon-storefront", (0x1d, 0x4e, 0x89), (0xf4, 0xb9, 0x42))
icon("icon-mobile", (0x1b, 0x7f, 0x5c), (0xf2, 0xf2, 0xf2))

# Spend, cost and git.
write("ai-spend", {
    "user_id": USER_ID, "effective_group_id": None,
    "effective_budget": {"spend_limit_micros": 50_000_000, "limit_source": "group"},
    "period_start": ago(days=12), "period_end": ago(days=-18), "current_spend_micros": 18_420_000,
})
costs = {"rate-limit": (2_316_400, 14), "flaky-test": (742_900, 6), "dark-mode": (388_100, 3), "deploys": (96_300, 1),
         "release-notes": (254_700, 3), "image-spike": (61_200, 1)}
write("chat-costs", {uid("chat-" + key): {"chat_id": uid("chat-" + key), "total_cost_micros": micros, "request_count": count,
                                           "unpriced_request_count": 0} for key, (micros, count) in costs.items()})

def diff_contents(key, repo, branch, number, diff):
    return {"chat_id": uid("chat-" + key), "provider": "github", "remote_origin": ORIGIN + repo + ".git", "branch": branch,
            "pull_request_url": f"{ORIGIN}{repo}/pull/{number}", "diff": diff}
write("chat-diffs", {
    uid("chat-rate-limit"): diff_contents("rate-limit", "storefront-api", "checkout-rate-limit", 128, RATE_LIMIT_DIFF),
    uid("chat-dark-mode"): diff_contents("dark-mode", "mobile-app", "settings-dark-mode", 61, DARK_MODE_DIFF),
})

# The working tree of each running workspace, as its agent's git watch reports it.
HANDLER_WORKING = [l.replace("allowing request", "letting the order through") for l in HANDLER_BRANCH]
TEST_WORKING = TEST_BRANCH + ["", "func TestCreateSetsNoRetryAfterWhenAllowed(t *testing.T) {",
    "\th := newTestHandler(t, allowAll{})", "\tres := httptest.NewRecorder()", "\th.Create(res, newCheckoutRequest(t))",
    "\tif got := res.Header().Get(\"Retry-After\"); got != \"\" {", "\t\tt.Fatalf(\"Retry-After = %q, want none\", got)", "\t}", "}"]
write("git", {
    WS["storefront-api"]["id"]: [{
        "repo_root": HOME + "storefront-api", "branch": "checkout-rate-limit", "remote_origin": ORIGIN + "storefront-api.git",
        "unified_diff": file_diff("internal/checkout/handler.go", HANDLER_BRANCH, HANDLER_WORKING)
                        + file_diff("internal/checkout/handler_test.go", TEST_BRANCH, TEST_WORKING),
    }],
    WS["mobile-app"]["id"]: [{
        "repo_root": HOME + "mobile-app", "branch": "main", "remote_origin": ORIGIN + "mobile-app.git", "unified_diff": "",
    }],
})

# Agent settings as a member sees them.
provider_summary = {"id": PROVIDER, "type": "openai-compat", "name": "demo", "display_name": "Demo models", "icon": "",
                    "enabled": True, "deleted": False}
write("ai-providers", [{"id": PROVIDER, "type": "openai-compat", "name": "demo", "display_name": "Demo models", "enabled": True}])
write("provider-keys", [{"provider": provider_summary, "has_user_api_key": False, "has_provider_api_key": True,
                         "byok_enabled": False}])
write("model-overrides", {"overrides": []})
def personal(context):
    # `defaultChatPersonalModelOverrideMode`.
    return {"context": context, "mode": "chat_default" if context == "root" else "deployment_default",
            "model_config_id": "", "is_set": False}
write("personal-model-overrides", {
    "enabled": True, "root": personal("root"), "general": personal("general"), "explore": personal("explore"),
    "deployment_defaults": {"general": {"context": "general", "model_config_id": ""},
                            "explore": {"context": "explore", "model_config_id": ""}},
})
write("skill-preferences", {"members_can_disable_skills": True, "all_skills_disabled": False, "disabled_skill_ids": []})
SKILL = """---
name: release-notes
description: Draft release notes from the pull requests merged since the last tag.
---

List the merges since the last tag, group them into New and Fixed for readers, and write the draft to `docs/releases/`.
"""
write("skills", [{"id": uid("skill-release-notes"), "name": "release-notes",
                  "description": "Draft release notes from the pull requests merged since the last tag.", "enabled": True,
                  "display_name": "", "action": False, "model_invocable": True,
                  "created_at": ago(days=25), "updated_at": ago(days=25), "content": SKILL}])
write("inbox", {"notifications": [], "unread_count": 0})
