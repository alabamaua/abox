#!/usr/bin/env bash
# usage: mcp.sh <tokenfile> <path> <tool> '<json args>'   (path: /mcp/admin or /mcp/t/<tenant>)
# tool "-" lists tools
set -euo pipefail
TOK=$(cat "$1"); URL="http://127.0.0.1:18080$2"; H=(-sS -H "Host: xray.localtest.me" -H "Authorization: Bearer $TOK" -H 'Content-Type: application/json' -H 'Accept: application/json, text/event-stream')
hdr=$(mktemp); trap 'rm -f $hdr' EXIT
curl "${H[@]}" -D "$hdr" -o /dev/null "$URL" -d '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"cli","version":"0"}}}'
SID=$(grep -i '^mcp-session-id:' "$hdr" | tr -d '\r' | cut -d' ' -f2); [ -n "$SID" ] && H+=(-H "Mcp-Session-Id: $SID")
curl "${H[@]}" -o /dev/null "$URL" -d '{"jsonrpc":"2.0","method":"notifications/initialized"}'
if [ "$3" = "-" ]; then body='{"jsonrpc":"2.0","id":2,"method":"tools/list"}'
else body=$(jq -nc --arg n "$3" --argjson a "${4:-{\}}" '{jsonrpc:"2.0",id:2,method:"tools/call",params:{name:$n,arguments:$a}}'); fi
curl "${H[@]}" "$URL" -d "$body" | sed -n 's/^data: //p;/^{/p'
