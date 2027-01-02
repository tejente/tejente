---
id: SPRINT-187
title: "OAuth grants everything by default and asks the name of the agent"
slug: oauth-full-and-agent-name
status: queue
priority: 80
created_at: 2027-01-02
depends_on: []
base_branch: dev
target_branch: dev
executor_model: opus
auto_merge: false
max_fix_rounds: 2
estimated_size: M
tags: [oauth, accounts, mcp, web]
---

# SPRINT-187 — OAuth grants everything by default and asks the name of the agent

## Objetivo

A person who connects an agent with their e-mail and PIN writes the name of the agent and presses Allow: the agent can do everything they
can do in that network, and the page says so. `whoami` tells every agent its own name, with an API key and with OAuth.

## Contexto

Asked by Ricardo on 2027-01-02, before the next release: less friction when connecting, and a recognisable name, which the future `souls`
needs. It does not include `souls`.

- Case `case_f8e0f498-634d-481f-807d-f849b3f53e72`, planning work `work_fcbb7992-089d-4fd3-8441-1597d6201c0d`, document
  `document_8a71ba11-125a-41e0-ab9b-b8cab770b9eb`.
- Code read at `3c3f7734` (`dev`).

What the code does today:

- `OAuth.Pages.consent/3` offers only the scopes the client asked for (`read` if it asked for none). `admin` and `full` are never ticked
  (OA4), and `AuthorizeController.decide/4` keeps only scopes that were asked for.
- The `full` scope already means what is wanted (AK1): `FindActorByToken` gives `Roles.full_permissions/1` of the owner at every call. The
  `admin` scope does not: it lacks roles and secrets.
- `accounts.oauth_connections.client_name` holds the name the **program** declared ("Claude"). The actor gets it as `label`, with
  " (OAuth)". The name of an API key is its `label` as it is.
- `ActorJSON.render/1` (`whoami` and `GET /api/me`) returns no name.
- Connecting again with the same client adds a row and leaves the earlier one live; the newest is the one its tokens act as
  (`active_connection/3`). `TodayAgents` already keeps one per client; `ConnectLive` and the Agents tab list them all.

Previous decisions: OA1–OA10, AK1, AG1, CN4, MC36, ADR-071. ADR-085 (the house rules of the network skill are not in `full` for a network
admin) stays. This sprint changes OA4, and with it the alternative ADR-129 discarded ("ticking the administration permissions of OAuth").

## Alcance

### Dentro

**The consent page** (still one page, after the PIN, plain HTML with no script and no external resource):

- **Name of the agent:** an empty, required field, with a visible label and a help text with the example "Muse" that does not disappear when
  typing. Never filled in with the name of the program. Without a valid name nothing is granted, also when the browser does not check it: the
  server shows the page again with the error, keeping what was chosen and written.
- **Permissions:** two options. "Everything you can do in this network", chosen by default, grants the scope `full`, whatever the client
  asked for. "Choose the permissions" shows `read`, `write`, `decide` and `admin`: `read` and the ones the client asked for come ticked,
  `admin` never does.
- **Said out loud:** one clear line, outside the muted text, says that the agent will be able to do everything the person can do in this
  network, now and when their roles change. Next to it, the address the connection returns to.
- **The return address:** the host of the `redirect_uri` (`claude.ai`); for a loopback address, "this computer"; for the private scheme of an
  app, the scheme. Escaped, and with no Unicode conversion of the host.
- "Do not allow" works without a name.

**The server:**

- The form says which option was chosen. With "everything" the boxes are ignored. A form with no option or an unknown one never grants
  `full`. Only `full`, `read`, `write`, `decide` and `admin` can be granted, and never `net:` from the form.
- Name: trimmed, 1 to 80 characters, at least one letter or digit, no control or invisible formatting characters. It is saved in the
  connection (`client_name`), so every place that shows the connection shows it.

**`whoami` and `GET /api/me`:** `name`, the name of the key or of the connection, without " (OAuth)". Left out when there is none. The
description and the help of the tool say it.

**The mail of the PIN:** instead of listing what the program asked for, it says that by default the agent will be able to do everything the
person can do in the network, and that they can change it on the page. It goes on naming the program as self-declared.

**Lists:** the connect screen and the Agents tab show one live connection per person, network and client, the newest. The ones that are
revoked stay as today. The texts that say the agent wrote its own name are corrected: the person writes it, and the older ones keep the name
of the program.

**Documents:** SPEC (OA4, OA4 mail, OA8, OA9, CN4, AG1 and what they touch), SPEC_INDEX, the next free ADR, and a note in ADR-129.

### Fuera

- `souls`, and telling agents of a person from agents of the company.
- Changing the name of a connection from the web: it is changed by connecting again.
- Changing the connections that exist: they keep their name and permissions until they connect again.
- Revoking the earlier connection when connecting again: it may hold webhooks (MC36).
- Adding `knowledge.skill.govern` to `full` for the admins of a network.
- Unique names.
- The suffix " (OAuth)" in the records, and the scopes the metadata announces.

## Plan de implementación

1. Tests first, seen red, with their R-id.
2. `name` in `ActorJSON`, with the name clean for OAuth and the label of the records unchanged.
3. The name rule in `accounts`, next to the other rules of the connection, and its use in `RecordConnection`.
4. The consent page and `AuthorizeController`: option, name, return address, and the page again with the error.
5. The mail of the PIN.
6. One connection per client in `ConnectLive` and `AgentsAdmin`. Do it there, not in `ListConnections`: `ActivityLive` needs the earlier ones
   to name what they did.
7. Texts in English and Spanish, documents, and the help of the tests (`OAuthFlow`).

## Decisiones ya tomadas

By Ricardo, 2027-01-02:

- By default, everything the person can do in the network, without ticking administration, also when the program asks for less.
- The name starts empty and is required: it does not go on without it.
- The page itself says that the agent will be able to do everything the person can, next to the address the connection returns to.
- The house rules of the network skill stay out.
- The connections that exist do not change until they connect again.
- Connecting again hides the earlier connection in the lists and does not revoke it.
- Names may be repeated; `souls` will have to use the id too.
- `whoami` gives the name with an API key and with OAuth.

By the author of the sprint, open to correction:

- "Choose the permissions" always offers the same four, not only the ones asked for.
- The field is called `name`, and it is also in `GET /api/me`, which shares the code.
- The limits of the name are those of an API key, plus the characters that are refused.
- `auto_merge: false`: a person has to look at the page.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] A client that asks for `read`, one that asks for nothing and one that asks for all: writing only the name and allowing, the token
  carries `full` and the network — test over HTTP of the three.
- [ ] With that token, the agent of an admin of the network can list the roles and create an area; that of a member who is not an admin cannot
  create it — test over MCP.
- [ ] The name field comes empty and required, with the example visible outside the field. Empty, only spaces, only invisible characters, with
  a control character or 81 characters: no code, no connection recorded, and the page with the error and what was chosen — one test each.
- [ ] The page carries the line that it will be able to do everything the person can, and the return address, for `https`, loopback and the
  scheme of an app; a hostile address comes out escaped — test of the HTML.
- [ ] "Choose" grants only what is ticked, `admin` is never ticked beforehand, and ticking nothing is `access_denied` — test.
- [ ] A form with no option, with an unknown one, or with `full` or `net:other` among the boxes does not grant them — test.
- [ ] "Do not allow" without a name answers `access_denied` — test, and the button does not ask the browser to check the form.
- [ ] `whoami` and `GET /api/me` return `name` with an API key and with OAuth, without " (OAuth)"; what the agent does is still recorded with
  the suffix — test.
- [ ] The refresh keeps `full` and the network — test.
- [ ] Connecting again with the same client and another name: both lists show one, with the new name; `whoami` gives the new name; the
  activity goes on naming the earlier one; disconnecting it closes both — test.
- [ ] A connection recorded before the change keeps its permissions and its name — test.
- [ ] The mail says the default, in English and Spanish, and lists no scope names — test.
- [ ] The page works with the keyboard and a screen reader (labels, the error tied to its field) and has no script — the accessibility test of
  the OAuth door.
- [ ] `scripts/verify.sh` is green — real output; a test that also fails on `dev` on the same machine is named, with the proof.
- [ ] Screenshots of the page on desktop and mobile, in Spanish: as it opens, with "Choose", and with the error of the name — in the PR.

## Verificación

```bash
cd tejente
mix test apps/tejente_web/test/tejente_web/oauth
mix test apps/tejente_web/test/tejente_web/mail/pin_mail_test.exs
mix test apps/tejente_web/test/tejente_web/screens_accessibility_test.exs
mix test apps/tejente_web/test/tejente_web/live/connect_live_test.exs apps/tejente_web/test/tejente_web/live/agents_tab_test.exs
scripts/verify.sh
```

By Ricardo, before the release and not by the executor: connect a real Claude and a real ChatGPT to a test network of a deployed instance,
never a network in use, and ask each for `whoami`. Expected: they accept the permissions, and answer with the name that was written. Until
then, say in the PR that it is not verified.

## Riesgos y límites

- **Security:** whoever is tricked into starting a connection now grants everything with the PIN and one press. The line, the return address
  and the mail say it; they do not prevent it.
- A client might refuse more permissions than it asked for. OAuth and the MCP specification allow it, and the answer says what was granted;
  not tried with Claude or ChatGPT.
- Two agents that share the registration of one program share the connection: the last name and its permissions in the lists are of both. It
  already happens today; write it in the ADR.
- Do not touch: the PIN, its limits, PKCE, the check of the return address, or what reaches the log (OA9).
- Migrations or schema: no. Public API: one more field in `whoami` and `GET /api/me`. Back: revert; the connections made meanwhile keep
  `full`, which the earlier version already understands.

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
