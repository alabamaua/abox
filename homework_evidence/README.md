# Homework evidence: x-ray multi-tenant memory on abox

Captured 2026-12-14 (UTC) on a local KinD cluster, `kind-abox`, from branch `kagent-1.0-lab`
(based on [den-vasyliev/abox `kagent-1.0`](https://github.com/den-vasyliev/abox/tree/kagent-1.0)).
All four steps were done and checked against the running cluster. Every agent token in these files is
redacted (`xat_…REDACTED`).

| # | Task | Result | Evidence |
|---|---|---|---|
| 1 | Deploy on own infrastructure | KinD cluster with 3 nodes; kagent, Agent Substrate, x-ray and agentgateway HelmReleases Ready | [01-deploy.txt](01-deploy.txt) |
| 2 | x-ray auth in multi-tenant mode (2 MCP calls) | `tenant_create` + `agent_create`; each token reaches only its own tenant | [02-xray-auth.txt](02-xray-auth.txt) |
| 3 | Always-on agent on remote memory (2 parameters) | alwayson writes to and reads from tenant `alwayson` | [03-agent-remote-memory.txt](03-agent-remote-memory.txt), [screenshots](screenshots/) |
| 4 | Memory management: remember / analyze / forget | 3 memories + 1 note written, recalled, updated and forgotten | [04-memory-management.txt](04-memory-management.txt) |

---

## 1. Deployment

Cluster `kind-abox` (Kubernetes v1.37.0: 1 control-plane, 2 workers), installed with `make run`. Flux keeps
it in sync from OCI artifacts.

| HelmRelease | Chart | Ready |
|---|---|---|
| agentgateway | agentgateway 1.8.1 | True |
| substrate, substrate-atelet, substrate-crds | 1.0.1 | True |
| kagent, kagent-crds | 1.0.1 | True |
| xray | xray 2.12.0 | True |
| ego | ego 0.8.3 | **False**: chart not found on ghcr.io (not part of this homework) |

x-ray runs in token mode (`serve-snapshots -store=cells -require-token`), so every route except
`/healthz` and `/login` needs an agent token.

## 2. x-ray auth in multi-tenant mode

x-ray creates an `admin` agent on first start and prints its token once to its log:

```bash
kubectl -n xray logs deploy/xray -c xray | grep -A4 'X-Ray: no working admin'
```

With that token, **two MCP calls on `/mcp/admin`** create a tenant (an isolated memory map) and an agent
that may use only that tenant:

```jsonc
// call 1: tenant_create
{"tenant": "homework", "name": "Homework memory"}
// -> {"created": {"key": "homework", ...}, "endpoint": "/mcp/t/homework"}

// call 2: agent_create  (tenants is a comma-separated STRING, not a JSON list)
{"agent": "student", "tenants": "homework", "ttl": "30d"}
// -> {"agent": "student", "expires": "2027-01-13T21:25:54Z", "token": "xat_…REDACTED",
//     "note": "shown once; X-Ray keeps only its hash"}
```

`02-xray-auth.txt` also repeats both calls live with a demo tenant `evidence`, then deletes it.

**Isolation** (HTTP status of the MCP `initialize` call):

| Token | `/mcp/t/homework` | `/mcp/t/evidence` | `/mcp/t/alwayson` | `/mcp/admin` |
|---|---|---|---|---|
| `student` (tenant homework) | **200** | 401 | 401 | 401 |
| `evidence-agent` (tenant evidence) | 401 | **200** | 401 | n/a |
| `evidence-agent` after `agent_delete` | n/a | 401 | n/a | n/a |

The same token for `alwayson` (tenant `alwayson`) is created by these two calls and stored in Secret
`alwayson-xray` (step 3).

## 3. Always-on agent on remote memory

The always-on agent [alwayson](https://github.com/triageagent-dev/alwayson) runs as Deployment
`alwayson/alwayson`, on Claude Sonnet (`--llm=claude-cli`). It points at x-ray with **two parameters**:

| Parameter | Value |
|---|---|
| `--mcp-server` | `xray=http://xray.xray.svc.cluster.local/mcp/t/alwayson` (the tenant endpoint) |
| `MCP_XRAY_TOKEN` | agent token for tenant `alwayson`, from Secret `alwayson-xray` via `envFrom` |

**Proof:**

- **Log:** `mcp server connected` (server `xray`, 12 memory tools), `xrayConnected: true`,
  `loaded usage buckets from x-ray memory`, `seeded reflection system prompt into x-ray memory`, and
  repeated `replaced memory notes` as the agent updates its usage notes.
- **Its notes in map `mem.alwayson`:** `usage sonnet 2026-12-14`, `health abox`,
  `system prompt chat-system-prompt`, `system prompt reflection-system-prompt`.
- **Screenshots:**
  - [`alwayson-ui-chat-memory.png`](screenshots/alwayson-ui-chat-memory.png): asked "do u have access to
    memory?", the agent lists what it read from x-ray: the health note, the usage note, and the seeded
    prompts.
  - [`alwayson-ui-chat-github.png`](screenshots/alwayson-ui-chat-github.png): the same chat, with the agent
    using its read-only GitHub MCP.
  - [`xray-ui-mem-alwayson-map.png`](screenshots/xray-ui-mem-alwayson-map.png): the x-ray viewer at
    `xray.localtest.me/ui`, map `mem.alwayson`, with 4 memory items.
  - [`xray-ui-mem-alwayson-prompt.png`](screenshots/xray-ui-mem-alwayson-prompt.png): one of them opened:
    the chat system prompt the agent seeded.

**Fix needed on the way** (commit `3255b13`): reflection first failed with
`system prompt not found in x-ray memory (memory_key prompt:reflection-system-prompt)`. alwayson reads
its prompts from the memory map, and a fresh tenant has none. The image now carries
`docs/reflection-system-prompt.md` and `docs/chat-system-prompt.md`. Two flags then seed them into x-ray
on start if they are missing:

```yaml
- --reflection-prompt-seed=/etc/alwayson/prompts/reflection-system-prompt.md
- --chat-prompt-seed=/etc/alwayson/prompts/chat-system-prompt.md
```

## 4. Memory management

Run as agent `student` on `/mcp/t/homework` (map `mem.homework`). x-ray keeps two kinds of entry:

- **Memory:** has `project` + `name` and never expires. Saving the same project and name again replaces
  it.
- **Note:** has no project or name. It expires after its `ttl` (7d by default) and is removed by its `qn`.

| Case | Call | Result (from `04-memory-management.txt`) |
|---|---|---|
| Starting state | `recall {}` | 1 entry: `abox/cluster-setup` (from the first run) |
| Remember a preference | `remember` project `evidence-run`, name `llm-choice`, type `feedback` | `expires: never`, notes: 2 |
| Remember a reference | `remember` name `gateway-access`, type `reference` | `expires: never`, notes: 3 |
| Remember a temporary note | `remember` title `ego chart missing`, attrs `about=ego,kind=incident`, ttl `24h` | expires 2026-12-15T21:42:25Z, notes: 4 |
| Analyze | `recall "what is broken in the cluster"` | `ego chart missing` ranked **1st** |
| Analyze | `recall "how do I connect to memory server"` | `Gateway access` ranked **1st** |
| Analyze | `recall "which model does the agent use?"` | `LLM choice` **not in the top 3** (see findings) |
| Update | `remember` the same project + name, model changed to opus | same `qn`, still 4 notes |
| Analyze after update | `recall "claude model"`, limit 1 | `LLM choice` with the new text |
| Forget a note | `forget {qn}` | notes: 3 |
| Forget memories | `forget {project, name}` ×2 | notes: 2, then 1 |
| After forget | `recall {}` | only `abox/cluster-setup` is left |
| Isolation | `student` → `/mcp/t/alwayson` | HTTP 401 |

## Findings

1. **Recall ranking is not reliable for short memories.** In the first run, "which model does the agent
   use?" ranked `llm-choice` first. In this run, with 4 entries, it was not in the top 3, while
   "claude model" found it at once. Recall is semantic but not exact: name the key word when it matters.
2. **`agent_create` accepts a bad `tenants` value without an error.** A JSON list (`["homework"]`)
   creates an agent with `tenants: null`. Every call then fails with 401, and nothing points at the
   cause.
3. **Deleting a tenant needs a confirmation.** `tenant_delete` refuses unless `confirm` repeats the
   tenant key.
4. **Tenant metadata is visible across tenants.** `get_graph_stats` with the `student` token returned
   server-wide metrics, including the name and search count of another tenant's map (`mem.alwayson`).
   Memory contents stayed isolated.
5. **Prompts must be seeded on a fresh tenant.** Without the seed flags, alwayson's reflection fails
   (fixed in `3255b13`).
6. **Gateway on KinD:** the `agentgateway-external` LoadBalancer stays `<pending>` without
   cloud-provider-kind. The scripts reach x-ray with a port-forward and `Host: xray.localtest.me`.

## Reproduce

```bash
kubectl -n agentgateway-system port-forward svc/agentgateway-external 18080:80 &
mkdir -p ~/.xray-tokens && chmod 700 ~/.xray-tokens && cd ~/.xray-tokens && umask 077
kubectl -n xray logs deploy/xray -c xray | grep -A4 'X-Ray: no working admin' \
  | grep -oE 'xat_[A-Za-z0-9_-]+' | head -1 > admin.token
# student.token: the token from agent_create {"agent":"student","tenants":"homework"}
cp /path/to/abox/homework_evidence/scripts/mcp.sh .
./mcp.sh admin.token /mcp/admin tenant_list '{}'
./mcp.sh student.token /mcp/t/homework recall '{"query":"cluster setup","limit":3}'
# regenerate all four transcripts:
/path/to/abox/homework_evidence/scripts/capture.sh
```

- `scripts/mcp.sh <tokenfile> <path> <tool|-> '<json>'`: a minimal MCP client over HTTP. It sends
  `initialize`, `notifications/initialized`, then `tools/list` (`-`) or `tools/call`.
- `scripts/capture.sh`: reruns every step and writes the `0N-*.txt` files with tokens redacted.

Tokens are never stored in this folder. Keep the token files out of git.
