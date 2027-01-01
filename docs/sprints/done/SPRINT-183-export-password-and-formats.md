---
id: SPRINT-183
title: Password, older formats and the guide of export and import
slug: export-password-and-formats
status: done
priority: 52
created_at: 2027-01-01
depends_on: [SPRINT-182]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: false
max_fix_rounds: 2
estimated_size: M
tags: [export, import, crypto, release, docs]
---

# SPRINT-183 — Password, older formats and the guide of export and import

## Objetivo

Whoever wants it protects the export with a password, and each release proves that it imports the packages of earlier ones. The guide tells how to take a network away.

## Contexto

- Case `case_8c3eaae4-4838-44b3-a857-7133e29a5717`, planning work `work_afe020d9-25d2-437b-a8d1-f1fdff3cc985` (the agreed design), note `document_66716c47-a3c3-421d-99ca-832a7cd34275` of the network muse-ricardo.
- Code read at `dev` 937c5b9b.
- Chain: SPRINT-179 format, 180 export, 181 import, 182 members and screens, 183 password, old formats and guide.
- Read ADR-092 (`BlockFile`), ADR-107, `deploy/release_assets.sh`, the `release` skill and `docs/release-methodology.md`.
- `:zip` does not encrypt and the image has no program for it.

## Alcance

### Dentro

- On exporting, an optional password, repeated, with a minimum length and a clear notice: without it nobody can open the file, and neither can Tejente.
- With a password, the download is a file of its own with another extension: the same zip sealed in blocks with a key derived from the password (PBKDF2 of `:crypto`, random salt, cost written in the header). Without one, the normal zip.
- The password is never stored, logged nor sent in an address; the derived key is kept sealed only while the export is prepared.
- Importing recognises the file, asks for the password and tells a wrong one from a damaged file as far as the format allows. Attempts are limited.
- Converters chained from each format to the next, pure, applied after checking the package and before importing. A newer format is refused asking to update.
- An example package of each format in the repo, made from an invented network, with what it must hold once imported. The release adds one when the format changes, and a check fails if the format changed without its example or converter.
- A change in the columns that travel without a new format version fails a test.
- Guide in Spanish and English: take a network away, bring it, what does not travel and must be set again (keys, mail, the confirmation of external systems with their new secret, and the webhooks that agents subscribe with their key), that the addresses of systems are readable in the zip, the password, the two years, and that it does not replace the backup of the instance. README, default legal texts if they name the export, SPEC and ADR.

### Fuera

- Passwords of standard zip, sending the export by mail or to S3, import into an older version.

## Plan de implementación

Tests first in each step, named after their R-id.

1. Sealing and opening with a password, then the screens.
2. Example of format 1 and the test that imports it.
3. The chain of converters, proved with an invented format 0 that lives only in the tests.
4. The checks of the release, guide and ADR.

## Decisiones ya tomadas

- Ricardo, 2027-01-01: the clear zip is the default and the sealed file only if a password is chosen; two years of formats; an example with each release.
- Claude: an example for each format version, not a copy for each release that changes nothing; every release runs them all.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [x] Without a password the file opens with `unzip`; with one it does not, and it imports with the right one — tests.
  - `network_password_export_test.exs` (NX19, NX20: `unzip -tq`, the `.tejente` download) and
    `network_password_import_test.exs` (NI24: a protected export imported with its password).
- [x] A wrong password, a cut file and a changed byte are refused and leave nothing — tests.
  - `protected_package_test.exs` (knowledge) and `network_password_import_test.exs` (NI26).
- [x] The password is not in the database, the logs nor the address — test that searches for it.
  - `network_password_export_test.exs` (NX21) and `network_password_import_test.exs` (NI25): every table and the log
    at debug level are searched; the password goes only in the body of a request or a LiveView event.
- [x] The example of format 1 imports with its counts and hashes, and that of format 0 by its converter — tests in CI.
  - `network_package_example_test.exs` (NP17, NP16), in the web tests that CI already runs. Format 0 is made up
    in the test from the example of format 1.
- [x] Changing a travelling column without raising the format fails — test shown red in the review.
  - Shown on 2027-01-01 by adding a column to `claims` in `PackageTables`: `NP18 what travels is what the example
    of this format was made with` failed with «What travels in a package changed and its format is still 1»
    (2/3 passed); restored, 6/6 passed.
- [ ] The guide followed step by step by Ricardo on two instances — before the merge.

## Verificación

```bash
cd tejente
mix test --stale
scripts/verify.sh
```

- By hand, Ricardo: the guide, with and without a password.

## Riesgos y límites

- Cryptography: reuse `BlockFile` and `:crypto`, invent nothing; the reviewer checks nonces, salt and cost.
- The default legal texts are versioned (ADR-122): changing them may ask people to accept again; say it before doing it.
- Migrations, schema or public API changes: at most one additive column.

## Registro de ejecución

> This section is filled by the orchestrator, not by the sprint author.

- Start: 2027-01-01
- Branch: feat/export-import-network (local chain)
- Worktree: ../tejente-SPRINT-179
- Executor agent: sprint-executor (sonnet)
- PR: the one of the branch `feat/export-import-network` for the five sprints of the chain, opened and merged on the word of Ricardo (2027-01-01)
- CI: not run
- Review: one independent review of the sprint and of the whole chain: 1 blocker (no test would import the example of an earlier format once the format is raised) and 4 suggestions, all corrected in one fix round; the diff of the round was read by the orchestrator, with no second review
- Merge (commit):
- End: 2027-01-01
- Notes / blockers: walked by the orchestrator in Chromium with made-up data: export with a password, the file asked for it before the upload, a wrong password, the tenth one, a cut file, an import that ends, a lost answer, the form with no JavaScript; Spanish, English and 375 px. The password was not in the page, the server log or a dump of the database. Not run: CI, Firefox and Safari, a screen reader, a file of several GB, two real instances. Open: Ricardo follows the guide.

### For the review

- **Legal text, for Ricardo to decide (not changed, ADR-122).** `apps/tejente_web/priv/legal/privacy.md` says
  «There is no export of the content of a network: do not keep in a demo network anything you cannot afford to
  lose.» It stopped being true with SPRINT-180. Changing it may ask people to accept again.
- **Screens to capture** (also at 375 px wide):
  1. `/n/<network>/settings/export`, as its administrator: the form with the two password fields.
  2. The same with a password of fewer than 12 characters, and with two different ones: the error under its field.
  3. Being prepared with a password, and ready with and without one.
  4. Asking with a password while another is being prepared (two windows).
  5. `/admin/networks/import`, as the instance account: choosing a `.tejente` file shows its password field.
  6. Pressing «Import» with no password; with a wrong one (said after the first part); the tenth wrong one.
  7. A `.tejente` file with its last bytes cut (`head -c <size-5>`): «It failed», damaged.
  8. The settings of a network: the tile of the export now says «in one file».
- **Open after the review.**
  - Test-first was not complete: the tests of the password export, of the protected file, of the import with a
    password and of the examples were not seen failing before their code. The converter tests and the items of
    the review fix round were, and the shape and lossy converter checks were shown red by breaking them.
  - `member_tool_test.exs` holds the date 2027-03-31, which will expire. Not changed here.
  - «Invite the administrator again» is open to any instance account (ADR-158), and where there is no mail it
    shows the link: of a protected import another account can take that link once it has been imported. Not
    changed; to decide.
- End: 2027-01-01T21:42:59+01:00
