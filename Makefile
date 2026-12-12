.PHONY: init up down build logs status agent-token test test-config test-stack lint

COMPOSE = docker compose -f docker/docker-compose.yml
SERVICE ?= grafana

# Server-only docker/.env with generated secrets; kept if it already exists.
init:
	./scripts/init-env.sh

up: init
	$(COMPOSE) up -d --wait

down:
	$(COMPOSE) down

# Local development only. On the server the infra-ansible executor deploys signed GHCR images; a local build
# would be unsigned yet carry the same tag, defeating the signature check.
build:
	$(COMPOSE) build --pull

logs:
	$(COMPOSE) logs -f $(SERVICE)

status:
	$(COMPOSE) ps

# Issue a read-only Grafana token for one agent (HTTP API and MCP). Printed once, never stored.
agent-token:
	@test -n "$(NAME)" || { echo 'Usage: make agent-token NAME=<agent-name>'; exit 1; }
	@./scripts/agent-token.sh "$(NAME)"

test: test-config lint test-stack

# No running stack needed: invariants, config validators, alert rule tests, promotion gate.
test-config:
	tests/config.sh
	tests/validate-configs.sh
	tests/promote-images.sh

lint:
	tests/lint.sh

# Builds every image and runs the whole stack through a socket proxy (about two minutes).
test-stack:
	tests/stack.sh
