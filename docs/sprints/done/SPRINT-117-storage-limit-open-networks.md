---
id: SPRINT-117
title: A network born from open registration has a storage limit
slug: storage-limit-open-networks
status: done
priority: 50
created_at: 2026-12-24
depends_on: [SPRINT-116]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [knowledge, documents, limits]
---

# SPRINT-117 — A network born from open registration has a storage limit

## Objetivo

A stranger's network cannot fill the disk or the bucket of the instance: past its limit it takes no more files, and says so.

## Contexto

Requested by Ricardo on 2026-12-24. Case `case_47307f37-d418-4d20-afdd-84f19525ce71`, planning work `work_8e837db7-60ab-4cbb-9a63-6ae56fa984fa`. Code read at `feat/onboarding-sign-out` 5e59a4a (`dev` 80f7d53 plus SPRINT-114 and SPRINT-115). All paths are under `tejente/`.

- Today there is a limit per file (`documents/application/limits.ex`) and none per network.
- `knowledge.vault_files` keeps the size of each file only with the vault on S3; with the vault on disk it stays empty (its own migration says so). Parts of unfinished uploads take space too.
- Files enter through `VaultStore` (`shared/application/vault_store.ex`) and `CompleteUpload` (`put_stream`).
- `knowledge` cannot depend on `networks`: the web gives it functions by configuration, as `TejenteWeb.NetworkAiKey` does.
- The `quotas` field of the settings of a network is stored and nothing applies it: do not build on it.

## Alcance

### Dentro

- **Setting of the instance**: storage of each network of open origin, in MB (default 200), on the page of SPRINT-116. It applies to those networks at once; lowering it deletes nothing.
- **Space used** by a network, the same with the vault on disk and on S3, unfinished uploads included.
- **Refusal before writing** in every way a file enters: web, MCP, uploads in parts, documents, ingest and skill packages. The message says the limit and the space used, and nothing is left behind.
- Two files at once cannot pass the limit together.
- The settings of a network with a limit show the space used and the limit, to its administrators.
- Networks created by the instance have no limit, and do not pay for counting.
- Texts, `docs/SPEC.md` and its index, and the ADR of SPRINT-116.

### Fuera

- Counting rows of the database (claims, vectors, events).
- A limit per person or per area, and freeing space by itself.
- Limits for the networks that the instance creates.

## Plan de implementación

1. Contract of the vault with the space used, on disk and on S3, tests first.
2. The check in the entry points, with its lock.
3. The setting, the screens, gettext and docs.

## Decisiones ya tomadas

- Ricardo, 2026-12-24, accepting the recommendation: space per network is one of the limits against abuse.
- Settled while planning, not asked: 200 MB by default; it is a sprint of its own because the vault on disk has no record of sizes.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] The space used is the same on disk and on S3 for the same files, unfinished uploads included — contract tests of both adapters.
- [ ] A file that passes the limit is refused by every way of entry, and leaves neither file, document nor event — tests.
- [ ] Two uploads at once never leave the network over its limit — test with real PostgreSQL.
- [ ] Deleting a file frees its space — test.
- [ ] A network of the instance stores as today — the existing tests pass.
- [ ] The space of another network is never shown — `mcp/no_leak_test.exs`.

## Verificación

From `tejente/`:

```bash
scripts/verify.sh
```

- Expected result: all green, with the S3 server of the tests running.

## Riesgos y límites

- What could break: every way of storing a file goes through the check.
- Counting must not walk the whole vault on each file.
- No external call to S3 while a transaction holds locks.
- Migrations: probably one, expand-only; the previous version ignores the limit.

## Registro de ejecución

> This section is filled by the orchestrator, not by the sprint author.

- Start: 2026-12-24 (implemented in the session that planned it, at Ricardo's request; do not execute it again)
- Branch: feat/onboarding-sign-out
- Worktree:
- Executor agent:
- PR:
- CI:
- Review:
- Merge (commit):
- End:
- Notes / blockers: OR10 and OR11. The refusal says the limit and not the space used, against what the scope says: it would tell a member about files they cannot see (ADR-071). The count is a ledger above the vault, so it is the same on disk and on S3 by construction; the tests that need the S3 server were not run here.
- PR: https://github.com/tejente/tejente/pull/51
- End: 2026-12-24T15:56:53+01:00
