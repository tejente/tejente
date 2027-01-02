# Environment variables

Every variable that Tejente reads on a server. To install it, start with the [installation guide](INSTALL.md): most
servers only need the [required ones](#required), the [first administrator](#first-administrator) and
[mail](#mail).

- [How to set and change one](#how-to-set-and-change-one)
- [Never change after the first start](#never-change-after-the-first-start)
- [Required](#required) · [First administrator](#first-administrator) · [Mail](#mail) ·
  [Claude and ChatGPT](#claude-and-chatgpt) · [Models](#models)
- [Files in S3](#files-in-s3) · [Size of the files](#size-of-the-files) ·
  [Database connections](#database-connections) · [Jobs and limits](#jobs-and-limits)
- [Search](#search) · [Import of documents](#import-of-documents) · [Separate secrets](#separate-secrets)
- [Of the compose and the image](#of-the-compose-and-the-image)

## How to set and change one

| Way of installing | How |
|---|---|
| Install script | `sudo tejente config set NAME`, then `sudo tejente restart` |
| Docker Compose | Edit `.env`, then `sudo docker compose up -d --wait` in its folder |
| Compose behind your proxy | The same. A variable that is not under `environment:` in the file needs its line there too |
| Coolify, Easypanel | Change it in the panel and deploy again |

- **`docker compose restart` does not read `.env` again.** Use `up -d`, which recreates the application.
- Write no spaces around `=`. In a `.env` of Compose, a value with `$` or ` #` goes in single quotes.
- A variable with an empty value counts as not set, except [`TEJENTE_LLM_MODEL` and `TEJENTE_JUDGE_MODEL`](#models):
  empty turns them off.
- With a wrong value, most variables stop the start and the log names them. The ones marked **warned if wrong**
  keep their default, and the log warns about them at the start.

## Never change after the first start

| Variable | What is lost |
|---|---|
| `TEJENTE_VAULT_KEY` | The stored documents cannot be read again |
| `SECRET_KEY_BASE` | The mail passwords and AI keys of the networks and the signing secrets of webhooks cannot be read; everybody has to sign in again |
| `EVENT_SECRET_KEY` | The signing secrets of webhooks. Setting it later, when it was not set, does the same |
| `POSTGRES_PASSWORD` | Nothing, but the application cannot connect: the database keeps the first one |
| `TEJENTE_EMBEDDING_MODEL`, `TEJENTE_EMBEDDING_DIMENSIONS` | The application does not start: the database is created for one model and one size |

Keep a copy of the first two **outside the server**.

## Required

| Variable | What it is | How to get it |
|---|---|---|
| `TEJENTE_PUBLIC_URL` | The exact address people type, with no path and no final slash. The pages only respond at this address, and the links of the mails use it | `https://tejente.example.com` |
| `DATABASE_URL` | PostgreSQL 17 with pgvector. The compose files build it from `POSTGRES_PASSWORD` | `ecto://USER:PASSWORD@HOST:5432/DATABASE` |
| `POSTGRES_PASSWORD` | Password of the database of the compose files. Letters and digits only: it is part of a URL | `openssl rand -hex 32` |
| `SECRET_KEY_BASE` | Signs the sessions, and other secrets derive from it. 64 characters or more | `openssl rand -hex 48` |
| `TEJENTE_VAULT_KEY` | Encrypts the stored documents. 32 bytes in base64 | `openssl rand -base64 32` |
| `OPENROUTER_API_KEY` | Pays the models. The onboarding does not go on until OpenRouter accepts it | [openrouter.ai/keys](https://openrouter.ai/keys) |

`TEJENTE_VAULT_DIR`, the folder of the stored documents, is also required, but the image already sets it to
`/data/vault`: leave it, and keep a volume there.

## First administrator

| Variable | Value |
|---|---|
| `TEJENTE_ADMIN_EMAIL` | The account that creates and manages networks and never enters them: not your everyday e-mail |
| `TEJENTE_ADMIN_PASSWORD` | 12 to 72 characters. With another length the start stops, and the log says so. Accented letters and symbols count as more than one |

They only create the account: changing the password here later does nothing. After the first start you may remove
**both**; with only one, the application does not start.

## Mail

Optional. Choose Resend **or** SMTP: with both, the application does not start. Without mail, invitations are links
that you copy by hand, and Claude and ChatGPT cannot connect. More in [Mail](../tejente/README.md#mail).

| Variable | Default | What it does |
|---|---|---|
| `TEJENTE_MAIL_FROM` | | The sender, required with either: `tejente@example.com` or `Tejente <tejente@example.com>` |
| `RESEND_API_KEY` | | Turns Resend on. The domain of the sender has to be verified there |
| `TEJENTE_SMTP_HOST` | | Turns SMTP on: only the name of the server, without port. Its certificate must be valid for that name |
| `TEJENTE_SMTP_PORT` | `587` | 1 to 65535 |
| `TEJENTE_SMTP_USERNAME`, `TEJENTE_SMTP_PASSWORD` | | Both, or neither if the server authorizes by address |
| `TEJENTE_SMTP_TLS` | `tls` on port 465, `starttls` on the others | `tls` or `starttls`. There is no option without encryption |
| `TEJENTE_MAIL_ALLOW_PRIVATE` | `false` | `true` lets each network use mail servers of your internal network, on any port |

## External systems

The systems an administrator registers in **Settings > External systems** (see
[External systems](EXTERNAL_SYSTEMS.md)). They need mail, which sends the PIN that confirms each one.

| Variable | Default | What it does |
|---|---|---|
| `TEJENTE_WEBHOOK_ALLOW_PRIVATE` | `false` | `true` lets networks register addresses of your server or internal network, also over `http`. Any administrator of a network can then make the server call them |

## Claude and ChatGPT

| Variable | Default | What it does |
|---|---|---|
| `TEJENTE_OAUTH_NETWORKS` | Empty: off | Networks that Claude and ChatGPT may connect to: `*` for all, or their identifiers separated by commas. It needs [mail](#mail), which sends the PIN |

The install script sets it to `*` when you configure mail. **In every other way you set it yourself**: mail alone is
not enough.

## Models

They run through OpenRouter.

| Variable | Default | What it does |
|---|---|---|
| `TEJENTE_LLM_MODEL` | `anthropic/claude-haiku-5.5` | Reads the imported documents. **Set but empty turns it off**, and documents are then only stored |
| `TEJENTE_JUDGE_MODEL` | `liquid/d1.3` | Decides whether a claim answers a declared question. **Set but empty turns it off** |
| `TEJENTE_EMBEDDING_MODEL` | `perplexity/pplx-embed-v1-0.6b` | Search by meaning. Choose it before the first start |
| `TEJENTE_EMBEDDING_DIMENSIONS` | `1024` | The size of its vectors: it must be the one of the model. Choose it before the first start |
| `TEJENTE_OPENROUTER_ZDR` | `true` | Uses only providers that do not keep the data. Only `false` turns it off |

With another embedding model, the thresholds of [Search](#search) need their own values.

## Files in S3

Optional: the documents go to a bucket, encrypted, instead of the disk. The bucket must exist, and
`TEJENTE_VAULT_KEY` is still required.

> [!WARNING]
> Changing the backend, the bucket or the prefix does not move the files. On a server that already holds documents,
> follow [Moving a disk vault to S3](../tejente/docs/FILE_UPLOADS.md#moving-a-disk-vault-to-s3) first.

| Variable | Default | What it does |
|---|---|---|
| `TEJENTE_VAULT_BACKEND` | `disk` | `disk` or `s3`. The others are only read with `s3` |
| `TEJENTE_S3_ENDPOINT` | Required | `https://s3.example.com`, with no path |
| `TEJENTE_S3_BUCKET` | Required | Name of the bucket |
| `TEJENTE_S3_REGION` | Required | Its region |
| `TEJENTE_S3_ACCESS_KEY`, `TEJENTE_S3_SECRET_KEY` | Required | Its credentials |
| `TEJENTE_S3_PREFIX` | | Folder inside the bucket |
| `TEJENTE_S3_PATH_STYLE` | `true` | `true`: `https://host/bucket/key`. `false`: `https://bucket.host/key` |

## Size of the files

Positive whole numbers; 1 MB is 1,000,000 bytes. Read [File uploads](../tejente/docs/FILE_UPLOADS.md) before raising
them, and raise the limit of your proxy too.

| Variable | Default | What it does |
|---|---|---|
| `TEJENTE_CUSTODY_DEFAULT_MB` | `25` | Largest file, unless the area sets another. Not above the next one |
| `TEJENTE_CUSTODY_MAX_MB` | `25` | The most an area may set. At most 1024 |
| `TEJENTE_CUSTODY_CHUNK_MB` | `25` | A larger file goes up in parts of this size. At most 100 |
| `TEJENTE_CUSTODY_CONCURRENT_TRANSFERS` | `2` | Transfers of large files at the same time |
| `TEJENTE_UPLOAD_LINK_SECONDS` | `1800` | How long an upload link lasts |
| `TEJENTE_DOWNLOAD_LINK_SECONDS` | `900` | How long a download link lasts |
| `TEJENTE_CHUNKED_LINK_SECONDS` | `7200` | How long the link of an upload in parts lasts |

## Database connections

The defaults fit a PostgreSQL of its own. Change them if the database is shared or goes through a pooler.

| Variable | Default | What it does |
|---|---|---|
| `TEJENTE_POOL_BUDGET` | `30` | Connections of the application, apart from a few that only listen |
| `TEJENTE_POOL_KNOWLEDGE`, `TEJENTE_POOL_ACCOUNTS`, `TEJENTE_POOL_NETWORKS` | Split of the budget: 15, 8 and 7 | Share of each part. The ones of knowledge and networks are 2 or more |
| `TEJENTE_DB_MAX_CONNECTIONS` | | `max_connections` of the server. With it, the start checks that the budget fits |
| `TEJENTE_DEPLOY_OVERLAP` | `1` | Old containers still connected while a new one starts, for that check |
| `DATABASE_DIRECT_URL` | `DATABASE_URL` | Connection without the pooler, needed if `DATABASE_URL` goes through one in transaction mode |
| `ECTO_IPV6` | `false` | `true` or `1` connects to the database over IPv6 |

The warning `TEJENTE_DB_MAX_CONNECTIONS is not set` in the log is harmless. With the database of the compose files,
`TEJENTE_DB_MAX_CONNECTIONS=100` removes it.

## Jobs and limits

| Variable | Default | What it does |
|---|---|---|
| `TEJENTE_JOBS_INTERVAL` | `60` | Seconds between the periodic jobs (notices, expiry, imports...). `0` turns them off |
| `TEJENTE_IMPORT_MAX_MB` | `5120` | Largest package of a whole network that can be imported, in MB. Importing with files on local disk needs up to three times that free, and a reverse proxy has to take at least 8 MiB per request ([moving a network](MOVE_A_NETWORK.md)) |
| `TEJENTE_WEBHOOK_URL` | | Address that receives the digests of notices. Without it they go to the log |
| `TEJENTE_HANDOFF_LIMIT_PER_HOUR` | `30` | Handoffs and replies one person or agent may write in an hour |

**Do not import a whole network during an update**, while a server of the release before is still starting: it
takes a network being imported for a deleted one, and one that finishes meanwhile can end up closed, which is put
right only by hand in the database (ADR-158).

## Notices for agents

| Variable | Default | What it does |
|---|---|---|
| `TEJENTE_ENTITY_WORK_NOTICE` | `true` | When an agent looks up a name with `entity search`, the answer also names the works in progress whose title has it, so that it does not repeat them (ADR-163). `false` turns it off after a restart: do so if in real use it is noise, because it was measured with a small sample. **Warned if wrong**, and then it is off |

## Search

Similarities from 0 to 1, measured with the default embedding model. **Leave them unless you change that model.**

| Variable | Default | What it decides |
|---|---|---|
| `TEJENTE_ANSWER_THRESHOLD` | `0.42` | From here a claim counts as an answer |
| `TEJENTE_WEAK_THRESHOLD` | `0.35` | From here, and below the previous one, it is something found but not an answer |
| `TEJENTE_DUPLICATE_THRESHOLD` | `0.87` | From here a proposed claim is marked as a possible duplicate |
| `TEJENTE_UPDATE_THRESHOLD` | `0.75` | From here an imported claim is a change of the existing one |
| `TEJENTE_GAP_SIMILARITY` | `0.8` | From here a question that asks the same as an existing gap joins it |
| `TEJENTE_SAME_QUESTION_SIMILARITY` | `0.9` | From here two questions in different languages are the same |
| `TEJENTE_AREA_CONFIDENCE` | `0.42` | From here a gap goes to the area of its nearest claim |
| `TEJENTE_SUBSCRIPTION_SIMILARITY` | `0.45` | From here a new claim notifies whoever follows that query |

Each claim is also found by other ways of asking for it, its aliases. These are **warned if wrong**:

| Variable | Default | What it does |
|---|---|---|
| `TEJENTE_INDEX_ALIASES` | `true` | `false` stops creating aliases, and what they cost |
| `TEJENTE_CLAIM_QUESTIONS` | `3` | Ways of asking for each claim. A whole number |
| `TEJENTE_ALIAS_EXCERPT` | `true` | Also finds a claim by the words of its document |

## Import of documents

| Variable | Default | What it does |
|---|---|---|
| `TEJENTE_INGEST_MAX_PAGES` | `100` | Most pages of a PDF; a longer one is refused. A wrong value stops the start |

The rest are **warned if wrong**:

| Variable | Default | What it does |
|---|---|---|
| `TEJENTE_SUGGEST_LINKS` | `network` | Links suggested between claims: `off`, `document` (those of the same fragment of a document) or `network` (also the existing ones) |
| `TEJENTE_LINK_THRESHOLD` | `0.7` | Confidence a suggested link needs, above 0 and up to 1 |
| `TEJENTE_MAX_LINKS_PER_CLAIM` | `3` | Most suggested links that leave one claim |
| `TEJENTE_QUESTIONS_INLINE` | `auto` | When the ways of asking are written: `always`, with each fragment; `never`, together at the end; `auto`, with the fragment only in short documents |
| `TEJENTE_GAP_CROSSCHECK` | `true` | Checks whether what is imported answers open gaps |

## Separate secrets

Optional: without them, both derive from `SECRET_KEY_BASE`.

| Variable | What it does |
|---|---|
| `EVENT_SECRET_KEY` | Encrypts the signing secrets of webhooks. Only before the first start: `openssl rand -base64 32` |
| `MCP_SECRET_KEY_BASE` | Signs the MCP sessions, so that you can change it apart: `openssl rand -hex 48` |

## Of the compose and the image

| Variable | What it does |
|---|---|
| `TEJENTE_IMAGE` | Image to run, only in the compose of a release: `ghcr.io/tejente/tejente` |
| `TEJENTE_TAG` | Release to run, such as `v1.2.3` |
| `PORT` | Port inside the container, `4000`. Leave it: the health check and the proxy use that one |
| `BUILD_NUMBER`, `GIT_COMMIT` | Set when the image is built, and shown next to the version |
| `TEJENTE_START_POOLS` | Internal, of `bin/migrate`. Never set it for the server |

`TEJENTE_HOST` and `TEJENTE_PORT` do nothing on a server: the port is `PORT`.
