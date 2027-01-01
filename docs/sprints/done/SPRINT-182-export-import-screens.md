---
id: SPRINT-182
title: Screens to export and import, and the members who wait
slug: export-import-screens
status: done
priority: 54
created_at: 2027-01-01
depends_on: [SPRINT-181]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: false
max_fix_rounds: 2
estimated_size: M
tags: [web, ux, members]
---

# SPRINT-182 — Screens to export and import, and the members who wait

## Objetivo

An administrator exports their network from its settings, the instance administrator imports one from the networks page, and whoever arrives invites the rest of their people with one button.

## Contexto

- Case `case_8c3eaae4-4838-44b3-a857-7133e29a5717`, planning work `work_afe020d9-25d2-437b-a8d1-f1fdff3cc985` (the agreed design), note `document_66716c47-a3c3-421d-99ca-832a7cd34275` of the network muse-ricardo.
- Code read at `dev` 937c5b9b.
- Chain: SPRINT-179 format, 180 export, 181 import, 182 members and screens, 183 password, old formats and guide.
- Read `AGENTS.md`, ADR-059 (languages), ADR-076 (web), WB15, IV1-IV4, OR6, OR13 and AX1-AX5.
- Screens today: `network_config_live.ex`, `admin_networks_live.ex`, `welcome_live.ex`; the notices of the demo are those of OR13.

## Alcance

### Dentro

- In the settings of the network, for its administrators, «Exportar red»: what it holds, that it includes what they may not see, that the other admins will be told, progress, download, size, the day it is removed and a button to remove it. It survives leaving the page.
- In `/admin/networks`, «Importar red»: file, e-mail of the administrator, progress, and another address only when it is taken. At the end, the invitation as in AUTH22. Each refusal says what to do.
- The `network.json` button is named so that it is not taken for the whole export.
- In the members of an imported network, those who wait, with «Invitar a todos» and one by one, and the option to discard one or change their e-mail. Each gets a normal invitation that keeps actor id, name, roles, ends and reasons; roles already ended are not given back.
- Without mail, the links are shown once to be copied, as today. An address of a platform account is told apart without saying why to others. Repeating the button invites nobody twice.
- The notices of the demo, by mail and on screen, say «exporta tu red» with the link.
- After importing, the administrator of the network sees in its settings which external systems wait for confirmation, with the new secret shown once (XS3) and the PIN and test of today, and a notice while one that a workflow uses is pending.
- While the search is being indexed, a notice in the network.
- Texts in Spanish and English; admin log of what is done to those who wait.

### Fuera

- The password (SPRINT-183).
- Invitations sent without an administrator asking.
- MCP tools to export or import.

## Plan de implementación

Tests first in each step, named after their R-id.

1. Export.
2. Import.
3. Members who wait, with their use cases.
4. Notices of the demo and of the index; accessibility and both languages.

## Decisiones ya tomadas

- Ricardo, 2027-01-01: export only from the web, in the settings; the admin invites all with one button; «exporta tu red» in the notices.
- Claude: an e-mail that changed can be corrected before inviting, since the old mailbox would receive the access.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [x] Who is not an administrator does not see the section and its address refuses — LiveView test.
  Evidence: `network export live › NX16` (a member is sent away), `network import live › NI16 only the instance account`, `network import controller › NI16` (403), `awaiting members › NI18`.
- [x] The whole path, from export to a member who accepts and sees their works — one acceptance test over the web.
  Evidence: `network move screens › NI19 NI22 the whole path`.
- [x] «Invitar a todos» twice, or from two windows, makes one invitation for each — test.
  Evidence: `awaiting members live › NI19 inviting all, twice and from two windows` and the acceptance test.
- [x] An imported system is confirmed from the page and its workflow notifies it — in the acceptance test.
  Evidence: `network move screens`: secret made on the page, PIN by mail, test answered, notice of the open phase sent.
- [x] Who joins by the invitation gets the mail of their follows from then on — test.
  Evidence: `network move screens`: nothing before joining; after it, the mail «pedro saw it move».
- [x] Somebody who waits has no access by web, key or OAuth before accepting, even with an account of that e-mail — test.
  Evidence: `network move screens`: web, API key (of the origin and of the copy) and OAuth PIN refused before accepting, with controls that the same doors open otherwise.
- [x] The mail and the screen of the last seven days of a demo link to the export — test.
  Evidence: `network expiry › OR13 its administrators are told by mail and on every screen`.
- [x] Keyboard, labels and progress announced pass the accessibility tests of the project — test.
  Evidence: `screens accessibility › AX2 NX16`, `AX2 NI16`, `AX2 NI18` (labels, names, headings, roles, aria-live, error linked to its field). Keyboard: native buttons, links and inputs only; not checked by hand.
- [ ] Screenshots of each state in both languages are in the pull request — Ricardo looks at them.

## Verificación

```bash
cd tejente
mix test --stale
scripts/verify.sh
```

- By hand, Ricardo: export, import and invite in two local instances.

## Capturas por hacer

Each one in Spanish and English, wide and at a narrow phone width. Made-up data only, on a local server with its
background jobs on (`TEJENTE_JOBS_INTERVAL` above 0) and no mail unless said. An instance account, and a network
«Obra Demo» with an administrator (marta), two members (pedro, luz with `admin`), a document, a workflow with a
phase of an external system and a case, make all of them but the ones marked SQL.

Export, as marta, `/n/obra-demo/settings`:

1. The settings grid with the tile «Exportar red».
2. `/n/obra-demo/settings/export` before asking.
3. Being prepared: press the button and capture at once (or start with `TEJENTE_JOBS_INTERVAL=0` after asking).
4. Ready: size, day it is removed, download and remove.
5. Failed (SQL): `UPDATE knowledge.network_exports SET state = 'failed', failure = 'no_space' WHERE network_id = 'obra-demo';`
6. A server with `TEJENTE_JOBS_INTERVAL=0`: the notice that it prepares none.

Import, as the instance account:

7. `/admin/networks` with «Importar red» and «Descargar la configuración (network.json)».
8. `/admin/networks/import` empty, with the notice of no mail.
9. A file error and an e-mail error (press «Importar» with no file; then the e-mail of the instance account).
10. Uploading, with its progress (a large file, or the browser throttled).
11. The list: imported, then «Volver a invitar al administrador» with the link shown once.
12. The same package again without another address: failed by address taken, with the field for another one.
13. A damaged zip (change some bytes): failed, with the detail as secondary text.

Who waits, as marta of the imported network (she accepts the link of 11 first), `?tab=members`:

14. «Pendientes de entrar» with the warning of who would administer.
15. «Cambiar correo», with its error (another person's e-mail).
16. After «Invitar a todos»: the links shown once and the state «invitado».

After the import:

17. `/n/<copy>/settings` with «Un sistema espera confirmación»; the systems list with its notice.
18. The page of the system waiting, and with the secret shown (needs mail: `TEJENTE_SMTP_HOST` to a local catcher).
19. The indexing notice (SQL): `UPDATE knowledge.network_status SET indexing = 'words' WHERE network_id = '<copy>';`
    and `'failed'`.

Demo:

20. The banner of the last seven days with «Exporta tu red», and its mail: a network born from open registration
    whose date is under 7 days away (as `network_expiry_test.exs` sets it).

## Riesgos y límites

- Does not merge by itself: a person looks at the screens.
- Migrations, schema or public API changes: no, unless the use cases of those who wait need a column; then additive.

## Registro de ejecución

> This section is filled by the orchestrator, not by the sprint author.

- Start: 2027-01-01
- Branch: feat/export-import-network (local chain)
- Worktree: ../tejente-SPRINT-179
- Executor agent: sprint-executor (sonnet)
- PR: the one of the branch `feat/export-import-network` for the five sprints of the chain, opened and merged on the word of Ricardo (2027-01-01)
- CI: not run
- Review: two independent reviews. 1st: 2 blockers, found at the same time in a real Chromium (every upload answered 406; a refusal shown as success). 2nd: none. Two fix rounds; the diff of the second was read by the orchestrator
- Merge (commit):
- End: 2027-01-01
- Notes / blockers: walked by the orchestrator in Chromium with made-up data: export, download, upload by parts with a dropped connection and resume, address taken, damaged file, join, waiting members, secret of an imported system; Spanish, English and 375 px. Not run: CI, `scripts/verify.sh`, Firefox and Safari, a screen reader, states 5, 6, 19 and 20 of the list of captures in a browser (they have tests). Tests were `mix test --stale`; only MC1, MC4, PF42 and PF44 fail, as on the base 759ede57. Open: the look of Ricardo at the screens.
- Start: 2027-01-01T19:18:22+01:00
- Branch: feat/export-import-network
- End: 2027-01-01T20:47:53+01:00
