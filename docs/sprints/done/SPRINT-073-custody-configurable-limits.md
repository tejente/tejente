---
id: SPRINT-073
title: "Custody: configurable limits, teaching errors and upload guide"
slug: custody-configurable-limits
status: done
priority: 50
created_at: 2026-12-20
depends_on: [SPRINT-071]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [custody, config, docs, mcp]
---

# SPRINT-073 — Custody: configurable limits, teaching errors and upload guide

## Objetivo

A file of 25 MB can be kept by signed link without any configuration, whoever runs an instance can change the limits and link lifetimes by environment variable, and an agent that sends too much is told how to upload it.

## Contexto

- Case `case_7a1da47d-3c60-4ca1-91a2-e15e4621eeba`, planning work `work_3d560936-b705-428d-9ff2-45858f1543cf` (agreed design).
- Code read at `origin/dev` 57791be, while SPRINT-071 was running: read what it merged before touching shared files.
- An agent sent base64 over MCP and got a bare 413, without knowing the signed upload link exists.
- Today: default 10 MB (`documents/application/limits.ex`), an area may already set `custody.maxBytes`, base64 files at most 10 MB (`mcp/tool_kit.ex`), MCP body 15 MB (`endpoint.ex`), `size` at most 100 MiB (`mcp/schemas.ex`), link lifetimes fixed (`signed_links.ex`, upload 600 s, download 300 s).
- A link is checked when the request starts, not while bytes travel. A proxy may still cut a long request: Traefik v3 `readTimeout` defaults to 60 s; Cloudflare Free and Pro take at most 100 MB per request.

## Alcance

### Dentro

- `TEJENTE_CUSTODY_DEFAULT_MB` (25), `TEJENTE_CUSTODY_MAX_MB` (25), `TEJENTE_UPLOAD_LINK_SECONDS` (1800), `TEJENTE_DOWNLOAD_LINK_SECONDS` (900). MB is 1,000,000 bytes. The server does not start on an invalid value and names it (default above maximum, not a positive number, maximum above 100).
- An area may set a lower limit than the installation maximum, never a higher one: a higher `custody.maxBytes` counts as the maximum, and setting it through `manage_areas` is refused.
- The schema, the use case and the upload route read the same limit; `expires_in_seconds` answers the configured value.
- A file too large, and an MCP body over the parser limit (413), answer a message that names the limit and how to get an upload link.
- `custody` description, `help` and the network skill core say when to use the link (anything that is not small text).
- `tejente/docs/FILE_UPLOADS.md`, in English: every variable, theoretical RAM and disk per configuration (formula from how the code holds a file in memory and encrypts it, examples for a small, medium and large server), marked **not measured**, the recommended low values, the reverse proxy and Cloudflare limits. `.env.example` lists the variables.

### Fuera

- Chunked upload and limits above 100 MB (SPRINT-074); links kept in custody (SPRINT-075).
- Raising the base64 limit of MCP; the web upload of `contribute`; `ingest` limits.
- Changing proxy or deployment configuration.
- Measuring resources on a server.

## Plan de implementación

1. Spec first: CU6, CU10 and CU13 in `docs/SPEC.md` (and `SPEC_INDEX.md`), the next free ADR.
2. Configuration read and validated in `config/runtime.exs`, tests first.
3. Limits and link lifetimes read the configuration; area ceiling.
4. Error messages (tool and 413), then tool description, help and network skill core (follow ADR-084 and its tests).
5. The guide and `.env.example`.

## Decisiones ya tomadas

User, 2026-12-20:
- Default 25 MB, low on purpose; raising it is the installer's responsibility.
- Sizes and link lifetimes are environment variables.
- The guide is theoretical, not measured, and in English.

Settled while planning (the user may correct them):
- Upload link 30 minutes, download link 15 minutes by default.
- Until SPRINT-074 the maximum accepts at most 100 MB.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] With no variables, a 25,000,000-byte file uploads by link and downloads with the same sha256; one byte more is refused naming the limit — test.
- [ ] Each variable changes its behaviour, and each invalid value stops the start with its name — tests.
- [ ] An area limit above the installation maximum is refused in `manage_areas` and ignored if already stored — tests.
- [ ] A base64 file over its limit and an MCP body over the parser limit answer how to get the upload link — tests over MCP and HTTP.
- [ ] `custody` description and `help` say when to use the link — test.
- [ ] `FILE_UPLOADS.md` holds every variable of the code, the formula, the three examples and the words "not measured" — a test compares the variable names.

## Verificación

Inside `tejente/` with the database up:

```bash
scripts/verify.sh
```

## Riesgos y límites

- Behaviour change: the default goes from 10 to 25 MB, and an area set above the installation maximum is lowered to it.
- What must not be touched under any circumstances: real networks (Laura's included), production and its proxy.
- Migrations, schema or public API changes: no migration; error messages and limits change.

## Registro de ejecución

> This section is filled by the orchestrator, not by the sprint author.

- Start:
- Branch:
- Worktree:
- Executor agent:
- PR:
- CI:
- Review:
- Merge (commit):
- End:
- Notes / blockers:
- Start: 2026-12-20T20:33:26+01:00
- Branch: sprint/sprint-073-custody-configurable-limits
- Executor result: implemented; `scripts/verify.sh` green (291 s): web 565 + 1007, knowledge 1656, accounts 186,
  networks 177, others 64; credo no issues; boundaries, gettext, migrations ok.
- Acceptance: (1) 25,000,000 by link and one byte more: `mcp/custody_test.exs`; (2) each variable and invalid value:
  `custody_config_test.exs`, `settings_test.exs`; (3) area ceiling: `mcp/admin_tools_test.exs`,
  `documents_test.exs`; (4) base64 and 413: `mcp/custody_test.exs`; (5) description and help: `mcp/help_test.exs`;
  (6) guide and `.env.example` names: `custody_config_test.exs`.
- Found (needs a user decision): `Phantom.Plug` already refused any MCP request announcing more than 1 MiB, so a
  base64 file over about 780 KB never reached the 10 MiB check or the 15 MB parser (probably the reported bare
  413). The effective limit is unchanged here (raising it is out of scope); the refusal now teaches.
- Narrow choices: a default above the maximum stops the start even when the default is not set (lowering the
  maximum below 25 needs both); values are positive whole numbers; `custody` `size` publishes its maximum in
  `tools/list` only; the network skill core is number 3, not important.
- Risks: links live longer and a key revoked after a link was made can still use it (the membership is checked,
  the key is not); `docker-compose.yml` and deployment configuration were not touched, so check that the four
  variables reach the container; the guide is not measured.
- PR: https://github.com/tejente/tejente/pull/20
- End: 2026-12-20T20:58:03+01:00
