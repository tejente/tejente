---
id: SPRINT-120
title: The instance has legal texts by default, edits them on the web and keeps every version
slug: legal-texts-of-the-instance
status: done
priority: 60
created_at: 2026-12-25
depends_on: []
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: false
max_fix_rounds: 2
estimated_size: M
tags: [legal, registration, accounts, web]
---

# SPRINT-120 — The instance has legal texts by default, edits them on the web and keeps every version

## Objetivo

A new instance shows terms of use and a privacy policy from the first day, and its account changes and publishes them in the settings, with every publication kept. Registration can be opened only once the instance has published its own.

## Contexto

Requested by Ricardo on 2026-12-24. Case `case_f05e434d-d65a-4fb0-a4b6-20417c24be5e`, planning work `work_c839da54-aba8-4455-b7ba-aedb328fdb2d`. Code read at `dev` a7fc2f8. All paths are under `tejente/`. SPRINT-121 stores who accepted what: both go in the same release.

- SPRINT-116 reads `terms.md` and `privacy.md` from the folder of `TEJENTE_LEGAL_DIR` (`apps/tejente_web/lib/tejente_web/legal.ex`). Without them `/legal/terms` and `/legal/privacy` say that the text is pending, and registration cannot be opened (OR2). No release has this: v0.5.0 is older.
- `TejenteWeb.Legal` also turns a small part of Markdown into blocks, never into HTML. That part stays.
- `TejenteWeb.OpenRegistration.missing/0` is the adapter of the port `RegistrationConditions`; it answers `:legal` with `Legal.published?/0`, asked again on every use.
- The folder is also in `config/runtime.exs`, `.env.example`, `README.md`, `deploy/docker-compose.yml` (variable and volume), `deploy/tejente` (`COMPOSE_OWNED`) and `deploy/tejente_test.sh`.
- `/admin/settings` is a grid of tiles (`InstanceSettingsLive`), each page with its own permission in the router; `RegistrationLive` is the closest example.
- Decisions to respect: ADR-121 (its point «The legal texts are files» is replaced), AUTH17, OR2, AUTH22, I18N7.
- The default text comes from a draft Ricardo corrected (custody `document_795124fd-de38-4d36-a685-9d12ea9c5271`), corrected again against the code. The whole text to ship is at the end of the scope.

## Alcance

### Dentro

- **Publications**, in `accounts` (a module of its own, with its table): each has a number that grows by one, the name and the contact of the operator, the texts, who published it and when. They are only added: none is changed or deleted. The last one is in force.
- **Texts**: terms and privacy in English, both required; in Spanish each one is optional, and without it the English one is shown. At most 50,000 characters each: a longer one is refused with the limit, never cut.
- **Operator**: name (required, up to 200 characters) and contact (required, an e-mail or an `https://` address). `{{operator}}` and `{{contact}}` in a text are replaced when it is shown.
- **Default texts**, the ones below, in files of the release (`priv/`), in English. Until the first publication the two public pages show them with a notice: they are the default text of Tejente, and whoever runs this server has not published its own. There, `{{operator}}` reads "the operator of this server" and `{{contact}}` "a contact not published yet".
- **Page** `/admin/settings/legal`, a tile of the settings of the instance, with a new permission (`accounts.legal_texts.manage`) that the role `instance_admin` gets. It has the operator, the contact and the texts in both languages, filled with what is in force or with the default; a preview with the same renderer as the public pages; «Publish»; and «Put the default text back», which only fills the fields.
- **Publishing** says the number it creates. It is refused if somebody else published meanwhile (the page sends the number it started from), keeping what was typed. Publishing exactly what is in force creates nothing.
- **History** on that page: number, date, who published it, and its texts to read.
- **Registration** (OR2): `:legal` is missing until there is a publication, and the page of the registration says so with a link to the new page.
- **The files go**: `TEJENTE_LEGAL_DIR`, its volume and every mention of them are removed. The README says how to publish the texts, that they are in the database and so in `tejente backup`, that they are not legal advice, and that Tejente has no button to delete one account.
- The sign-in page links to both texts, also with registration closed.
- Screens in English with their Spanish translation. `docs/SPEC.md` and its index (a new section with free ids; AUTH17 and OR2 amended), `docs/CONTEXT_MAP.md` and the next free ADR, which amends ADR-121.

### Texto por defecto

To ship as it is; Ricardo reviews it in the PR.

`terms`:

```markdown
## 1. What this is

This server runs Tejente, a company brain: software for coordinating people and AI agents around governed company knowledge. It is run by {{operator}} (the "operator"), who offers you an account and access to one or more networks. You can write to the operator at {{contact}}.

## 2. Demo networks

If you created your own network by open registration, it may be temporary. In that case you are told how long it lasts when you register, its administrators are told by e-mail before it ends, and then it is deleted with its data. Do not keep sensitive or business-critical information in a demo network. There is no guarantee of availability, backup or recovery.

## 3. AI costs

Tejente uses an external AI provider. A network that you create by open registration uses a provider key that you supply, and all its costs are yours. Other networks may use the key of the operator or one of their own. A key saved for a network is stored encrypted, is not shown again and is deleted with the network.

## 4. Acceptable use

You may not use this server to send spam, to store or distribute unlawful content, to attack or overload the service, or to impersonate others. The operator may suspend or delete networks that abuse the service.

## 5. Your content

What you put in a network belongs to you or to the organisation that runs that network. The operator claims no rights over it and does not use it to train models.

## 6. Limits

The operator may set limits on storage, number of networks and invitations, and may change them.

## 7. No warranty

The service is provided "as is", without warranty of any kind. To the extent permitted by law, the operator is not liable for loss of data or for damages arising from the use of the service.

## 8. Changes

These terms may change. The text in force is always on this page.
```

`privacy`:

```markdown
## 1. Who is responsible

Responsible for the data described here: {{operator}}. Contact: {{contact}}. If you use a network of an organisation, that organisation decides what is kept in it.

## 2. What is stored

- Your account: e-mail, password (only as a hash), language, and the dates and browser of your sessions.
- Your name and roles in each network, and what you and your agents do and write there: knowledge, documents, files, tasks and messages.
- The AI and mail keys of a network, encrypted.
- Technical data needed to run and protect the service, such as logs, which may contain your IP address.

## 3. Why

Only to provide the service: signing in, checking your e-mail, invitations, running the networks and preventing abuse.

## 4. Who else receives data

- The AI provider: content of a network is sent to it, only as needed to process documents and answer questions, with the key of the network or of the operator and under the terms of that provider.
- The mail provider of the operator, or of your network, which delivers the messages of the service.
- The hosting and storage providers the operator uses.

The operator does not sell data and does not use it for advertising or to train models.

## 5. How long

Your data is kept while your account and your networks exist. A network with an end date is deleted when it ends, with the account that created it unless that account is used elsewhere. Backups made before keep the deleted data until they are replaced.

## 6. Your rights

You may ask the operator for access to your data, or for its correction or deletion, at {{contact}}, and you may complain to your data protection authority. There is no export of the content of a network: do not keep in a demo network anything you cannot afford to lose.

## 7. Cookies

This server uses only the cookies needed to keep you signed in and to remember your language. There are no tracking or advertising cookies.

## 8. Changes

This policy may change. The text in force is always on this page.
```

### Fuera

- Storing who accepted, and telling people that the texts changed (SPRINT-121).
- Shipping the default text in Spanish or in other languages.
- Legal advice; exporting content; deleting accounts for inactivity or by hand.
- The `LICENSE` of Tejente: that is the other layer, and is not touched.
- An MCP tool or an API to change the texts.

## Plan de implementación

1. `accounts`, tests first: the publication, its limits, the use cases (read what is in force, read the history, publish) with in-memory and Ecto adapters under the contract suite, the permission and the migration.
2. `web`: `TejenteWeb.Legal` reads from the use case or the default files and keeps the renderer; the public pages, the condition of the registration and its test helpers.
3. `web`: the page, its tile and route, and the links of the sign-in page.
4. Remove the folder from configuration, compose, `deploy/tejente` and its tests, `.env.example` and README.
5. Gettext and docs; `mix ddd.check_migrations --lock` after the review.

## Decisiones ya tomadas

- Ricardo, 2026-12-24 (the idea): two layers, the licence of the author and the conditions of each instance; generic default texts in English; the instance edits them in its settings; every change is recorded.
- Ricardo, 2026-12-25, accepting these recommendations: the files go and there is one place; opening registration demands the name and contact of the operator and publishing; only English is shipped and each instance may add Spanish; the draft is corrected, and he reviews the text in the PR, which is not merged without him.
- Settled while planning, not asked: they live in `accounts`; one number covers both texts and both languages; 50,000 characters; publications are never deleted; the links in the sign-in page; there is no draft saved on the server.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [x] A new instance shows the default texts in `/legal/terms` and `/legal/privacy`, with the notice that they are not published — controller test with the new id.
- [x] The instance account publishes and both pages show its text, with the name and the contact in place, without the notice and with no restart — LiveView and controller tests.
- [x] Without name, contact or one of the English texts, with a contact that is neither an e-mail nor `https://`, or with a text over 50,000 characters, nothing is published and the page says which field — use case and LiveView tests.
- [x] Whoever lacks the permission (a member, an administrator of a network, an API key) can neither open the page nor publish — use case and LiveView tests.
- [x] Two publications from the same starting number leave one, also at once; the second is told and keeps what it typed — test with real PostgreSQL and LiveView test.
- [x] After three publications the history shows the three with their texts, dates and author; publishing the same again adds none — tests.
- [x] With Spanish only in the terms, a reader in Spanish sees the terms in Spanish and the privacy policy in English — test.
- [x] HTML and `javascript:` links in a text, in the name or in the contact are shown as text — test.
- [x] Registration cannot be opened before the first publication, and can after it, with mail — the tests of OR2, amended.
- [ ] `git grep -n "LEGAL_DIR"` finds nothing outside `docs/` and the finished sprints, and `deploy/tejente_test.sh` passes — output in the PR.
- [ ] The PR has captures of the page, of a public text published and not published, and of the sign-in page, on a wide and on a narrow screen — read in the PR.

## Verificación

From `tejente/`:

```bash
scripts/verify.sh
deploy/tejente_test.sh
```

- By hand, before the merge: Ricardo reads both default texts and publishes his own on a local server.
- Expected result: all green, and the public pages show what he published.

## Riesgos y límites

- What could break: opening registration and its tests, which today write files.
- A server deployed from `dev` with the files loses them: registration behaves as closed there until its texts are published on the web. No release is affected.
- The default text is not legal advice, and promises things in the name of the operator: that is why it does not open registration until somebody publishes it.
- A person may ask for the deletion of their account and Tejente has no button for it: whoever runs the server does it by hand.
- What must not be touched: the isolation between networks, AUTH22 and `LICENSE`.
- Migrations: yes, one new table, expand-only. The previous version ignores it.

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
- Start: 2026-12-25T21:00:12+01:00
- Branch: sprint/sprint-120-legal-texts-of-the-instance

### Executor evidence (2026-12-25)

- Tests: accounts 225 passed, shared 23, networks `--stale` 285, web in two partitions 897 passed and 1304/1311. Of those
  7 failures and the invalidated modules, all but one need the S3 server, absent here (VaultFailures,
  VaultDeleteCrossing, CustodyTwoServers, CustodyS3). The one, `auth/terms_test.exs`, is fixed (4 passed).
  Knowledge and event_bus suites not run: not touched.
- Format, `compile --force --warnings-as-errors`, `credo --strict`, `gettext.check`, `verify_boundaries.sh` and
  `ddd.check_migrations` (locked): green. `scripts/verify.sh` cannot run without S3.
- Default texts, permission, publications: `legal_test.exs` (LT1, LT2, LT7, LT8, LT10), `legal_texts_live_test.exs`
  (LT3-LT6, LT9), `legal_texts_use_cases_test.exs` (LT2-LT6), `legal_publication_concurrency_test.exs` (LT5, two real
  connections), `registration_live_test.exs` and `open_registration_test.exs` (OR2).
- `git grep -n LEGAL_DIR` finds only `docs/`. `deploy/tejente_test.sh` does not pass on this macOS: with the empty-array
  expansion of its `run` patched for bash 3.2 (patch not committed) it gives 17 failures, the same on the base commit
  and on this branch (`stat`, `wc`, no `flock`). To be confirmed in CI.
- Captures: taken with a local server, wide and narrow, outside the repository. They go in the PR.
- Fix round 1 (2026-12-25), changes of the orchestrator, for Ricardo to review in the PR: point 1 of the default
  privacy policy now starts "Responsible for the data described here: {{operator}}. Contact: {{contact}}." (the text
  above is changed accordingly; it read "the operator of this server runs this server" when unpublished), and «Put the
  default text back» also empties the Spanish fields. The limits of 200 and 50,000 count code points.
- End: 2026-12-25T21:39:47+01:00
