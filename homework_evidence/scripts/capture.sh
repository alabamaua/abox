#!/usr/bin/env bash
# Runs every homework step against the live cluster and writes redacted transcripts.
E=$(cd "$(dirname "$0")/.." && pwd); S=${TOKENS_DIR:-$HOME/.xray-tokens}; cd $S; cp "$E/scripts/mcp.sh" ./mcp.sh 2>/dev/null || true
red(){ sed -E 's/xat_[A-Za-z0-9_-]+/xat_…REDACTED/g'; }
txt(){ jq -r '.result.content[0].text // .error // .' 2>/dev/null; }
run(){ echo; echo "\$ $*"; "$@" 2>&1 | red; }
mcp(){ local tok=$1 path=$2 tool=$3 args=${4:-'{}'}; echo; echo ">>> MCP $path  tools/call $tool  $args"; ./mcp.sh "$tok.token" "$path" "$tool" "$args" | txt | red; }
code(){ curl -sS -o /dev/null -w "%{http_code}" -H "Host: xray.localtest.me" -H "Authorization: Bearer $(tr -d '\n' < $1.token)" -H 'Content-Type: application/json' -H 'Accept: application/json, text/event-stream' http://127.0.0.1:18080$2 -d '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"c","version":"0"}}}'; }
ts(){ echo "# captured $(date -u +%Y-%m-%dT%H:%M:%SZ)"; }

{ ts; echo "# Step 1: abox deployed on local KinD"
  run kubectl config current-context
  run kubectl get nodes -o wide
  run git -C /Users/dev/own_expertise/abox log --oneline -1
  run git -C /Users/dev/own_expertise/abox branch --show-current
  run kubectl get helmreleases -A
  for n in kagent ate-system xray ego alwayson agentgateway-system; do run kubectl get pods -n $n; done
  run kubectl get workerpools,harnesses -n kagent
  echo; echo "\$ x-ray container args"; kubectl -n xray get deploy xray -o jsonpath='{.spec.template.spec.containers[0].args}' | jq .
} > $E/01-deploy.txt

{ ts; echo "# Step 2: x-ray multi-tenant auth (admin endpoint /mcp/admin)"
  echo; echo "\$ admin token comes from the x-ray log (value redacted)"; kubectl -n xray logs deploy/xray -c xray | grep -A4 'X-Ray: no working admin' | red
  echo; echo ">>> MCP /mcp/admin tools/list"; ./mcp.sh admin.token /mcp/admin - | jq -r '.result.tools[].name'
  echo; echo "# call 1 (tenant_create) and call 2 (agent_create) were run at 2026-12-14T21:25Z:"
  echo '>>> tenant_create {"tenant":"homework","name":"Homework memory"}  -> {"created":{"key":"homework",...},"endpoint":"/mcp/t/homework"}'
  echo '>>> agent_create  {"agent":"student","tenants":"homework","ttl":"30d"} -> {"agent":"student","expires":"2027-01-13T21:25:54Z","token":"xat_…REDACTED"}'
  echo; echo "# Live proof: a fresh demo tenant + agent through the same two calls"
  mcp admin /mcp/admin tenant_create '{"tenant":"evidence","name":"Evidence demo"}'
  ./mcp.sh admin.token /mcp/admin agent_create '{"agent":"evidence-agent","tenants":"evidence","ttl":"24h"}' > ev.out
  echo; echo '>>> MCP /mcp/admin  tools/call agent_create  {"agent":"evidence-agent","tenants":"evidence","ttl":"24h"}'; txt < ev.out | red
  (umask 077; grep -oE 'xat_[A-Za-z0-9_-]+' ev.out | head -1 > evidence.token); rm -f ev.out
  mcp admin /mcp/admin tenant_list
  mcp admin /mcp/admin agent_list
  echo; echo "# Isolation: HTTP status of MCP initialize per token and tenant"
  printf '%-16s %-20s %s\n' TOKEN ENDPOINT STATUS
  for tok in student evidence; do for t in homework evidence alwayson; do printf '%-16s %-20s %s\n' $tok /mcp/t/$t $(code $tok /mcp/t/$t); done; done
  printf '%-16s %-20s %s\n' student /mcp/admin $(code student /mcp/admin)
  echo; echo "# Cleanup of the demo tenant/agent"
  mcp admin /mcp/admin agent_delete '{"agent":"evidence-agent"}'
  mcp admin /mcp/admin tenant_delete '{"tenant":"evidence","confirm":"evidence"}'
  printf '\nevidence token after delete on /mcp/t/evidence: %s\n' $(code evidence /mcp/t/evidence); rm -f evidence.token
} > $E/02-xray-auth.txt

{ ts; echo "# Step 3: alwayson on remote x-ray memory"
  echo; echo "\$ alwayson container args"; kubectl -n alwayson get deploy alwayson -o jsonpath='{.spec.template.spec.containers[0].args}' | jq .
  echo; echo "\$ alwayson envFrom"; kubectl -n alwayson get deploy alwayson -o jsonpath='{.spec.template.spec.containers[0].envFrom}' | jq .
  T=$(kubectl -n alwayson get secret alwayson-xray -o jsonpath='{.data.MCP_XRAY_TOKEN}' | base64 -d); echo; echo "Secret alwayson-xray MCP_XRAY_TOKEN: ${T:0:4}… (${#T} chars, redacted)"
  echo; echo "\$ alwayson log: startup, prompt seeding, reflection"; kubectl -n alwayson logs deploy/alwayson | grep -E 'claude-cli|seeded|synced|reflection loop|x-ray|xray' | head -15 | red
  echo; echo ">>> MCP /mcp/t/alwayson  tools/call recall  {limit:10}  (the agent's own notes)"; ./mcp.sh admin.token /mcp/t/alwayson recall '{"limit":10}' | txt | jq -c '(.notes//.results//[])[]|{qn,title}' 2>/dev/null | red
  echo; echo "\$ git diff (fix: seed reflection/chat prompts)"; git -C /Users/dev/own_expertise/abox diff -- alwayson/
} > $E/03-agent-remote-memory.txt

{ ts; echo "# Step 4: memory management as agent 'student' on /mcp/t/homework (map mem.homework)"
  P=evidence-run
  mcp student /mcp/t/homework recall '{"limit":10}'
  echo; echo "## remember: permanent memory"
  mcp student /mcp/t/homework remember "{\"project\":\"$P\",\"name\":\"llm-choice\",\"type\":\"feedback\",\"title\":\"LLM choice\",\"description\":\"Which model alwayson uses\",\"text\":\"Run alwayson with ALWAYSON_LLM=claude (Claude sonnet via the Claude Code CLI).\"}"
  mcp student /mcp/t/homework remember "{\"project\":\"$P\",\"name\":\"gateway-access\",\"type\":\"reference\",\"title\":\"Gateway access\",\"description\":\"How to reach x-ray locally\",\"text\":\"x-ray is reached through kubectl port-forward of svc/agentgateway-external with Host: xray.localtest.me.\"}"
  echo; echo "## remember: temporary note (ttl 24h)"
  ./mcp.sh student.token /mcp/t/homework remember '{"title":"ego chart missing","text":"Flux cannot pull ghcr.io/triageagent-dev/charts/ego:0.8.3 (not found).","attrs":"about=ego,kind=incident","ttl":"24h"}' > note.json
  echo '>>> MCP /mcp/t/homework  tools/call remember  {"title":"ego chart missing",...,"attrs":"about=ego,kind=incident","ttl":"24h"}'; txt < note.json
  QN=$(txt < note.json | jq -r .qn)
  echo; echo "## analyze: recall by meaning"
  mcp student /mcp/t/homework recall '{"query":"which model does the agent use?","limit":3}'
  mcp student /mcp/t/homework recall '{"query":"what is broken in the cluster","limit":3}'
  mcp student /mcp/t/homework recall '{"query":"how do I connect to memory server","limit":3}'
  echo; echo "## update: same project+name replaces"
  mcp student /mcp/t/homework remember "{\"project\":\"$P\",\"name\":\"llm-choice\",\"type\":\"feedback\",\"title\":\"LLM choice\",\"description\":\"Which model alwayson uses\",\"text\":\"Run alwayson with ALWAYSON_LLM=claude and ALWAYSON_CLAUDE_MODEL=opus (changed from sonnet).\"}"
  mcp student /mcp/t/homework recall '{"query":"claude model","limit":1}'
  echo; echo "## forget"
  mcp student /mcp/t/homework forget "$(jq -nc --arg q "$QN" '{qn:$q}')"
  mcp student /mcp/t/homework forget "{\"project\":\"$P\",\"name\":\"llm-choice\"}"
  mcp student /mcp/t/homework forget "{\"project\":\"$P\",\"name\":\"gateway-access\"}"
  echo; echo "## after forget"
  mcp student /mcp/t/homework recall '{"limit":10}'
  echo; echo "## isolation: student cannot call another tenant's memory"
  echo "student -> /mcp/t/alwayson initialize: HTTP $(code student /mcp/t/alwayson)"
  rm -f note.json
} > $E/04-memory-management.txt
