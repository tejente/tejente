---
id: SPRINT-168
title: An open link lets anybody send a form, with limits
slug: open-form-link
status: running
priority: 37
created_at: 2026-12-29
depends_on: [SPRINT-167]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: false
max_fix_rounds: 2
estimated_size: M
tags: [forms, web, security]
---

# SPRINT-168 — An open link lets anybody send a form, with limits

## Objetivo

Somebody who is not in the network sends a form with a link, and whoever is responsible can limit it, stop it and clean what came in.

## Contexto

Case `case_eebddf46-9e9c-45eb-9e5a-c93f2bd9fe19`, planning work `work_8ea9beb0-6a6b-4fbb-8f00-6922d88bd46a`. Code read at `dev` 7dc2882, not run. SPRINT-165 to 167 bring forms, their pages and the cases they open.

- `/s/paste` (ADR-104) is the pattern of a public page that only writes: network and token after `#`, posted in the body, `SecretHeaders`, and one answer for every dead link.
- `ClientIp` takes the first address of `x-forwarded-for`, which a client can write when no proxy overwrites it: it is not enough as a limit.
- ADR-143 keeps its limits in the memory of each server.

## Alcance

### Dentro

- **`link-create`** and **`link-revoke`**, by who decides in the area: an open link of a published form, with a name to tell it apart and an optional end. The link is shown once and only its hash is stored. A form may have several, up to 10 alive. `form get` lists them with name, dates, state and use, never the link.
- **The public page**: no session, name of the network and the form, fields and privacy text. It reads nothing else: no area, no case, no other submission. After sending, a confirmation with a reference that opens nothing.
- **The privacy text** is always shown before sending. There is one by default, in English and Spanish, that names the network; the version of the form may carry its own.
- **Origin**: "received by an open form, not identified", with the name of the link, first thing in the submission, the case and the work. The name of its case is always automatic, with no field.
- **Limits**: submissions by link and day (100 by default, 1 to 1,000), kept in the database so that they hold with several servers and restarts; and 10 by address and hour. When the day is full the link refuses until the next one, in UTC. The owner of the area is told once at 80 % and once at 100 %. It is counted apart from the limit of the members (SPRINT-165).
- **A link works whatever the visibility of the form**: listing it and opening it are two decisions.
- **A dead link** (revoked, ended, unknown, of a form that is paused, archived or of a suspended network) always answers the same.
- **Version**: it goes with the published one; if it changes while somebody fills it in, the page says so and keeps what still fits.
- **Cleaning**: the bag filters by link, and spam in bulk takes one link and dates, showing the list first.
- On the management page: links with their use, create, revoke and copy once.
- `help`, `calls/1`, request logs without token or data, `docs/SPEC.md`, its index, `docs/GLOSSARY.md`, `../docs/ENVIRONMENT.md` if a limit is configurable there, and the next free ADR.

### Fuera

- A public API with a token, CAPTCHA, attachments, forms inside other web pages, answers to who sent it, and forms of a phase.

## Plan de implementación

Tests first in each step.

1. Links: token, hash, end, revocation.
2. The submission by link, with an authority that writes one submission in that form and nothing more.
3. Limits, under two servers, and their notices.
4. The public page, with the fields of SPRINT-166.
5. Management, texts, docs and captures.

## Decisiones ya tomadas

- Ricardo, 2026-12-29 (document `document_69a7574f-6a26-4e23-a096-3121d3340a19` and chat): shown once, only its hash is kept; created by who decides; 100 a day, configurable, with notices at 80 and 100 %; privacy text always visible; no attachments; the network is the author; the open link goes last.
- Settled while planning, not asked:
  - A link belongs to the form, not to who made it: it goes on when they leave the network, and the notices go to the owner of the area.
  - Links have no end unless one is given: a form on a web page has to last.
  - The limit by address is a help; the one by link is what holds.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] Somebody with no session sends a form and a case opens, with nothing that identifies the publisher as its author — HTTP test from the link to the work.
- [ ] The page and its answers carry no area, case or data of others; the reference opens nothing — tests, `no leak`.
- [ ] Every dead link gives the same answer, byte for byte — tests.
- [ ] Number 101 of a day is refused with two servers sending at once, and the next day it takes them again; each notice goes once — tests with two connections and a fake clock.
- [ ] Changing `x-forwarded-for` on each request does not get past the limit of the link — test.
- [ ] The token is in no table, log, event or later answer, and no log has submitted data — tests.
- [ ] A form published and still open in the browser changes version, is paused or revoked: each says what it should and loses nothing written — tests.
- [ ] Spam in bulk by link and dates marks only what the list showed — test.
- [ ] Text that looks like an instruction, HTML or an address comes out as marked text on every page and tool — tests.
- [ ] In `en` and `es`, usable at 390 px and by keyboard — tests, with AX2 passing.

## Verificación

From `tejente/`:

```bash
scripts/verify.sh
```

- Every test creates its own network; never the one of Laura.
- By hand, before the merge: Ricardo looks at the captures, desktop and phone, of the public form, the full link, the dead link and the management of links, and reads the default privacy text.

## Riesgos y límites

- What could break: the headers and pages of secrets, if something of them is shared.
- What must not be touched: sign-in, and the limits of secrets and external systems.
- Known limits: whoever has the link can fill the day and leave the rest out until it is changed; an agent is told that the text is from outside, but nothing can assure that it takes no instruction from it.
- The default privacy text is not legal advice.
- Migrations: yes, expand only.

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
- Start: 2026-12-30T14:28:46+01:00
- Branch: feat/forms
