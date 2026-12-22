# Contributing

The application lives in `tejente/`. Architecture and Elixir conventions are in
[`tejente/AGENTS.md`](tejente/AGENTS.md) and [`tejente/CLAUDE.md`](tejente/CLAUDE.md).

## Branches: `dev` works, `main` showcases

| Branch | Role |
| ------ | ---- |
| `dev`  | Integration branch. Branch from `origin/dev` and merge back through a pull request. |
| `main` | Release branch. It only receives pull requests from `dev` and the release pull request of Release Please ([how to release](docs/release-methodology.md)). |

Name branches `feat/<topic>`, `fix/<topic>` or `docs/<topic>`; sprint branches are `sprint/<id>-<slug>`.
Before opening a pull request, run `scripts/verify.sh` inside `tejente/` with the database and the S3
server of the tests up (`docker compose up -d db s3`).

A pull request to `dev` opened by the repository owner is squash-merged once the `Elixir CI` checks are
green; open it as a draft to keep it open.

A push that changes nothing in `tejente/` nor in `elixir-ci.yml` does not run the Elixir jobs again: they show as
skipped, and the `changes` check says why (ADR-100).

Enable the commit message hook once per clone:

```bash
git config core.hooksPath .githooks
```

## Conventional commits

Every commit subject and every PR title must follow the
[Conventional Commits](https://www.conventionalcommits.org/) format:

```text
<type>(<optional scope>): <description>
```

- `type` is required and must be one of the types below.
- `scope` is optional (e.g. `sprint`, `entities`, `web`, `docs`).
- `description` is a short imperative phrase in English, lowercase, with no
  trailing period (e.g. `add retry for blocked sprint`).
- The header (type, scope and description) is at most 100 characters.
- A breaking change adds `!` after the type/scope and a `BREAKING CHANGE:`
  footer in the commit body.

### Types

| Type | Use for |
| ---- | ------- |
| `feat` | A new user-visible capability. Bumps the minor version. |
| `fix` | A bug fix. Bumps the patch version. |
| `docs` | Documentation, sprint skills and methodology files only. |
| `chore` | Maintenance, tooling, sprint state commits (`chore(sprint): ...`). |
| `test` | Tests only, without production code changes. |
| `ci` | CI workflows and repository automation. |
| `refactor` | Internal restructuring with no behaviour change. |
| `perf` | Performance improvements. |
| `build` | Build system, dependencies, Docker or release tooling. |
| `BREAKING CHANGE` | Footer marking an incompatible change. Bumps the major version once 1.0 exists. |

### Examples in English

Valid:

```text
feat(entities): a non-administrator deletes only what they can see
fix(mcp): tolerate purged events in ListActivity
docs(sprint): translate sprint skills, agents and README to English
chore(sprint): queue SPRINT-046 release methodology
chore(sprint): start SPRINT-045
test(roles): cover the effective level preview
ci(release): validate commit subjects on pull requests
refactor(sprint-goals): translate sprint_goals.py output and objectives to English
perf(search): batch vector lookups per request
build(image): add the dev image workflow
feat(api)!: drop the legacy token endpoint

BREAKING CHANGE: clients must send the new API key header.
```

Invalid (rejected by the validator):

```text
sprint: empezar SPRINT-045          # type not allowed
docs(sprint): Fix typo              # sentence-case description
random subject without type         # missing type
feat(entities):add missing scope    # missing space after the colon
```

## PR titles

The PR title uses the same conventional format as a commit subject, e.g.
`docs(sprint): release methodology docs and skills in English`. When a PR is
squashed, the PR title becomes the commit subject; it must therefore
describe the change accurately and pass the validator.

## Validation

`commitlint.config.cjs` holds the rules. It is a standalone Node package
configuration: no `package.json` or Node dependency is added to the Elixir
build in `tejente/`.

Validate a subject locally with Node 22 (first run downloads commitlint through
`npx`; the cache makes later runs offline):

```bash
printf '%s' "feat(entities): a non-administrator deletes only what they can see" \
  | npx -y -p @commitlint/cli@21.3.0 -p @commitlint/config-conventional@21.3.0 commitlint
```

The command exits `0` when the subject is valid and non-zero with the rule
that failed when it is not. To check the last commit of the current branch:

```bash
npx -y -p @commitlint/cli@21.3.0 -p @commitlint/config-conventional@21.3.0 \
  commitlint --from HEAD~1 --to HEAD --verbose
```
