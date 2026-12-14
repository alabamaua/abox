# Evidence: abox + AX lab (branch `feat/ax-studio-lab`)

Captured 2026-12-14 22:40–22:57 UTC on the kind cluster `kind-abox` (3 nodes, Kubernetes v1.37.0).
Raw outputs are in `cli/`, screenshots in `screenshots/`. Secrets were scanned for and are not included.

## 1. Deploy abox and fix the always-on agent's access to x-ray and the k8s/gh MCP

**Deployed.** Flux reports Ready for every HelmRelease: agentgateway 1.8.1, Substrate 1.0.1 (with atelet and podcert), kagent 1.0.1, ego 0.10.9, x-ray 2.12.0 and alwayson 0.2.x. All workload pods are Running. See `cli/01-cluster.txt`.

**The agent runs Claude and connects to all three MCP servers** (`cli/02-alwayson-mcp.txt`):

| MCP server | Endpoint | Tools |
|---|---|---|
| `xray` (recall-mcp) | `http://xray.xray.svc.cluster.local/mcp/t/alwayson` (token mode, tenant `alwayson`) | 12 |
| `k8s` (kubernetes-mcp-server) | in-cluster, read-only ClusterRole | 15 |
| `gh` (github-mcp-server v2.3.0) | `stdio --read-only`, `--github-owner=` (any owner) | 27 |

**End-to-end test** (`cli/03-alwayson-chat-mcp.sse`): one `POST /api/chat` made the model call all three servers:

```
tool k8s_pods_list_in_namespace {namespace: xray}
tool k8s_pods_list_in_namespace {namespace: ax-system}
tool gh_list_commits            {owner: den-vasyliev, repo: abox, perPage: 3}
tool xray_recall                {query: "abox workspace"}
done model=claude-sonnet-5-5
```

It answered with real data: the xray and ax-system pods, the 3 latest abox commits, and the "health abox" memory note.

**The same agent as an AX Task** (Substrate actor, sandboxed) reaches its services through the AX Gateway `alwayson`. Its egress rules allow `kubernetes.default` (TLS passthrough), `agentgateway-external` for x-ray, `api.anthropic.com`, and `api.github.com` with `raw.githubusercontent.com`. The gateway injects the credentials, so the task never holds the keys. Proof is in x-ray (`cli/04-xray-memory.txt`): tenant `alwayson-ate` (notes-map `d61ace…`) wrote a `health abox` note at 22:45 and a `usage claude-sonnet-5-5` note at 22:46. Both came after the actor was restored at 22:43:58, so the task reaches x-ray and Claude through the gateway. The X-Ray UI shows the same memory in `screenshots/xray-ui-memory.png`.

**What was fixed** (commits in `cli/08-branch-commits.txt`):
- **x-ray**: switched from dev mode to token mode, with a gateway route. Each copy of the agent has its own tenant and key: `alwayson` for the pod, `alwayson-ate` for the task.
- **GitHub owner check**: `--github-owner=` replaces the owner allowlist hardcoded to `triageagent-dev`, so gh calls work for any owner.
- **LLM**: moved from Gemini to Claude over the Messages API (alwayson fork, `--llm=anthropic`).
- **Egress header injection**: the Anthropic Go SDK sends `Authorization: Bearer`, so the gateway rule now replaces `Authorization` instead of `x-api-key`. Before this change the API returned 401.
- **Image pulls**: atelet pulls task images itself, so it uses `localhost:5001` names with `--localhost-registry-replacement`. The entrypoint is now executable for the image's user.

## 2. AX and AX Studio

- AX CLI `v0.4.0-rc.2` (API v1alpha1). The AX server and Postgres run in `ax-system` and are installed by Flux (`releases/ax.yaml`).
- AX Studio runs on the host at http://localhost:8080 (`make studio`). It uses the `ax-abox` wrapper so it attaches to `kind-abox` instead of creating `ax-local`. `screenshots/ax-studio-tasks.png` shows the tasks `alwayson`, `sample-sandbox` and `sample-6b77f8`, with the Workspaces and Gateways tab.
- Resources tried (`cli/05-ax-tasks.txt`): Tasks, Gateways (`alwayson`, 4 egress rules), Workspaces and Models (both empty), plus `describe` for each task.
- Known limits (README): `ax install` fails on this cluster because it expects the Envoy `atenet-router`. Studio only knows `ax-local`, which is why the wrapper exists.

## 3. Sample sandbox and the AX controllers

- `sample-sandbox` (image `ax-runner`, env `ENVIRONMENT=abox-ax-sandbox`) is Running with conditions `WorkspaceReady=True` and `Ready=True`. `sample-6b77f8`, made with Studio's "Try a sample task", is Suspended.
- **Isolation**: `ax ssh sample-sandbox` shows the kernel `Linux actor 4.19.0-gvisor`, so the task is a gVisor sandbox run by atelet in the `ax-pool` worker pods.
- **Suspend and resume** (`cli/06-ax-suspend-resume.txt`):
  - `ax suspend` → `TASK_STATE_SUSPENDED` (`Ready=False`, reason `Suspended`).
  - `ax resume` → `TASK_STATE_RUNNING` within about 1 s.
  - The file `/workspace/marker` (`keep-me`) survived the cycle.
  - The entrypoint ran again on resume: `/workspace/started` changed from 22:29:48 to 22:55:44.
- **Controller flow seen in the atelet logs**: AX Task → ATE template `ax-<hash>` → actor → atelet `Run`/`Restore` (snapshot restore with image-cache hit) → `Terminate` on reschedule. Actor stdout carries labels `ate.actor.*` in the `ax-pool` logs (`cli/07-ax-task-alwayson-actor.log`).
- CRDs installed: `workerpools`, `sandboxconfigs`, `csidriverconfigs` (`ate.dev`), plus kagent `sandboxtemplates` and `agenttemplates`.

## Open items
- The AX Task `alwayson` has no `spec.debug`, so `ax ssh` into it is refused. For that task, the x-ray notes are the proof that it works.
- The earlier actor (`3866982e`) logged `rejected by transport` x-ray calls at 22:40:03, just before it was rescheduled. The current actor (`8ab0e29d`) writes to x-ray fine.
