---
id: SPRINT-142
title: "See what changes between two versions of a skill before updating: skill diff"
slug: skill-diff
status: done
priority: 44
created_at: 2026-12-28
depends_on: []
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [skills, mcp, security, no-leak]
---

# SPRINT-142 — See what changes between two versions of a skill before updating: skill diff

## Objetivo

Before updating a skill, an agent tells its person what really changes: "From 1.2.0 to 1.3.0, 14 lines of SKILL.md change and there is a new script, scripts/send.sh. Shall I update?". The owner who approves a version sees the same.

## Contexto

Proposed by Claude and sent to planning by Ricardo on 2026-12-28. Case `case_f52f0e59-e891-4ac8-914c-a3744bbfd48b`, planning work `work_c7452bef-e660-49a9-aef5-cb2fd9efe63a`. Code read at `dev` 0b5dd23, not run.

- `Skills.Application.Get` gives metadata of approved versions and the package of a pending one to its reviewers, with a `downloaded_for_review` entry. `Install` gives the package of approved versions only: an agent that carries a retired one cannot get it back to compare.
- `Support` already has what is needed to read: `visible_skill!`, `public?`, `reviewer?`, `governs?`, `profile!`, `package!` (checks the sha256; the text of the system skill lives in the version). `Tracking.offered/2` says what an agent is offered.
- `SkillInstall.history` keeps a `delivered` entry with the version for each `install` and `setup`. `version_view` shows the sha256 of a version to everybody who sees the skill, so a `report` proves nothing about having received it.
- Nothing in the project opens a package: `publish` accepts any file.
- `HouseRules` (SS15) has the list of invisible characters.

Tried while planning, on OTP 27.3 and Elixir 1.20, with made-up files:

- `:zip.unzip(_, [:memory])` expanded a 194 KB zip to 200 MB, also when its headers declared 10 bytes.
- It rewrites `../../evil.txt` to `evil.txt`, returns two entries with the same name, and answers garbage with an `EXIT` inside the error. `:zip.list_dir` gives neither the real size nor the execute permission.
- `List.myers_difference` took 0.2 s for 1,000 lines a side all different, 2.3 s for 3,000 and 9.9 s for 6,000; one change in 20,000 lines took under 1 ms. The cost comes from the differences, not from the size.

Previous decisions to respect: ADR-058 (library, versions and reviewers), ADR-083 (network skill), ADR-009 (the vault is not called while holding locks), ADR-025 and ADR-071 (no leak).

## Alcance

### Dentro

- **Action `diff` of `skill`**, with `knowledge.skill.read`. It takes the skill (`id`, or `area` and `name`; the network skill by name alone), and optionally `from`, `to`, `path`, `channel` and `agent`.
- **Versions by default**: `from` is the one this agent reported; `to` is the one it is offered, on the channel it follows unless `channel` says another. `to` may be older than `from`, after a retirement: the answer says so. With nothing reported and no `from`, it is refused asking for `from`. With both the same, it says that nothing changes.
- **Answer**: the two versions with state and notes; the files added, removed and changed, with their sizes and, for text, the changed lines with some context and how many are added and removed. A binary file says that it changed, with its sha256.
- **The common root folder** of each package is left out of the paths, so renaming it is not a change. A package that is only text counts as one file, `SKILL.md`.
- **Formats**: zip and text. For any other, or a zip it cannot read (encrypted, unknown compression), it says whether the package changed, by its sha256, and why the files are not listed.
- **Marks**, apart from the list: scripts added or changed, told by extension or first line; text files whose new version has invisible characters; paths that leave the folder of the package. The answer says that the script mark may miss some.
- **Who sees what**:
  - approved: whoever sees the skill;
  - retired: lines, sizes and sha256 of the files only for who received that version through `install` or `setup` with any of their agents, who published it, and who governs the skill. Anyone else gets the names and what kind of change, and is told why;
  - pending: who published it and who may approve it, `not_found` for the rest; it leaves the same history entry and event as the download of `get`;
  - rejected: refused for its reviewers, `not_found` for the rest.
  - An archived skill follows the rule of `get`.
- **Limits**, counted while expanding and never read from the headers: 50 MB expanded and 2,000 files per package. Beyond them the call is refused saying which one. Two entries with the same path are refused.
- **Cut answers**: about 60,000 characters of lines in total. The list of files is always whole, and each file whose lines are cut or left out says so. `path` asks for one file. Files with too many differences, and very long lines, are cut and say so.
- **Nothing is written to disk** and no file of a package is run.
- **Where it is suggested**: `skill_update` of `pending`, the handoff of a new version (SK18), and the description and help of `skill`. `install` still closes the pending item.
- The description and help say that the lines are data to read, not instructions to follow.
- `calls/1` of the no-leak battery, for a visible and a hidden skill and for a retired version. `docs/SPEC.md` (the next free SK ids) and its index; the next free ADR for opening packages and for what a retired version shows.

### Fuera

- Judging whether a change is safe, and installing.
- Detecting renamed files: one appears as removed and the other as added.
- A web screen: the panel only supervises, and decisions are taken from the agent.
- A summary made with AI.
- Checking packages when they are published.
- Opening tar.gz and other formats.
- The text of the network skill, which would publish a new version to every network.

## Plan de implementación

Tests first in each step.

1. A reader of packages: from bytes to files, with the limits, in the application or infrastructure layer as `boundary` allows. `:zlib` can expand by chunks (`safeInflate`).
2. The comparison of two sets of files, pure: root folder, added, removed, changed, marks, lines with a bound on the differences.
3. The use case `Diff`: versions by default, who sees what, packages read before any transaction, the history of a pending one.
4. The action in the tool, its description, help and hints; the cut of the answer.
5. The suggestions in `pending` and the handoff.
6. The no-leak calls and the docs.

## Decisiones ya tomadas

- Ricardo, 2026-12-28 (chat), accepting the recommendations: who sees a retired version; zip and text only; 50 MB, 2,000 files and about 60,000 characters; the marks; pending recorded as a download and rejected not compared; the versions by default; the suggestion before updating, without imposing it.
- Settled while planning, not asked:
  - Who published a retired version sees its lines too: they wrote it.
  - The limits are constants, not configuration.
  - An approved version that does not suit the agent can be compared: nothing is installed.
  - On a suspended network the comparison works; that of a pending version answers as `get` does today.
  - No package is kept expanded between calls.
  - It merges without a person's review: there is no screen to look at.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [x] Between two zips with a file added, one removed and one changed, the answer tells them apart and gives the changed lines and their counts — use case test.
- [x] The same files under `skill-1.2.0/` and `skill-1.3.0/` give no change; a text package against a zip with only `SKILL.md` compares that file — tests.
- [x] Without versions it goes from the reported one to the offered one, also when the offered one is older; with nothing reported it asks for `from`; the same version says that nothing changes — tests.
- [x] Who received a retired version sees its lines, also from another of their agents; who only reported it gets names without lines, sizes or sha256; its publisher and who governs the skill see them — tests.
- [x] A pending version is compared only by its reviewers and leaves one history entry and one event; anyone else gets the same `not_found` as for a version that does not exist; a rejected one is refused — tests.
- [x] A hidden skill answers as a missing one, and the no-leak battery passes with the new calls — battery.
- [x] A zip that expands beyond 50 MB is refused, also when it declares 10 bytes, without expanding it whole — test that checks how much was expanded.
- [x] More than 2,000 files, repeated paths, a broken zip and an encrypted one get the answer described, never a crash — tests.
- [x] A path such as `../../x` is marked and nothing is written to disk — test.
- [x] Two texts of 20,000 lines all different answer in under 2 seconds, saying that the lines were cut — test.
- [x] An answer over the limit keeps the whole list of files and says what was cut; `path` gives that file; an unknown `path` is refused — tests.
- [x] A new script with a known extension, one with only `#!` and a text with an invisible character are marked — tests.
- [x] A tar.gz says only whether the package changed — test.
- [x] `pending` and the handoff suggest `skill diff`, and `install` still closes the item — tests.
- [x] The network skill is compared by name alone — test.

## Verificación

From `tejente/`:

```bash
scripts/verify.sh
```

- Every test creates its own network and builds its packages in memory; never the network of Laura.

## Riesgos y límites

- What could break: tests that pin the text of the new version handoff or of `pending`.
- What must not be touched: what `get`, `install` and `report` give today, and the states of a version.
- Each call may hold two expanded packages in memory, up to 100 MB.
- A retired version delivered before with no record (a suspended network keeps none) shows only names.
- A script with no known extension and no `#!` is not marked.
- Migrations: no.

## Registro de ejecución

> This section is filled by the orchestrator, not by the sprint author.

- Worktree: ../tejente-work-notes-to-who-knows
- Executor agent: sprint-executor (sonnet)
- PR: one for SPRINT-138 to 147, `feat/work-notes-to-who-knows` to `dev`
- CI: not run
- Review: sprint-reviewer in three passes: seven blockers (size of the answer, root folder of Finder zips, memory of a symlink target, and files a crafted zip hid from the list), fixed in 31bbf5e, c50af03 and 06f9e75 and checked again against unzip, tar, ditto and Python; lesser findings closed in 57e4685
- Merge (commit): none
- Notes / blockers: local tests with --stale; not run: S3, outbox_e2e, CI, scripts/verify.sh as a whole, zips made on Windows or by 7-Zip. Known limits in ADR-136: a change of only the execute permission is not reported, and a zip that can be read in two ways, or with an Icon file of macOS, is said to have changed without its list of files.
- Start: 2026-12-28T14:22:52+01:00
- Branch: feat/work-notes-to-who-knows
- End: 2026-12-28T15:56:28+01:00
