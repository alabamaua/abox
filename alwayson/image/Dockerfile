# alwayson for abox (standalone Deployment and Agent Substrate actor): the
# alwayson binary plus the two stdio MCP servers it starts, as it does on a
# laptop: github-mcp-server and kubernetes-mcp-server (--mcp-server=<name>=cmd:...),
# and the Claude Code CLI for --llm=claude-cli (ALWAYSON_LLM=claude).
# The alwayson source comes in as the named build context "alwayson"
# (make alwayson-image: the public repository by default).
FROM golang:1.27-alpine AS build
WORKDIR /src
COPY --from=alwayson go.mod go.sum ./
RUN go mod download
COPY --from=alwayson . .
RUN CGO_ENABLED=0 go build -trimpath -ldflags="-s -w" -o /alwayson ./cmd/alwayson

FROM ghcr.io/github/github-mcp-server:v2.3.0 AS github
FROM quay.io/containers/kubernetes_mcp_server:v0.1.3 AS kubernetes

# Claude Code native binary (musl build on Alpine), resolved out of the
# installer's versions directory so the runtime image holds one plain file.
FROM alpine:3.22 AS claude
RUN apk add --no-cache bash curl libgcc libstdc++ ripgrep
RUN curl -fsSL https://claude.ai/install.sh | bash \
 && cp -L /root/.local/bin/claude /claude \
 && /claude --version

# alpine: a shell for the entrypoint (kubeconfig for the actor), and the C++
# runtime and ripgrep the Claude Code binary needs.
FROM alpine:3.22
RUN apk add --no-cache libgcc libstdc++ ripgrep ca-certificates
COPY --from=build /alwayson /usr/local/bin/alwayson
COPY --from=github /server/github-mcp-server /usr/local/bin/github-mcp-server
COPY --from=kubernetes /app/kubernetes-mcp-server /usr/local/bin/kubernetes-mcp-server
COPY --from=claude /claude /usr/local/bin/claude
# Seed prompts: --reflection-prompt-seed / --chat-prompt-seed write them into
# x-ray (type=prompt, memory_key=prompt:<name>) only if they are missing.
COPY --from=alwayson docs/reflection-system-prompt.md docs/chat-system-prompt.md /etc/alwayson/prompts/
COPY k8s-mcp.toml /etc/alwayson/k8s-mcp.toml
COPY entrypoint.sh /entrypoint.sh
USER 65532:65532
# The CLI keeps its state in $HOME (an emptyDir at /tmp), never updates
# itself and makes no calls beyond the model API.
ENV HOME=/tmp \
    DISABLE_AUTOUPDATER=1 \
    CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1 \
    USE_BUILTIN_RIPGREP=0
ENTRYPOINT ["/entrypoint.sh"]
