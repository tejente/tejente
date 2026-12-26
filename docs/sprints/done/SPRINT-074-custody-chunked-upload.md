---
id: SPRINT-074
title: "Custody: chunked upload, block encryption and streamed download"
slug: custody-chunked-upload
status: done
priority: 50
created_at: 2026-12-20
depends_on: [SPRINT-073]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: false
max_fix_rounds: 2
estimated_size: L
tags: [custody, vault, security]
---

# SPRINT-074 — Custody: chunked upload, block encryption and streamed download

## Objetivo

An instance configured for large files keeps and gives back a file up to 1 GB, sent in parts, without holding it whole in memory.

## Contexto

- Case `case_7a1da47d-3c60-4ca1-91a2-e15e4621eeba`, planning work `work_3d560936-b705-428d-9ff2-45858f1543cf` (agreed design).
- Code read at `origin/dev` 57791be, while SPRINT-071 was running: read what it merged before touching shared files.
- Read SPRINT-073 and what it merged.
- Each part is its own request, so the proxy limits per request (Traefik 60 s, Cloudflare 100 MB) no longer bound the file.
- Today the whole file is read into memory, hashed and sealed with one AES-256-GCM operation (`shared/infrastructure/disk_vault.ex`), and read whole to download (`custody_plug.ex`).

## Alcance

### Dentro

- `TEJENTE_CUSTODY_CHUNK_MB` (25), `TEJENTE_CUSTODY_CONCURRENT_TRANSFERS` (2), `TEJENTE_CHUNKED_LINK_SECONDS` (7200); `TEJENTE_CUSTODY_MAX_MB` accepts up to 1024.
- `custody deposit` of a size above the chunk answers the link, the part size and the number of parts; parts are sent by `PUT`, then one call completes them. A part can be retried; completing checks size and sha256 and creates one document.
- The vault seals in blocks, with the order and the end of the file authenticated; files stored before still open.
- Download streams; large transfers above the concurrency limit answer that the server is busy and to retry.
- Parts are stored encrypted and removed when the link expires; a full disk answers a clear error and leaves nothing behind.
- Help, tool description and the guide: how to split and send with `curl`, theoretical RAM and disk of chunked transfers.

### Fuera

- Resuming across links; parallel parts as a requirement; `ingest` of large files (it keeps its own limit and says so).
- Links kept in custody (SPRINT-075); web upload.

## Plan de implementación

1. Spec first: new CU ids, the next free ADR (stored format and its compatibility).
2. Vault: block format, tests first, with a fixture written by the current format.
3. Vault port, in-memory adapter and use cases that work by stream.
4. Upload route for parts and completion, then streamed download.
5. Concurrency and cleanup; help and guide.

## Decisiones ya tomadas

User, 2026-12-20:
- Parts of 25 MB, link of 2 hours, maximum configurable; 1 GB as the ceiling.
- A person reviews before merging.

Settled while planning (the user may correct them):
- With the defaults (maximum and part both 25 MB) nothing is sent in parts.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] A file of several parts uploads and downloads with the same sha256; the largest test file is above 100 MB — test.
- [ ] A file stored with the previous format opens byte for byte — test with a committed fixture.
- [ ] A missing, repeated, reordered or altered part, and a truncated stored file, are refused — tests.
- [ ] Completing twice, or twice at once, leaves one document — test.
- [ ] Memory while uploading and downloading does not grow with the file size — test comparing two sizes.
- [ ] Above the concurrency limit the answer is "busy"; expired parts are removed — tests.
- [ ] Network export and `ingest` of a `documentId` still work or refuse clearly for block-stored files — tests.
- [ ] A link stops with the person removed or the permission lost — test.

## Verificación

Inside `tejente/` with the database up:

```bash
scripts/verify.sh
```

## Riesgos y límites

- Changes how files are encrypted at rest: a mistake loses documents. A release without this code cannot open block-stored files: write it in the ADR.
- What must not be touched under any circumstances: real vaults, real networks and production; the master key handling.
- Migrations, schema or public API changes: new stored format and a new route for parts; a migration only if pending uploads need a table.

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
- Executor agent: sprint executor (Sonnet 5.5), worktree `/Users/ricardo/Documents/Repos/Tejente/tejente-repos/tejente-SPRINT-074`
- Commits: fixture of the old format (before any change), spec and ADR-092, variables, vault blocks and staging, use cases, web routes, guide.
- Verification: `scripts/verify.sh` in `tejente/` (output in the executor report).
- Decisions taken by the executor (narrowest, reversible; the user may correct them):
  - Binary `put/3` (text, base64, `ingest`) keeps the single-block format: blocks appear only in files that arrive in parts.
  - A block is 1 MiB; the format is flagged `"format": "blocks-v1"` in the `.json` record (old records have no flag).
  - Part size at most 100 MB (Cloudflare limit per request); the maximum accepts up to 1024.
  - Completing again answers the same document (200) instead of 409; at the same time the second is refused (409 `completing`).
  - Part and completion links are rechecked at every use, including the API key (`Listen.key`), the write permission and the area. The old upload and download links are unchanged and still do not check the key.
  - `ingest` with a `documentId` refuses a file above 25,000,000 bytes (`ingest_max_bytes`), naming the limit.
  - A full disk answers 507 `insufficient_storage`; a busy server answers 503 `busy` with `Retry-After: 5`.
- Fix round 1: ADR-092 added to DECISIONS.md (it had not landed before) and ADR-091 consequences amended; a record write that fails after the content was renamed now removes the content and answers 507; the stage sweep no longer raises on unreadable entries; the stage folder and idempotency key were already scoped by actor (the tool edge prefixes `requestId` with the actor id), now covered by a test with two members using the same requestId.
- Known limits (left as they are): stray `.vault_*.tmp` files of a crashed write are not swept; a slow client can hold a transfer slot; downloads have no Content-Length; skill packages above 25,000,000 bytes stored in blocks read as unavailable.
- Notes / blockers:
- Start: 2026-12-20T21:07:18+01:00
- Branch: sprint/sprint-074-custody-chunked-upload
- PR: https://github.com/tejente/tejente/pull/21
- End: 2026-12-20T21:54:11+01:00
