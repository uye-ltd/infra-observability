.PHONY: init up down build logs status agent-token test test-config test-stack test-login lint

COMPOSE = docker compose -f docker/docker-compose.yml
SERVICE ?= grafana

# Generate local secrets in docker/.env, keeping any existing file.
init:
	./scripts/init-env.sh

up: init
	$(COMPOSE) up -d --wait

down:
	$(COMPOSE) down

# Build images for local development. The server receives signed images through infra-ansible.
build:
	$(COMPOSE) build --pull

logs:
	$(COMPOSE) logs -f $(SERVICE)

status:
	$(COMPOSE) ps

# Issue a read-only Grafana HTTP API token for one agent. Printed once, never stored.
agent-token:
	@test -n "$(NAME)" || { echo 'Usage: make agent-token NAME=<agent-name>'; exit 1; }
	@./scripts/agent-token.sh "$(NAME)"

test: test-config lint test-stack test-login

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

# Real Grafana logins through the published Keycloak images (about three minutes).
test-login:
	tests/login.sh
