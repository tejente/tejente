---
id: SPRINT-188
title: "No known vulnerability in the libraries, and every release audits them"
slug: audit-libraries-each-release
status: queue
priority: 95
created_at: 2027-01-02
depends_on: []
base_branch: dev
target_branch: dev
executor_model: opus
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [security, dependencies, oauth, ci, release]
---

# SPRINT-188 — No known vulnerability in the libraries, and every release audits them

## Objetivo

The libraries of `mix.lock` carry no known vulnerability that has a fix, and no release can go out with one: `/release` and the pull
requests to `main` check it.

## Contexto

Ricardo's rule of 2027-01-01 (`claim_9fd11d9a-4a04-473c-a6ec-31560e323e0f`): each release reviews and audits every library used, updates them
and adapts or fixes what is needed. Nothing in the repository does it today. Case `case_1f00008d-2656-41e8-8896-2c49238576dc`, planning work
`work_598c6314-696e-4aa1-b433-cbb67c5ece42`. Code read at `3c3f7734` (`dev`).

Checked on 2027-01-02 against Hex and OSV (`https://api.osv.dev/v1/querybatch`, ecosystem `Hex`), 64 packages. Check again at the start: it
changes.

| Package | Used | Advisories | Fixed in |
|---|---|---|---|
| boruta | 2.3.9 | CVE-2026-49758 | none |
| decimal | 3.2.0 | CVE-2026-137152 | 3.2.1 |
| hpax | 1.1.0 | CVE-2026-129527, -139970, -144493 | 1.1.1 |
| mint | 1.11.0 | CVE-2026-134902, -140329, -142018, -143856, -144881, -144982, -155482 | 1.12.2 |
| mua | 0.2.6 (retired) | CVE-2026-151200 | 0.2.7 |
| plug | 1.20.5 | CVE-2026-155471 | 1.21.0 |
| postgrex | 0.23.0 (retired) | CVE-2026-139965, -151446 | 0.23.1 |

Only behind: bandit 1.16.0, boundary 0.12.1, excellent_migrations 0.4.0, lazy_html 0.1.17, phantom_mcp 0.10.0-rc.3, phoenix 1.8.19, websock
0.5.4, and puid 2.8.0 and rustler_precompiled 0.10.1, which other packages may hold back. All declare MIT or Apache 2.0.

**boruta:** `Boruta.Oauth.Revoke.token/1` does not check that the token belongs to the client that asks. It reaches us: every client we
register carries `public_revoke` (OA10), so whoever holds the token of another agent can disconnect it.

Previous decisions: OA10, ADR-123 (`phantom_mcp` exact; `GET` on the MCP stays 405), ADR-112, ADR-049, ADR-115 (SMTP).

## Alcance

### Dentro, in this order

1. **boruta, first.** `/oauth/revoke` revokes a token only for the client it was issued to, by the access or the refresh value and whatever way
   the client identifies itself. For the token of another client it answers 200 and does nothing, the same as for an unknown token.
2. **The packages with advisories**, to a version that fixes them.
3. **The rest**, to the latest stable version that is compatible, and `phantom_mcp` to the exact latest release candidate of 0.10. What our
   code needs to adapt is adapted here. What another package holds back is written down, with which one.
4. **The audit command**, `scripts/audit_deps.sh` of the umbrella, over every package of `mix.lock`, those of development included:
   - **Blocks** (exit other than 0): an advisory with a published fix; one without a fix and with no valid exception; an invalid or expired
     exception; and not being able to ask, with its own message: not checked is not passed.
   - **Reports** without blocking: packages behind, retired ones, and licences that are not permissive or not declared.
5. **Exceptions**, in a file of the repository: advisory, package, reason and expiry, 90 days at most. It stops being valid when a fix is
   published.
6. **Where it runs:** a job of the CI in the pull requests to `main` only, and in `/release`: in step 0, and again before gate 2, which
   publishes. Gate 1 does not merge with that job red or not run.
7. **Documents:** `docs/release-methodology.md`, the `release` skill, SPEC (OA10 and the new R-ids), SPEC_INDEX and the next free ADR.

### Fuera

- Elixir, Erlang, images, esbuild, Tailwind and the actions of GitHub: SPRINT-189.
- `boruta` 3, which is a beta, and a fork of it.
- Dependabot or any automatic update pull request.
- Running the audit in the pull requests to `dev` or in `verify.sh`.
- Publishing a release.

## Plan de implementación

1. The test of the revocation by another client, seen red, and its fix. Own commit.
2. The packages with advisories, one commit per package or group that goes together, with the tests of what uses them.
3. The rest of the packages; `phantom_mcp` in its own commit.
4. The audit command with its tests, over saved answers: no test calls the network.
5. The job, the skill and the documents.

If step 3 or 4 gets stuck, block with what is missing and leave 1 and 2 ready in their commits: the security part does not wait.

## Decisiones ya tomadas

By Ricardo, 2027-01-02:

- Two sprints, both before the next release; `boruta` first.
- If `boruta` cannot be closed on our side, a written exception with reason and expiry.
- An advisory with a fix available stops the release. A version that is only behind is reported and does not stop it.
- It runs in `/release` and in the pull requests to `main`. No Dependabot.
- Notice of licences that are not permissive.
- The latest compatible stable version; `phantom_mcp` to the newer release candidate; `boruta` 3 stays out.

By the author of the sprint, open to correction:

- `boruta` gets an entry among the exceptions **also when it is closed on our side**: the database goes on listing 2.3.9. Its reason names the
  test that proves it.
- 90 days at most per exception.
- Permissive: MIT, Apache 2.0, BSD, ISC, 0BSD, Unlicense and CC0.
- Advisories of development packages block too: they run on the machines that build the release.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] A client that presents the access or the refresh token of another one gets 200 and that token goes on working; its own stops working —
  test over HTTP, seen red before.
- [ ] The rest of OA10 and OA6 does not change — the tests that exist.
- [ ] `scripts/audit_deps.sh` ends in 0 over the final `mix.lock`, with the exception of `boruta` as the only one — real output in the PR.
- [ ] The same command over the `mix.lock` of `3c3f7734` fails and names the seven packages — real output in the PR.
- [ ] Advisory with a fix, without a fix, with a valid exception, with an expired one, with one of more than 90 days, with one whose fix was
  published, a package only behind, a retired one, a licence that is not permissive, and the service not answering: each gives the result of
  the scope — one test each.
- [ ] A table in the PR with every package: version before, after, and why it stays if it is not the latest.
- [ ] `GET` on the MCP is still 405, and the tests of two servers, of the events and of the split validation pass with the new
  `phantom_mcp` — tests.
- [ ] The CI job exists only for the pull requests to `main` — reading of the workflow, and its commands run by hand.
- [ ] The `release` skill runs the audit in step 0 and before gate 2, and says to stop — reading.
- [ ] `scripts/verify.sh` is green — real output; a test that also fails on `dev` on the same machine is named, with the proof.

## Verificación

```bash
cd tejente
mix test apps/tejente_web/test/tejente_web/oauth
scripts/audit_deps.sh
mix hex.audit
scripts/verify.sh
```

## Riesgos y límites

- An audit says what is known today: a clean result does not mean there are no vulnerabilities.
- It sends names and versions of public packages to OSV and Hex, and nothing of the project: no name of it in the requests.
- If OSV does not answer, the release waits.
- Merging to `dev` protects no instance: the fixes arrive with the release and its deployment.
- Changing many packages at once hides which one broke something: that is why the commits are separate.
- Migrations or schema: no; if a package asks for one, stop and ask. Public API: no. Back: revert the commit of the package.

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
