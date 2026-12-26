---
id: SPRINT-129
title: "Fix: the request log hides the token of the links that carry it in the path"
slug: hide-link-tokens-in-the-request-log
status: done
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

- [x] The request line of the paths of the table is written with `[FILTERED]` in place of the token, whatever the method and the answer.
- [x] The redirect of `Plug.SSL` writes no line.
- [x] A test that fails when a route with a token in its path is added without being hidden.
- [x] SPEC: new R-id in the section "Web" (`R12`, if still free) and its row in `docs/SPEC_INDEX.md`; ADR-090 (both sentences) and `docs/FILE_UPLOADS.md` corrected.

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

- [x] At `info`, `GET /invitations/<token>` and `POST /invitations/<token>/accept` with a real invitation leave a line with `/invitations/[FILTERED]` (and `/accept`) and the token in none — test with captured log.
  - Evidence: `R12 opening and accepting an invitation leaves its lines without the token`: real invitation, accepted by a signed-in account; red before, green after.
- [x] At `info`, a real upload, a real upload in parts (part and `complete`), a real download and a real diagram leave the line with `[FILTERED]` in place of the token, and the token in none — test with captured log.
  - Evidence: `R12 an upload and a download …`, `… an upload in parts …`, `… a diagram …`: real server, encrypted disk vault (no S3), links handed out by the MCP tools.
- [x] Each of those requests leaves exactly one arrival line and one line with its status and duration (`Sent 200 in …`, `Chunked 200 in …` for the download) — same tests.
  - Evidence: `assert_lines/4` of those tests: exactly one arrival line and one `Sent`/`Chunked` line (`Chunked 200` for the download).
- [x] The token is hidden too with an expired or altered token (403, 404), with a method the route does not take, with a final `/` and with segments after it — test.
  - Evidence: `R12 the token is hidden whatever the answer …` (403, 404, 400; `DELETE`, final `/`, `//`, extra segments, more bytes than announced) and `… a body the parsers refuse …` (400).
- [x] `GET /log-in` and `GET /n/<network>/documents/<id>` leave the same lines as today, once each and with the whole path — test.
  - Evidence: `R12 other requests leave the same lines as before` (passed before the fix too, as it should).
- [x] Every route of `TejenteWeb.Router.__routes__/0` with a segment `:token` and every kind of `SignedLinks.url/3` comes out hidden by the function of the module — test.
  - Evidence: `R12 every route and every signed link with a token comes out hidden`: the kinds are read from the spec of `SignedLinks.url/3`, and a route parameter that is in neither list (hidden, public) fails the test.
- [x] With the options of `force_ssl` read from `config/prod.exs` (`Config.Reader`), `Plug.SSL` redirects an http request to `/invitations/<token>` with 301 and writes nothing — test.
  - Evidence: `R12 the redirect to https of production writes no line`: 301, nothing logged.
- [x] The first two criteria and that of `Plug.SSL` fail on the code before the fix — output in the PR.
  - Evidence: Red output under "Red before the fix" (there is no PR).
- [x] `docs/SPEC.md` has the new R-id with the name of its test, its index row is updated, and neither ADR-090 nor `FILE_UPLOADS.md` says that the log of the server has the link — review of the diff.
  - Evidence: R12 in "Web", row of `SPEC_INDEX.md`, both sentences of ADR-090 and `FILE_UPLOADS.md` "Logs" (commit `ca5569e`).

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

- Start: 2026-12-26T14:05:52+01:00
- Branch: feat/sprint-127-to-129 (one local branch for SPRINT-128, 127 and 129, asked for by the user)
- Worktree: /Users/ricardo/Documents/Repos/Tejente/tejente-repos/tejente-SPRINT-127-129
- Executor agent: sprint-executor
- PR: none (local work; `auto_merge` does not apply)
- CI: pending: nothing was pushed
- Review:
- Merge (commit):
- End:
- Commits: `b13e5e9` (fix and tests), `ca5569e` (SPEC, index, ADR-090, FILE_UPLOADS).
- Notes / blockers: none.

### Red before the fix

`/private/tmp/claude-501/s/613657347182/scratchpad/SPRINT-129/red.txt`, `request_log_test.exs` on `da92e65` with the test only: 9 of 10 failed (the one that passed is "other requests leave the same lines").

- Invitation, upload, upload in parts, download, diagram and the refused answers: the captured line held the whole token.
- `Plug.SSL`: `[info] Plug.SSL is redirecting GET /invitations/invented-token to https://example.org with status 301`.
- Routes and pure function: `TejenteWeb.RequestLog` did not exist.

`red-no-rescue.txt`: without the `rescue` of `parse_body`, the refused body leaves no line with its status.

### Decisions taken while implementing

- An error of the parsers is rendered on a connection without the callbacks of the plugs, so Phoenix writes no `Sent` line for it. For the links, `parse_body` writes it (`RequestLog.failed/2`) and reraises; the telemetry events do not change. Other paths stay as they were.
- The hidden path is built from `path_info`: a final or a double slash is not kept in the line.

### Known limits

- An exception raised before the router other than in the parsers leaves the arrival line and no `Sent` line, as for every path today.
- The error log of Bandit for a 500 in one of these requests formats the exception and its stacktrace, which may carry arguments (crash reports, out of scope).
- A path that is not the link as written (`/%69nvitations/…`, `/./invitations/…`, a prefix before it) is logged whole: accepted in "Decisiones ya tomadas" for the encoded one.

### Checks

- `mix format --check-formatted`: ok. `mix compile --force --warnings-as-errors`: ok. `mix credo --strict`: no issues (1820 files). `scripts/verify_boundaries.sh`: ok. `MIX_ENV=test mix ddd.check_migrations`: no issues.
- `request_log_test.exs`, seeds 0 to 3: 10 passed each. `member_tool_test.exs`: 11 passed.
- `mix test --stale` from the umbrella root, `TEJENTE_TEST_S3=off`: exit 0, no failure. shared 23, contracts 1+1+1, event_bus 36, accounts 249, knowledge 2596, networks 285, web 2349 passed.
- No text changed, so `mix gettext.check` was not run.
- Not run: `scripts/verify.sh` in full, the S3 tests and `outbox_e2e` (excluded). The S3 tests are pending on CI.

### Review

Independent review of da92e65..74592e9: no blockers, no fix round. Full web suite with `TEJENTE_TEST_S3=off`: 2349
passed, 13 excluded. R12 now says which addresses are not recognised. Left open, minor:

- A malformed request line makes Bandit log it whole at `error`, token included, before any plug. Not new;
  `log_protocol_errors` in the options of the server would control it.
- The route test takes the kinds of signed link from the `@spec` of `SignedLinks.url/3`: a kind added without
  updating it is not checked.
- `Phoenix.Logger.duration/1` is not public API; a Phoenix that removes it fails the build.
- End: 2026-12-26T14:36:05+01:00
