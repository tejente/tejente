---
id: SPRINT-045
title: "Release methodology 1/4: English workspace docs, rules and sprint skills"
slug: release-methodology-docs-and-skills
status: done
priority: 95
created_at: 2026-12-18
depends_on: []
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [release-methodology, english, sprints]
---

# SPRINT-045 — Release methodology 1/4: English workspace docs, rules and sprint skills

## Objetivo

The current repository works as the temporary official-style workspace: the sprint
skills, sprint template, sprint agents, sprint README and contributing rules are
in English, and every new sprint, branch and commit follows the conventional
commit format.

## Contexto

- Work `work_aa02367e-d5aa-4519-b7ac-36ecf5b26950`.
- Custody document `document_65aa8b70-588a-4edb-9c10-c5ffb5848ebb`: "Metodología
  del repo y releases de Tejente (HTML)". It is the source of the release flow:
  sprint → PR with a conventional title → green CI → merge to `dev` → release PR
  `dev → main` → Release Please → tag + GitHub Release + Docker image → build by
  commit.
- Decision taken by Ricardo on 2026-12-18: test the full flow in this repository
  before creating the clean public repository. Use this repository and a dev
  image, then three release cycles without manual intervention before copying the
  configuration to the official repository.
- Decision taken by Ricardo on 2026-12-18: `mix.exs` is the single source of the
  application version for this phase. Release Please will update it later.
- `sprints/README.md` says the sprint is committed to `dev` before running and
  moved to `done/` inside the sprint PR. Use `sprint.py finish` for that.
- `sprints/.sprint-goals-state.json` and
  `sprints/.sprint-goals-history.jsonl` are local state, ignored by git. Do not
  touch them.

## Alcance

### Dentro

- Translate to English, keeping commands, frontmatter keys, file paths and
  semantics unchanged:
  - `.claude/skills/sprint/SKILL.md`
  - `.claude/skills/sprint/template.md`
  - `.claude/skills/sprint/scripts/sprint.py`
  - `.claude/skills/sprint-goals/SKILL.md`
  - `.claude/skills/sprint-goals/config.json`
  - `.claude/skills/sprint-goals/scripts/sprint_goals.py`
  - `.claude/agents/sprint-executor.md`
  - `.claude/agents/sprint-reviewer.md`
  - `sprints/README.md`
- All user-visible output from both scripts must be English: status, errors,
  validation messages, help text and generated `/goal` objectives. Existing
  queue sprint files remain valid because the parser and section names stay
  stable. Add no dependency on an external package.
- Add `CONTRIBUTING.md` for the workspace explaining the conventional commit
  types (`feat`, `fix`, `docs`, `chore`, `test`, `ci`, `refactor`, `perf`, `build`,
  `BREAKING CHANGE`), PR titles, branch names and the `dev`/`main` rule. Include
  examples in English.
- Add `commitlint.config.cjs` (or another equivalent small configuration) and
  document the exact validation command. The executor must run the validator
  against at least one valid and one invalid commit subject without adding a
  Node dependency to the Elixir build.
- Update `sprints/README.md` so sprint state commits use English conventional
  subjects (`chore(sprint): ...`) instead of Spanish `sprint:` subjects. Keep
  the existing queued sprint files readable; do not rewrite completed sprints or
  old commits.
- Keep `AGENTS.md`/`CLAUDE.md` instructions compatible with the translated skills;
  if either references sprint skill wording or base branch, update that reference.
- Check for broken translations in code fences and links with `rg` and a small
  review pass.

### Fuera

- No Release Please, no Docker workflow, no image publishing, no `mix.exs`
  version update and no GitHub repository configuration (later sprints).
- Do not rewrite git history, old sprint files, `docs/`, `design/`, product
  code or production configuration.
- Do not touch `sprints/.sprint-goals-state.json` or
  `sprints/.sprint-goals-history.jsonl`.

## Plan de implementación

1. Translate the two skills, their template/config/scripts, the two sprint
   agents and `sprints/README.md`; preserve all commands and section headings
   used by the scripts and validators.
2. Translate script docstrings, argparse descriptions, statuses, errors and
   generated objectives. Run `python3 -m py_compile` on both scripts and smoke
   test `status`, `next`, `validate` and `preflight` without changing state.
3. Add `CONTRIBUTING.md` and the conventional-commit validation configuration;
   document the English commit examples and the `dev` workshop / `main` showcase
   rule.
4. Run a consistency check over the changed files and the existing queue
   sprints; ensure `sprint.py validate` still accepts all queue files.
5. Commit the change with a conventional English subject and open the sprint PR.

## Decisiones ya tomadas

- The test environment is this repository, not a separate toy repo. Its `main`
  is not changed until the release pipeline is implemented and proven.
- The image used during this phase must be a dev image, never the current
  production image.
- For this phase, `mix.exs` is the version source.
- Existing historical files written in Spanish are not retrospectively
  translated.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] `rg -n "sprint:|empezar|encolar|bloquear|reintentar|cancelar|Instrucciones|Argumentos recibidos|Criterios de aceptación|Preguntas abiertas|Registro de ejecución" .claude/skills/sprint .claude/skills/sprint-goals .claude/agents/sprint-executor.md .claude/agents/sprint-reviewer.md sprints/README.md` returns no Spanish instructions or generated subjects to translate (explanations may quote legacy words only with justification).
- [ ] `python3 -m py_compile .claude/skills/sprint/scripts/sprint.py .claude/skills/sprint-goals/scripts/sprint_goals.py` succeeds.
- [ ] `python3 .claude/skills/sprint/scripts/sprint.py status`, `next` and `validate` work; `sprint.py validate` reports no error for the queue files.
- [ ] `sprint_goals.py preflight --json` returns `ok: true` on a clean synced `dev`.
- [ ] `CONTRIBUTING.md` documents English conventional commits, PR titles, branch names, `dev`/`main` roles and the local validation command.
- [ ] A valid English conventional subject passes and an invalid subject fails with the documented validator.
- [ ] No product code, workflow, image, `mix.exs`, `docs/`, historical sprint files or production configuration is changed.
- [ ] The PR has a conventional English title and CI remains green.

## Verificación

```bash
python3 -m py_compile .claude/skills/sprint/scripts/sprint.py .claude/skills/sprint-goals/scripts/sprint_goals.py
python3 .claude/skills/sprint/scripts/sprint.py status
python3 .claude/skills/sprint-goals/scripts/sprint_goals.py preflight --json
rg -n "sprint:|empezar|encolar|bloquear|reintentar|cancelar|Instrucciones|Argumentos recibidos|Criterios de aceptación|Preguntas abiertas|Registro de ejecución" .claude/skills/sprint .claude/skills/sprint-goals .claude/agents/sprint-executor.md .claude/agents/sprint-reviewer.md sprints/README.md
```

The executor also runs the conventional-commit validator documented in
`CONTRIBUTING.md` with one valid and one invalid English subject and pastes both
results.

## Riesgos y límites

- A careless translation of section headings would make the sprint parser reject
  existing queue files. Keep the parser headings and state labels compatible.
- Do not translate strings used by product code or live protocols.
- Do not change production or secrets.
- If a Spanish instruction remains because it is historical data rather than a
  command, document why in the PR.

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
- Inicio: 2026-12-18T22:35:33+01:00
- Rama: sprint/sprint-045-release-methodology-docs-and-skills
- PR: PR 64
- End: 2026-12-18T22:42:47+01:00
