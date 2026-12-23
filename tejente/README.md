# Tejente: application

Elixir umbrella with the whole product. `apps/tejente_web` is the web and MCP interface; the bounded contexts are
`tejente_knowledge`, `tejente_networks` and `tejente_accounts`. Architecture and conventions: [`CLAUDE.md`](CLAUDE.md),
[`docs/CONTEXT_MAP.md`](docs/CONTEXT_MAP.md) and [`docs/DECISIONS.md`](docs/DECISIONS.md).

## Develop

With PostgreSQL up (`docker compose up -d db`), from this directory:

```bash
mix setup
```

```bash
mix phx.server
```

Then visit [`localhost:4000`](http://localhost:4000). `scripts/verify.sh` runs every check.

The tests of the S3 vault need SeaweedFS too (`docker compose up -d s3`). Without it they fail; to run the rest,
`TEJENTE_TEST_S3=off mix test` leaves them out and says so (`scripts/verify.sh` does not accept it).

## Run it (release) and create the first network

`mix phx.server` is not the way to run the whole product: the periodic jobs, the real adapters (OpenRouter, the
vault, mail) and the MCP endpoint are configured for a **release** (`config/runtime.exs`, production block).
Nothing is read from a `.env` file by itself: you load it into the shell.

1. **Database** (PostgreSQL 17 with pgvector, port 5436):
   ```bash
   docker compose up -d db
   docker compose exec db createdb -U postgres tejente
   ```
2. **Environment**: `cp .env.example .env`, fill the REQUIRED values (`DATABASE_URL`, `SECRET_KEY_BASE`,
   `OPENROUTER_API_KEY`, `TEJENTE_VAULT_DIR`, `TEJENTE_VAULT_KEY`; the file says how to generate each) and, if invitations are
   to be e-mailed, `RESEND_API_KEY`, `TEJENTE_MAIL_FROM` and `TEJENTE_PUBLIC_URL`. Then load it in the shell you will use:
   ```bash
   set -a; source .env; set +a
   ```
3. **Build, migrate, start**:
   ```bash
   MIX_ENV=prod mix assets.deploy && MIX_ENV=prod mix release
   _build/prod/rel/tejente/bin/migrate
   _build/prod/rel/tejente/bin/tejente start
   ```
   The web is at `http://localhost:$PORT`.
4. **The instance admin**: set `TEJENTE_ADMIN_EMAIL` and `TEJENTE_ADMIN_PASSWORD` in `.env` (12 characters or more) before
   starting. At every start the account is created if it does not exist and given the instance admin role; an
   existing account keeps its own password, so you can remove `TEJENTE_ADMIN_PASSWORD` after the first start. Sign in
   at `/log-in` with it. **This account is never a member of a network** (nor is any account with a platform role):
   to use a network too, you need a second account with another e-mail. If the address belongs to a member, the
   application starts without giving the role and the log says so. (To promote an account that already registered, without those variables, run against the
   running release, for an account that is in no network: `bin/tejente rpc 'IO.inspect(TejenteWeb.Release.make_instance_admin("you@example.com"))'`.)
5. **The network, from the web** (`/admin/networks`): create it (id, name and, optionally, the areas as JSON), then
   under "Añadir un miembro" add the network's admin (the e-mail of an account other than the instance admin's, a name in the network, roles) with "Administra la red" ticked; an e-mail without an account gets an invitation. Later the network's admin invites people from "Administrar" → "Miembros".
   From then on `/networks` lists it and its admin manages areas and members from the "Administrar" menu.
   Each member creates their API keys inside the network (network menu → "Claves de API"); a key only
   works in that network. Keys created before network scoping have no network: revoke and recreate them.

## Languages

The UI is translated with Gettext (English in the code, `es` complete). Adding a language is a folder of
`apps/tejente_web/priv/gettext/` plus its code in `config :tejente_web, :locales`, with no
change in `lib/`. See [`docs/I18N.md`](docs/I18N.md): add a language in three steps, contribute a translation and
what to do when `mix gettext.check` fails.

## Install on a server with Docker Compose

`deploy/` has what a server needs: `docker-compose.yml` (application, PostgreSQL with pgvector and Caddy),
`Caddyfile` and `.env.example`. You need Docker Engine 25 or later with Docker Compose 2.24.0 or later (the health
checks use `start_interval`), ports 80 and 443 open, a domain whose DNS points to the server and an OpenRouter API
key.

```bash
cd deploy
cp .env.example .env && chmod 600 .env
```

Fill in `.env` (the file says how to generate each value and which must never change after the first start),
with `TEJENTE_PUBLIC_URL=https://your-domain`. Then:

```bash
docker compose up -d --wait
```

Sign in at `https://your-domain/log-in` with `TEJENTE_ADMIN_EMAIL` and `TEJENTE_ADMIN_PASSWORD`, and create the
first network as in step 5 above.

- **To try it without a domain:** `TEJENTE_PUBLIC_URL=http://localhost`, then open `http://localhost`. This is
  plain http: use it on your own machine only.
- **Without a checkout:** each GitHub Release has `docker-compose.yml` (pinned to that release: leave
  `TEJENTE_TAG` empty), `Caddyfile`, `env.example` and `SHA256SUMS`. Download them into one folder, check them with
  `sha256sum --check SHA256SUMS` and use `env.example` as the `.env.example` above.
- **Image:** `TEJENTE_IMAGE` and `TEJENTE_TAG` name it. While the registry is private, sign in to it
  (`docker login ghcr.io`) or build it here: `docker build -t tejente:local ..`, with `TEJENTE_IMAGE=tejente`
  and `TEJENTE_TAG=local`.
- **Update and roll back:** change `TEJENTE_TAG`, then `docker compose up -d --wait`. The start migrates.
- **Data:** the volumes `pgdata` (database), `vault` (encrypted originals) and `caddy_data` (certificates) of the
  project `tejente-prod`. `docker compose down` keeps them; `docker compose down -v` deletes them. See
  [Backups](#backups).
- **Test of these files:** `deploy/smoke.sh` starts them from scratch with a locally built image, signs in as the
  administrator and removes everything (CI runs it; `SMOKE_IMAGE=<reference>` tests an image instead of building it). With ports 80 and 443 taken, set `SMOKE_HTTP_PORT` and
  `SMOKE_HTTPS_PORT`.

## Deploy on Coolify

The image is built from the `Dockerfile` of this directory; `bin/start` migrates and then serves.

- **Application**: build pack `dockerfile`, base directory `/tejente`, port 4000, **one replica**
  (PubSub and the periodic jobs are local to the node). Health check `GET /health-check`.
- **Database**: Coolify PostgreSQL with image `pgvector/pgvector:pg17`, no public port. Its user creates the
  `vector` and `unaccent` extensions and the `tejente_app` role on the first migration.
- **Storage**: a persistent volume on `/data/vault` (the encrypted originals).
- **Variables**: `scripts/coolify_env.sh <app-uuid> <db-uuid>` copies `.env`, with the database URL of Coolify,
  `TEJENTE_VAULT_DIR=/data/vault` and `TEJENTE_PUBLIC_URL` (set `PUBLIC_URL=…`). `TEJENTE_EMBEDDING_DIMENSIONS`
  is fixed by the first migration. After the first start, remove `TEJENTE_ADMIN_PASSWORD`.
- **Behind Cloudflare**: SSL mode *Full*. With *Flexible* the HTTPS redirect loops.

### Build metadata

`BUILD_NUMBER` and `GIT_COMMIT` are optional Docker build args. When given, the account panel (`/settings`) and the
MCP `whoami` response show them next to the version.

### Backups

With `TEJENTE_VAULT_BACKEND=s3` the originals are in the bucket and their keys in the database: back up both
(the bucket by the means of its provider or yours) together with `TEJENTE_VAULT_KEY`. A server with its files
on disk moves to S3 with two commands of the release: [`docs/FILE_UPLOADS.md`](docs/FILE_UPLOADS.md),
"Moving a disk vault to S3".

Back up the database and the `vault` volume, and keep `TEJENTE_VAULT_KEY` outside the server: without it the
originals cannot be read. Before restoring into a new server, create the role (roles are not in `pg_dump`):
`CREATE ROLE tejente_app NOLOGIN NOSUPERUSER NOBYPASSRLS; GRANT tejente_app TO CURRENT_USER;`
