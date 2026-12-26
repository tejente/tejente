---
id: SPRINT-129
title: "Fix: the request log hides the token of the links that carry it in the path"
slug: hide-link-tokens-in-the-request-log
status: running
priority: 40
created_at: 2026-12-26
depends_on: []
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: S
tags: [bug, logs, security]
---

# SPRINT-129 — Fix: the request log hides the token of the links that carry it in the path

## Objetivo

Whoever reads the log of the server no longer finds in it a link that works: the token of an invitation, an upload, a download or a diagram comes out as `[FILTERED]`. The line keeps the method, the rest of the path, the status and the duration.

## Contexto

Code read at `dev` a1adcf7; paths are relative to `tejente/`.

`plug Plug.Telemetry` (`apps/tejente_web/lib/tejente_web/endpoint.ex`) has no `:log` option, so `Phoenix.Logger` writes `METHOD /path` at `info`, the level of production (`config/prod.exs`). `filter_parameters` covers parameters and never the path, as the documentation of `Phoenix.Logger` says. Reproduced on 2026-12-26 with `Plug.Telemetry` and `Phoenix.Logger` of `deps/`, outside the application: the token of every path below was in the log.

| Path | Lives | What the token opens |
|---|---|---|
| `/invitations/:token`, `/invitations/:token/accept` | 7 days, one use | Joining the network with the roles of the invitation, administrator included, from **any** account: `AcceptInvitation` does not compare the e-mail. The page shows the network, the name and the e-mail |
| `/n/:network/downloads/:token` | 15 min, many uses | The document, with no session |
| `/n/:network/uploads/:token` | 30 min, one use | Depositing only the file whose size and sha256 were announced |
| `/n/:network/uploads/:token/parts/:number`, `…/complete` | 2 h | The same in parts; once completed, `complete` answers the result of the deposit again |
| `/n/:network/diagrams/:token` | 5 min, many uses | The picture, with no session |

The times of uploads and downloads are the defaults: the installation can lengthen them (ADR-091).

- The tokens of `SignedLinks` are signed, not encrypted: even expired, whoever reads the log can decode the claims (ids of the person and of the document, and for an upload the name of the file).
- **A second line leaks the same path.** `force_ssl` in `config/prod.exs` mounts `Plug.SSL`, which logs `Plug.SSL is redirecting GET <path>` at `info` when a request arrives by http. It runs before `Plug.Telemetry`, so the `:log` option of the latter does not reach it. Reproduced too. The Caddy of `deploy/` redirects before the application, but another proxy may not.
- Looked at and clean: `/s`, `/s/paste` and the `/unsubscribe` of the branch `feat/sprint-122-to-126` carry the token after `#`, which is not sent; `/password/reset?token=` and `/oauth/authorize` carry it in the query, which neither line writes; `/n/:network/listen` and the MCP take it in a header. That branch adds no path with a token.

What the documentation says today:

- `docs/DECISIONS.md`, ADR-035: the token of an invitation "is never in an event or the log". The code does not meet it.
- ADR-090, consequences: "As the other signed links, its path is in the request log", and in its extension by SPRINT-072, that a phase name can be read there. **This sprint changes that acceptance**, by decision of the user.
- `docs/FILE_UPLOADS.md`, "Logs": the link may appear in the logs of the proxy and of the server.

## Alcance

### Dentro

- [ ] The request line of the paths of the table is written with `[FILTERED]` in place of the token, whatever the method and the answer.
- [ ] The redirect of `Plug.SSL` writes no line.
- [ ] A test that fails when a route with a token in its path is added without being hidden.
- [ ] SPEC: new R-id in the section "Web" (`R12`, if still free) and its row in `docs/SPEC_INDEX.md`; ADR-090 (both sentences) and `docs/FILE_UPLOADS.md` corrected.

### Fuera

- Taking the token out of the path (after `#` or in a header): it would change links already sent and how agents upload.
- The logs of the proxy, which are of the installation: `FILE_UPLOADS.md` keeps the warning.
- The lines already written in existing logs, and revoking the invitations in them.
- Checking that who accepts an invitation has its e-mail.
- The parameters at `debug`: `token` is already in the filter, and SPRINT-127 completes it.
- The mails that development writes to its log, and crash reports.

## Plan de implementación

1. Tests of the lines, seen red: real requests through the endpoint with `Logger` at `info` (the tests run at `warning`; restore the level with `on_exit`, as `account_mail_test.exs` does).
2. A module `TejenteWeb.RequestLog` in `apps/tejente_web/lib/tejente_web/request_log.ex` with:
   - a pure function that returns the path with the token hidden, or says that there is none. It decides on `path_info` by its first segments (`invitations/<token>/…`, `n/<network>/<uploads|downloads|diagrams>/<token>/…`), whatever follows and whatever the method;
   - the level for `Plug.Telemetry` (`log: {TejenteWeb.RequestLog, :level, []}`): `false` for those paths, `:info` for the rest;
   - a plug, mounted right after `Plug.Telemetry`, that for those paths writes the two lines in the format of Phoenix: `METHOD /path` on arrival and `Sent <status> in <time>` (or `Chunked`) with `register_before_send`.
3. The test of the routes of the router.
4. `log: false` in `force_ssl` of `config/prod.exs`, with its test.
5. SPEC, index, ADR-090 and `FILE_UPLOADS.md`.

## Decisiones ya tomadas

User, 2026-12-26:
- The four kinds of link are covered, not only the invitations. It changes what ADR-090 accepted.
- The token is hidden in the line; the request is not left out of the log.

Settled while planning:
- Why hiding and not `log: false` alone: it costs one small plug, and keeps the status and the duration of uploads and downloads, which are what is looked at when a transfer fails.
- `Plug.Telemetry` only lets the level be chosen, not the text, hence the plug. `conn.request_path` is never rewritten: other code reads it.
- For the redirect of `Plug.SSL` the line is dropped: it cannot be rewritten, and the request that follows by https is logged.
- The function must not raise: `:telemetry` detaches a handler that fails, and the server would be left without request lines. So it does not decode the segments. An address written by hand with `invitations` percent-encoded is not hidden: accepted.
- The names of the network and of the kind of link stay readable. The number of the part too.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] At `info`, `GET /invitations/<token>` and `POST /invitations/<token>/accept` with a real invitation leave a line with `/invitations/[FILTERED]` (and `/accept`) and the token in none — test with captured log.
- [ ] At `info`, a real upload, a real upload in parts (part and `complete`), a real download and a real diagram leave the line with `[FILTERED]` in place of the token, and the token in none — test with captured log.
- [ ] Each of those requests leaves exactly one arrival line and one line with its status and duration (`Sent 200 in …`, `Chunked 200 in …` for the download) — same tests.
- [ ] The token is hidden too with an expired or altered token (403, 404), with a method the route does not take, with a final `/` and with segments after it — test.
- [ ] `GET /log-in` and `GET /n/<network>/documents/<id>` leave the same lines as today, once each and with the whole path — test.
- [ ] Every route of `TejenteWeb.Router.__routes__/0` with a segment `:token` and every kind of `SignedLinks.url/3` comes out hidden by the function of the module — test.
- [ ] With the options of `force_ssl` read from `config/prod.exs` (`Config.Reader`), `Plug.SSL` redirects an http request to `/invitations/<token>` with 301 and writes nothing — test.
- [ ] The first two criteria and that of `Plug.SSL` fail on the code before the fix — output in the PR.
- [ ] `docs/SPEC.md` has the new R-id with the name of its test, its index row is updated, and neither ADR-090 nor `FILE_UPLOADS.md` says that the log of the server has the link — review of the diff.

## Verificación

```bash
cd tejente
mix format --check-formatted
mix compile --force --warnings-as-errors
mix credo --strict
mix test --stale
scripts/verify_boundaries.sh
```

The tests need the Postgres of the project. Never start Docker or OrbStack on the user's machine: if the database is not reachable, the CI of the PR runs them, and the PR says so.

## Riesgos y límites

- What could break: a request logged twice or not at all; the criterion of one line of each guards it. The telemetry events do not change, so the metrics stay the same.
- Not to be touched: the links, their lifetimes, `SignedLinks`, `CustodyPlug`, `DiagramPlug` and `InvitationController`.
- Migrations, schema or public API: no. Going back is reverting the PR.
- The branch `feat/sprint-122-to-126`, not merged on 2026-12-26, edits `docs/FILE_UPLOADS.md`, `DECISIONS.md` and `SPEC.md`, in other parts. SPRINT-127 edits `config/config.exs` and other sections of `SPEC.md`: either can go first.

## Registro de ejecución

> Filled in by the orchestrator/executor. Do not edit by hand while planning.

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
- Start: 2026-12-26T14:05:52+01:00
- Branch: sprint/sprint-129-hide-link-tokens-in-the-request-log
