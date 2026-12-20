# File uploads

How big a file Tejente keeps, how it travels, what it costs and what to change. Everything here is
**theoretical**: the figures come from reading how the code holds a file in memory and encrypts it. They are
**not measured** on any server.

MB means 1,000,000 bytes.

## How a file gets in

| Way | For | Limit |
|---|---|---|
| `custody deposit` with `text` or `file` (base64) | small text and very small files | one MCP request of 1 MiB (about 780 KB of file in base64) |
| `custody deposit` with `name`, `size`, `sha256`, then `PUT` to the `uploadUrl` | anything that is not small text | the limit of the area |

The link is signed, works once and is checked when the request starts, not while the bytes travel:

```bash
curl -T report.pdf "<uploadUrl>"
```

The document exists only if the bytes have the announced size and `sha256`. Downloads use a signed link too.

The server also refuses a call without a `Content-Length` above 15 MB and a base64 file above 10 MiB; a normal
client meets the 1 MiB limit first.

## Variables

Set them in the environment of the server and restart it (`.env.example` lists them). Unset or empty is the
default. The server does not start on a value that is not a positive whole number, on a maximum above 100 or on
a default above the maximum, and says which variable it is.

| Variable | Default | What it sets |
|---|---|---|
| `TEJENTE_CUSTODY_DEFAULT_MB` | 25 | Largest file, in MB, of an area that states no limit |
| `TEJENTE_CUSTODY_MAX_MB` | 25 | Largest file, in MB, of any area (at most 1024) |
| `TEJENTE_UPLOAD_LINK_SECONDS` | 1800 | Life of an upload link |
| `TEJENTE_DOWNLOAD_LINK_SECONDS` | 900 | Life of a download link |
| `TEJENTE_CUSTODY_CHUNK_MB` | 25 | Part size, in MB (at most 100): a file above it goes up in parts |
| `TEJENTE_CUSTODY_CONCURRENT_TRANSFERS` | 2 | Large transfers (parts, completions, large downloads) at once |
| `TEJENTE_CHUNKED_LINK_SECONDS` | 7200 | Life of the link of the parts of a file |

Also needed to keep files: `TEJENTE_VAULT_DIR` (where they are written, encrypted), `TEJENTE_VAULT_KEY` (lose it
and every file is unreadable) and `TEJENTE_PUBLIC_URL` (the address the links are built with).

An area may set its own limit in its policy (`custody.maxBytes`, with `manage_areas`), lower or higher than the
default but never above the maximum: `manage_areas` refuses it, and a higher value already stored counts as the
maximum. To lower the maximum below 25, set `TEJENTE_CUSTODY_DEFAULT_MB` too.

The upload screen of the web (`contribute`) has its own limit of 10 MB and does not follow these variables.

The default is low on purpose. Raising it is the responsibility of whoever runs the server: check memory, disk
and the proxy first.

## Cost: memory

A file is held whole in memory, never streamed. For a file of `S` bytes, the peak while it is handled is:

| Operation | Copies in memory | Formula |
|---|---|---|
| Upload by link | network chunks, assembled file, ciphertext, sealed file (IV, tag and ciphertext) | `4 × S` |
| Download by link | sealed file read from disk, decrypted file | `2 × S` |
| `custody get` of a file that is not small text | the same, only to answer with the link | `2 × S` |
| File in a call (base64, `S` under 780 KB) | request, decoded file, ciphertext, sealed file | `6 × S`, under 5 MB |

Formula for the memory that transfers need, on top of what the application uses when idle (which was not
measured):

```
RAM = MAX × (4 × uploads at once + 2 × downloads or gets at once)
```

`MAX` is `TEJENTE_CUSTODY_MAX_MB`. **The server does not limit how many transfers run at once**, so the formula is
yours to check against your use. Memory is freed by the garbage collector after the request, not at the exact
moment the bytes leave.

## Cost: disk

Each different content is stored once per network: `S` + 28 bytes (IV and tag) and a metadata file under 1 KB.
Every version with different content is another file. While it is written there is a temporary copy. The bytes
are removed when nothing points at them any more (retired or past `retain_until`).

```
Disk = sum of the sizes of the different files kept   (worst case: files × MAX)
```

Back up the vault directory and keep the key apart from it. Importing a document with `ingest` also stores its
text in Postgres.

## Examples

Not measured. "At once" is an assumption: change it to yours.

| | Small server | Medium server | Large server |
|---|---|---|---|
| Server memory | 1 GB | 4 GB | 16 GB |
| `TEJENTE_CUSTODY_DEFAULT_MB` | 10 | 25 | 25 |
| `TEJENTE_CUSTODY_MAX_MB` | 10 | 25 | 100 |
| Assumed uploads / downloads at once | 3 / 5 | 5 / 10 | 10 / 20 |
| RAM for transfers | 220 MB | 1,000 MB | 8,000 MB |
| Files kept | 500 | 5,000 | 10,000 |
| Disk, worst case (every file at the maximum) | 5 GB | 125 GB | 1,000 GB |

## Recommended low values

Start with the defaults (25 MB, 30 minutes to upload, 15 to download). On a server of 1 GB or less use 10 MB for
both sizes. Raise the maximum only when a real file needs it, and lengthen the link lifetimes only for slow
connections: a longer link is a longer time in which a leaked one works.

## Reverse proxy and Cloudflare

Tejente does not configure the proxy. Check it before raising any limit:

- **Request timeout.** Traefik v3 closes a request whose body takes more than 60 seconds to read
  (`respondingTimeouts.readTimeout` of the entry point). In that time 25 MB needs about 3.4 Mbit/s of upload, and
  100 MB about 13.4 Mbit/s. A longer link does not help: the proxy cuts the request, not the link.
- **Cloudflare** Free and Pro take at most 100 MB per request.
- **Body size.** Other proxies may have their own limit (nginx takes 1 MB unless `client_max_body_size` says
  otherwise).
- **Logs.** A link is a secret while it lives and it travels in the path, so it may appear in the logs of the
  proxy and of the server.

Files larger than 100 MB are not supported.
