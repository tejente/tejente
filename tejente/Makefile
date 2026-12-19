# Tejente: run the release locally (see README "Run it (release)").
#
#   make help      list the targets
#   make init      create .env from .env.example with the two secrets already generated
#   make up        database + build + migrate + start (everything, in order)
#
# Every target that needs the environment loads `.env` itself (a shell `source`, so quoted values such as
# TEJENTE_MAIL_FROM="Red <red@example.com>" work); you do not have to export anything first.

SHELL      := /bin/bash
.DEFAULT_GOAL := help

REL        := _build/prod/rel/tejente/bin
DB_NAME    ?= tejente
LOAD_ENV   := set -a; [ -f .env ] && . ./.env; set +a;

.PHONY: help init check-env db-up db-create db-reset build migrate start stop up admin verify

help: ## This list
	@grep -E '^[a-z-]+:.*## ' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*## "}; {printf "  make %-10s %s\n", $$1, $$2}'

init: ## Create .env from .env.example, with SECRET_KEY_BASE and TEJENTE_VAULT_KEY generated (never overwrites)
	@if [ -f .env ]; then echo ".env already exists: left as it is"; exit 0; fi; \
	cp .env.example .env; \
	secret=$$(openssl rand -hex 48); vault=$$(openssl rand -base64 32); \
	perl -pi -e "s|^SECRET_KEY_BASE=\$$|SECRET_KEY_BASE=$$secret|; s|^TEJENTE_VAULT_KEY=\$$|TEJENTE_VAULT_KEY=$$vault|" .env; \
	echo ".env created. Now edit it: OPENROUTER_API_KEY, and TEJENTE_ADMIN_EMAIL / TEJENTE_ADMIN_PASSWORD (uncomment them)."

check-env: ## Check that the required variables are set
	@$(LOAD_ENV) missing=""; \
	for v in DATABASE_URL SECRET_KEY_BASE OPENROUTER_API_KEY TEJENTE_VAULT_DIR TEJENTE_VAULT_KEY; do \
	  [ -n "$${!v}" ] || missing="$$missing $$v"; done; \
	if [ -n "$$missing" ]; then echo "Missing in .env:$$missing (run 'make init' first if there is no .env)"; exit 1; fi; \
	if [ $${#SECRET_KEY_BASE} -lt 64 ]; then echo "SECRET_KEY_BASE needs 64+ characters"; exit 1; fi; \
	if [ -n "$$TEJENTE_ADMIN_EMAIL$$TEJENTE_ADMIN_PASSWORD" ] && { [ -z "$$TEJENTE_ADMIN_EMAIL" ] || [ $${#TEJENTE_ADMIN_PASSWORD} -lt 12 ]; }; then \
	  echo "TEJENTE_ADMIN_EMAIL and TEJENTE_ADMIN_PASSWORD (12+ characters) go together"; exit 1; fi; \
	if [ -n "$$RESEND_API_KEY" ] && { [ -z "$$TEJENTE_MAIL_FROM" ] || [ -z "$$TEJENTE_PUBLIC_URL" ]; }; then \
	  echo "With RESEND_API_KEY you also need TEJENTE_MAIL_FROM and TEJENTE_PUBLIC_URL (e.g. http://localhost:4000)"; exit 1; fi; \
	echo "environment ok"

db-up: ## Start PostgreSQL (docker compose) and wait until it is ready
	docker compose up -d --wait db

db-create: db-up ## Create the database if it does not exist
	@docker compose exec -T db psql -U postgres -tAc "select 1 from pg_database where datname = '$(DB_NAME)'" | grep -q 1 \
	  && echo "database $(DB_NAME) already exists" \
	  || { docker compose exec -T db createdb -U postgres $(DB_NAME) && echo "database $(DB_NAME) created"; }

db-reset: db-up ## DELETE the database and create it empty again: make db-reset CONFIRM=yes
	@test "$(CONFIRM)" = "yes" || { echo "This deletes every network, claim and account in $(DB_NAME). Run: make db-reset CONFIRM=yes"; exit 1; }
	docker compose exec -T db dropdb -U postgres --if-exists $(DB_NAME)
	docker compose exec -T db createdb -U postgres $(DB_NAME)
	@echo "database $(DB_NAME) recreated: run 'make migrate' next"

build: check-env ## Build the assets and the release (MIX_ENV=prod)
	@$(LOAD_ENV) MIX_ENV=prod mix assets.deploy && MIX_ENV=prod mix release --overwrite

migrate: check-env ## Run the migrations of every context
	@$(LOAD_ENV) $(REL)/migrate

start: check-env ## Start the release in this terminal (Ctrl+C twice to stop)
	@$(LOAD_ENV) $(REL)/tejente start

stop: ## Stop a release started in the background
	@$(LOAD_ENV) $(REL)/tejente stop

up: db-create build migrate start ## Everything: database, build, migrate, start

admin: check-env ## Make an account the instance admin: make admin EMAIL=you@example.com
	@test -n "$(EMAIL)" || { echo "usage: make admin EMAIL=you@example.com"; exit 1; }
	@$(LOAD_ENV) $(REL)/tejente rpc 'IO.inspect(TejenteWeb.Release.make_instance_admin("$(EMAIL)"))'

verify: ## Format, compile, credo, tests, migrations and boundaries (needs the database up)
	scripts/verify.sh
