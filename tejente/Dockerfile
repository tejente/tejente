# Release of Tejente for Coolify (or any Docker host). Build context: this directory.
# Elixir and OTP follow .github/workflows/elixir-ci.yml.
ARG ELIXIR_IMAGE=hexpm/elixir:1.20.0-erlang-27.3.4.12-debian-trixie-20260610-slim
ARG RUNTIME_IMAGE=debian:trixie-20260610-slim
# Release metadata (SPRINT-047): the build number is the GitHub Actions run number and the commit
# is the SHA; both are optional so a local build without arguments still starts. They reach the
# runtime image as environment variables (read at runtime by config/runtime.exs) and OCI labels.
# The version label defaults to 0.0.0 for a plain local build; the image workflow passes the
# version (the single version source) as org.opencontainers.image.version through build labels.
ARG BUILD_NUMBER=
ARG GIT_COMMIT=
ARG BUILD_VERSION=0.0.0

FROM ${ELIXIR_IMAGE} AS build

# git: phantom_mcp is a git dependency
RUN apt-get update \
  && apt-get install -y --no-install-recommends build-essential git ca-certificates \
  && rm -rf /var/lib/apt/lists/*

ENV MIX_ENV=prod
WORKDIR /app
RUN mix local.hex --force && mix local.rebar --force

# dependencies first, so a change in the code does not fetch them again
COPY mix.exs mix.lock ./
COPY apps/tejente_accounts/mix.exs apps/tejente_accounts/
COPY apps/tejente_accounts_contracts/mix.exs apps/tejente_accounts_contracts/
COPY apps/tejente_event_bus/mix.exs apps/tejente_event_bus/
COPY apps/tejente_knowledge/mix.exs apps/tejente_knowledge/
COPY apps/tejente_knowledge_contracts/mix.exs apps/tejente_knowledge_contracts/
COPY apps/tejente_web/mix.exs apps/tejente_web/
COPY apps/tejente_networks/mix.exs apps/tejente_networks/
COPY apps/tejente_networks_contracts/mix.exs apps/tejente_networks_contracts/
COPY apps/tejente_shared/mix.exs apps/tejente_shared/
COPY config/config.exs config/prod.exs config/
RUN mix deps.get --only prod && mix deps.compile

COPY apps apps
COPY config/runtime.exs config/
COPY rel rel
RUN mix compile && mix assets.deploy && mix release

FROM ${RUNTIME_IMAGE}

# curl: the health check of the orchestrator
# poppler-utils: `ingest` reads PDFs with pdftotext and pdfinfo (ADR-099), limited by prlimit (util-linux)
RUN apt-get update \
  && apt-get install -y --no-install-recommends openssl libstdc++6 libncurses6 ca-certificates curl \
       poppler-utils util-linux \
  && rm -rf /var/lib/apt/lists/*

ENV LANG=C.UTF-8 PORT=4000 TEJENTE_VAULT_DIR=/data/vault
WORKDIR /app

RUN useradd --system --create-home --uid 10001 app \
  && mkdir -p /data/vault \
  && chown app:app /app /data/vault

# Release metadata (SPRINT-047): BUILD_NUMBER and GIT_COMMIT are empty when the build has no
# arguments (local or preview build), and the app then shows the plain mix.exs version. No secret
# is baked into the image; every secret variable is given at runtime by the orchestrator (ADR-051).
ARG BUILD_NUMBER
ARG GIT_COMMIT
ARG BUILD_VERSION
ENV BUILD_NUMBER=${BUILD_NUMBER} GIT_COMMIT=${GIT_COMMIT}
LABEL org.opencontainers.image.version="${BUILD_VERSION}" \
  org.opencontainers.image.revision="${GIT_COMMIT}" \
  org.opencontainers.image.build.number="${BUILD_NUMBER}"

COPY --from=build --chown=app:app /app/_build/prod/rel/tejente ./

USER app
EXPOSE 4000
# migrates every context, then serves
CMD ["/app/bin/start"]
