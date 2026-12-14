help:
	@echo "Available targets:"
	@echo "  run        - Bootstrap the full environment (install tools, provision cluster)"
	@echo "  down       - Destroy the cluster and all resources"
	@echo "  push       - Bump patch version, tag, and push to trigger CI"
	@echo "  tools      - Install necessary tools only"
	@echo "  tofu       - Initialize OpenTofu"
	@echo "  apply      - Apply OpenTofu configuration"
	@echo "  seed       - Create the kagent/Substrate Secrets (CA pools, DB passwords, OPENAI_API_KEY or ANTHROPIC_API_KEY)"
	@echo "  fix-egress - Repair nested-Docker egress (Codespaces) and verify nodes"
	@echo "  alwayson-image - Build the alwayson image and load it into kind"
	@echo "  alwayson       - Run alwayson as a Deployment (alwayson/standalone)"
	@echo "  alwayson-actor - Run alwayson as an Agent Substrate actor (alwayson/substrate)"
	@echo "                   ALWAYSON_LLM=claude: Claude (ANTHROPIC_API_KEY) instead of Gemini"

run:
	@bash scripts/setup.sh

tools:
	@curl -fsSL https://get.opentofu.org/install-opentofu.sh | sh -s -- --install-method standalone
	@curl -sS https://webi.sh/k9s | bash
	@ARCH=$$(uname -m | sed 's/x86_64/amd64/;s/aarch64/arm64/'); \
	  OS=$$(uname -s | tr '[:upper:]' '[:lower:]'); \
	  curl -fsSLo /tmp/kind "https://kind.sigs.k8s.io/dl/v0.33.0/kind-$$OS-$$ARCH" && \
	  sudo install -m 0755 /tmp/kind /usr/local/bin/kind && rm -f /tmp/kind

seed:
	@bash scripts/seed.sh

fix-egress:
	@bash scripts/fix-egress.sh
	@bash scripts/fix-egress.sh verify abox

# alwayson: source from the public repository unless ALWAYSON_SRC names a
# checkout (ALWAYSON_SRC=../alwayson) or a git ref (repo.git\#branch).
# ALWAYSON_LLM picks the model: gemini (GEMINI_API_KEY) or claude
# (ANTHROPIC_API_KEY, --llm=claude-cli). The public repository has no
# claude-cli backend, so with claude the source defaults to the fork: the
# checkout ../alwayson if there is one, otherwise its repository.
CLUSTER               ?= abox
ALWAYSON_LLM          ?= gemini
ALWAYSON_CLAUDE_MODEL ?= sonnet
ifeq ($(ALWAYSON_LLM),claude)
ALWAYSON_SRC ?= $(if $(wildcard ../alwayson/internal/llm/claudecli.go),../alwayson,https://github.com/alabamaua/alwayson.git)
else
ALWAYSON_SRC ?= https://github.com/triageagent-dev/alwayson.git
endif
export ALWAYSON_LLM ALWAYSON_CLAUDE_MODEL

alwayson-check:
	@case "$(ALWAYSON_LLM)" in gemini|claude) ;; \
	  *) echo "ALWAYSON_LLM must be gemini or claude, not '$(ALWAYSON_LLM)'" >&2; exit 1 ;; esac
	@echo "$(ALWAYSON_CLAUDE_MODEL)" | grep -Eq '^[A-Za-z0-9._@-]+$$' \
	  || { echo "ALWAYSON_CLAUDE_MODEL has characters a model name does not use" >&2; exit 1; }
	@if [ "$(ALWAYSON_LLM)" = claude ] && [ -d "$(ALWAYSON_SRC)" ] && [ ! -f "$(ALWAYSON_SRC)/internal/llm/claudecli.go" ]; then \
	  echo "$(ALWAYSON_SRC) has no --llm=claude-cli backend (internal/llm/claudecli.go)" >&2; exit 1; fi

alwayson-image: alwayson-check
	@docker build --build-context alwayson=$(ALWAYSON_SRC) -t alwayson-incluster:dev alwayson/image
	@kind load docker-image alwayson-incluster:dev --name $(CLUSTER)

alwayson: alwayson-image
	@kubectl kustomize $(if $(filter claude,$(ALWAYSON_LLM)),alwayson/standalone-claude,alwayson/standalone) \
	  | sed 's/--claude-model=sonnet$$/--claude-model=$(ALWAYSON_CLAUDE_MODEL)/' | kubectl apply -f -
	@kubectl -n alwayson rollout restart deploy/alwayson
	@kubectl -n alwayson rollout status deploy/alwayson --timeout=3m

alwayson-actor: alwayson-image
	@bash alwayson/substrate/deploy.sh

tofu:
	@cd bootstrap && tofu init

apply:
	@cd bootstrap && tofu apply -auto-approve

down:
	@cd bootstrap && tofu destroy -auto-approve

push:
	@git fetch origin --tags --force
	$(eval TAG=$(shell git tag --list 'v*' | sort -V | tail -1 | sed 's/^v//' || echo "0.0.0"))
	$(eval MAJOR=$(shell echo $(TAG) | cut -d. -f1))
	$(eval MINOR=$(shell echo $(TAG) | cut -d. -f2))
	$(eval PATCH=$(shell echo $(TAG) | cut -d. -f3))
	$(eval NEW_TAG=v$(MAJOR).$(MINOR).$(shell echo $$(($(PATCH)+1))))
	@git tag $(NEW_TAG)
	@git push origin main $(NEW_TAG)
	@echo "Tagged and pushed $(NEW_TAG)"

.PHONY: alwayson-check alwayson-image alwayson alwayson-actor
