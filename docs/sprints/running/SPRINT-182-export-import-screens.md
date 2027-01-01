---
id: SPRINT-182
title: Screens to export and import, and the members who wait
slug: export-import-screens
status: running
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

- [ ] Who is not an administrator does not see the section and its address refuses — LiveView test.
- [ ] The whole path, from export to a member who accepts and sees their works — one acceptance test over the web.
- [ ] «Invitar a todos» twice, or from two windows, makes one invitation for each — test.
- [ ] An imported system is confirmed from the page and its workflow notifies it — in the acceptance test.
- [ ] Who joins by the invitation gets the mail of their follows from then on — test.
- [ ] Somebody who waits has no access by web, key or OAuth before accepting, even with an account of that e-mail — test.
- [ ] The mail and the screen of the last seven days of a demo link to the export — test.
- [ ] Keyboard, labels and progress announced pass the accessibility tests of the project — test.
- [ ] Screenshots of each state in both languages are in the pull request — Ricardo looks at them.

## Verificación

```bash
cd tejente
mix test --stale
scripts/verify.sh
```

- By hand, Ricardo: export, import and invite in two local instances.

## Riesgos y límites

- Does not merge by itself: a person looks at the screens.
- Migrations, schema or public API changes: no, unless the use cases of those who wait need a column; then additive.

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
- Start: 2027-01-01T19:18:22+01:00
- Branch: feat/export-import-network
