# File uploads

How big a file Tejente keeps, how it travels, what it costs and what to change. Everything here is
**theoretical**: the figures come from reading how the code holds a file in memory and encrypts it. They are
**not measured** on any server.

MB means 1,000,000 bytes. The decisions are in ADR-092 (`docs/DECISIONS.md`) and ADR-091.

## How a file gets in

| Way | For | Limit |
|---|---|---|
| `custody deposit` with `text` or `file` (base64) | small text and very small files | one MCP request of 1 MiB (about 780 KB of file in base64) |
| `custody deposit` with `name`, `size`, `sha256`, then `PUT` to the `uploadUrl` | a file up to the part size (25 MB) | the limit of the area |
| the same `deposit`, then `PUT` of each part and one `POST` to complete them | a file above the part size, up to 1024 MB | the limit of the area |

A link is signed and checked when its request starts, not while the bytes travel. A file up to the part size
goes in one request and its link works once:

```bash
curl -T report.pdf "<uploadUrl>"
```

A file above the part size (`TEJENTE_CUSTODY_CHUNK_MB`, 25 MB) answers `partUrl`, `completeUrl`, `partSize` and
`parts` instead. Cut the file in parts of exactly `partSize` bytes (the last one is what is left), send each one,
numbered from 1, and complete:

```bash
split -b 25000000 big.iso part_          # part_aa, part_ab, ...
n=1
for f in part_*; do
  curl -T "$f" "${partUrl/\{part\}/$n}"     # retry the same call if it fails or answers 503
  n=$((n+1))
done
curl -X POST "<completeUrl>"             # answers the document, with its sha256
```

- Each part is its own request, so the proxy limits of a request (Traefik 60 s, Cloudflare 100 MB) bound the
  part, not the file. A part may be sent again: the last one sent counts. Parts may go in any order and at the
  same time, but the server takes only `TEJENTE_CUSTODY_CONCURRENT_TRANSFERS` large transfers at once and
  answers `503` with `Retry-After: 5` to the rest: try again.
- Completing refuses a part that is missing (and says which), a part of another size and a file that is not the
  announced `sha256` (the parts stay, so one can be sent again). Completing twice answers the same document.
- The parts wait encrypted until the file is completed, on the server disk or, with S3, in the bucket. They are removed when the link ends
  (`TEJENTE_CHUNKED_LINK_SECONDS`, 2 hours) plus ten minutes, and when the file is completed.
- The link for parts is checked at each request: the person must still be a member, the key must be alive and
  allowed to write documents, and the area must still take the file.
- A full disk answers `507 insufficient_storage` and leaves nothing of the part that failed.
- A network born from open registration has a limit of storage (OR10): past it the link is refused, or the part with
  `507 storage_full` when the room went meanwhile. The parts already sent count until the file is completed or its
  link ends.
- With the defaults (maximum and part both 25 MB) nothing goes in parts.

The document exists only if the bytes have the announced size and `sha256`. Downloads use a signed link too and
are streamed.

The server also refuses a call without a `Content-Length` above 15 MB and a base64 file above 10 MiB; a normal
client meets the 1 MiB limit first. `ingest` does not take these files: it reads a document by `documentId` only
up to 25,000,000 bytes and says so. It reads text, Markdown and PDF that carries text; a PDF of more than
`TEJENTE_INGEST_MAX_PAGES` pages (100), damaged or with a password is refused (ADR-099).

## Variables

Set them in the environment of the server and restart it (`.env.example` lists them). Unset or empty is the
default. The server does not start on a value that is not a positive whole number, on a maximum above 1024, on a part above 100 or on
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

Also needed to keep files: `TEJENTE_VAULT_DIR` (where they are written, encrypted; not with S3), `TEJENTE_VAULT_KEY` (lose it
and every file is unreadable) and `TEJENTE_PUBLIC_URL` (the address the links are built with).

An area may set its own limit in its policy (`custody.maxBytes`, with `manage_areas`), lower or higher than the
default but never above the maximum: `manage_areas` refuses it, and a higher value already stored counts as the
maximum. To lower the maximum below 25, set `TEJENTE_CUSTODY_DEFAULT_MB` too.

The upload screen of the web (`contribute`) has its own limit of 10 MB and does not follow these variables.

The default is low on purpose. Raising it is the responsibility of whoever runs the server: check memory, disk
and the proxy first.

## Cost: memory

A file up to the part size is held whole in memory, never streamed. For a file of `S` bytes, the peak while it
is handled is:

| Operation | Copies in memory | Formula |
|---|---|---|
| Upload by `uploadUrl` | network chunks, assembled file, ciphertext, sealed file (IV, tag and ciphertext) | `4 × S` |
| Download of a file stored whole (up to the part size) | sealed file read from disk, decrypted file | `2 × S` |
| `custody get` of a file that is not small text | nothing is read: only the size is looked at | about 0 |
| File in a call (base64, `S` under 780 KB) | request, decoded file, ciphertext, sealed file | `6 × S`, under 5 MB |
| A part, its completion, or the download of a file in blocks | a few blocks of 1 MiB at a time | about 5 MB, whatever `S` is |

Formula for the memory that transfers need, on top of what the application uses when idle (which was not
measured):

```
RAM = MIN × (4 × uploads at once + 2 × downloads or gets at once) + 5 MB × TEJENTE_CUSTODY_CONCURRENT_TRANSFERS
```

`MIN` is the lower of `TEJENTE_CUSTODY_MAX_MB` and `TEJENTE_CUSTODY_CHUNK_MB`: the biggest file that is held
whole. **The server limits only the large transfers** (parts, completions and downloads of files above the part
size) to `TEJENTE_CUSTODY_CONCURRENT_TRANSFERS`; the single-request uploads and downloads up to the part size are
not limited, so the first term is yours to check against your use. Memory is freed by the garbage collector after
the request, not at the exact moment the bytes leave.

These figures are theoretical, not measured on a server. The test suite checks only that the memory of an upload
by parts and of a download does not grow with the size of the file: in one run, a file of 25 MB and one of
105 MB each took about 20 MB above what the test VM used before.

## Cost: disk

Each different content is stored once per network: `S` plus 28 bytes (IV and tag) for a file stored whole, `S`
plus 16 bytes per MiB for a file stored in blocks, and a metadata file under 1 KB. Every version with different
content is another file. While a file is written there is a temporary copy. The bytes are removed when nothing
points at them any more (retired or past `retain_until`).

A file in parts needs room for its parts (`S`) until it is completed, and for the sealed file (`S`) while it is
completed: up to `2 × S`. Parts nobody completes stay until their link ends plus ten minutes.

```
Disk = sum of the sizes of the different files kept + 2 × the files being uploaded   (worst case: files × MAX)
```

Back up the vault directory and keep the key apart from it. Importing a document with `ingest` also stores its
text in Postgres.

## Files of a deleted network

Deleting a network removes its files, parts of uploads included (TN10). On disk they are the folder
`<TEJENTE_VAULT_DIR>/<network>/`. You only have to do something by hand in the two cases below.

### A folder or `.stage` that is a symbolic link

Tejente removes nothing through a symbolic link: if the folder of the network, or its `.stage`, is one, it removes
nothing, and the server log names the path (`is a symbolic link`). The removal is tried 10 times and then given up:
**removing the link after that does not make Tejente remove anything**, so finish by hand.

1. Look at where the link points (`ls -l <path>`). Remove there only what belongs to the deleted network and
   nothing else. **Never remove the folder of another network nor the vault directory**, whatever the link says.
   A link may point at one of them, or at a place several networks share: if you cannot tell what is of the
   deleted network, leave it.
2. Remove the link itself, with `rm <path>` (no slash at the end, no `-r`).
3. If the folder of the network is still there (the link was its `.stage`), remove it with the steps of
   [Removing the folder by hand](#removing-the-folder-by-hand).

### Folders left by earlier releases

With the files on disk (the default), releases before this fix deleted the rows of a network and **left its
folder**, encrypted. Updating does not remove those folders: a command cannot tell a deleted network from a
wrong database, so it is yours to check, and to remove them by hand.

### Removing the folder by hand

On a server installed with `install.sh`:

```bash
cd /opt/tejente
sudo docker compose exec -T db psql -U postgres -d tejente -c "SELECT id, status FROM networks.networks ORDER BY id"
sudo docker compose exec -T app ls -A /data/vault
```

Elsewhere, run the same query on the database of the server (the one of its `DATABASE_URL`) and list its
`TEJENTE_VAULT_DIR`.

Every folder must be explained by that list, as a network that is active, suspended or deleted (a deleted network
stays in the table). The only other names to expect are `_system_check`, `.removed` and `lost+found`. **If any
other folder is not in the list, remove nothing until you know why.** You may be looking at another database
(another installation, an old copy, a restore of before the network existed), and those files may be the only copy
of a network in use.

Remove only the folders whose name is the `id` of a network with status `deleted`. Move each one aside first,
inside the same directory (no network name starts with a dot):

```bash
sudo docker compose exec -T app mkdir -p /data/vault/.removed
sudo docker compose exec -T app mv -nT /data/vault/<network> /data/vault/.removed/<network>
sudo docker compose exec -T app ls -A /data/vault /data/vault/.removed
```

If `<network>` is still in `/data/vault`, nothing was moved: there was already a `.removed/<network>`, from an
earlier time. Look at what each one holds, and move this one under a free name, such as
`/data/vault/.removed/<network>-2`.

Check that the documents of the other networks still download, and then delete it. **This cannot be undone.**

```bash
sudo docker compose exec -T app rm -rf /data/vault/.removed/<network>
```

## Keeping the files in S3

`TEJENTE_VAULT_BACKEND=s3` keeps the files in an S3-compatible bucket (ADR-102); `.env.example` lists the
variables. Links, limits and what a client does are the same, and downloads still go through the server. The
bucket receives only ciphertext; the key of each file is in the database.

- `TEJENTE_VAULT_DIR` is not needed. The parts of an upload wait in the bucket, encrypted (ADR-105). Each part
  is written, encrypted, to the temporary directory of the server while it is received, then sent and removed:
  room for the part size times `TEJENTE_CUSTODY_CONCURRENT_TRANSFERS`. No copy of the whole file is written.
- Memory: a file up to the part size as above; a completion holds one part of the upload to S3 (8 MiB) and a
  download four blocks (4 MiB), whatever `S` is. Theoretical, not measured.
- Objects of retired or expired files are removed by a job that runs every `TEJENTE_JOBS_INTERVAL` seconds (0
  turns it off in that node: at least one node must run it).
- Switching an existing server does not copy its files by itself: see "Moving a disk vault to S3" below.
- Parts nobody completes are removed from the bucket after the life of their link; when S3 does not answer,
  requests are refused with `vault_unavailable` and may be tried again.

### Several servers

With `s3`, several servers may answer behind a balancer. They need the same database, the same bucket and
prefix, the same `TEJENTE_VAULT_KEY`, the same `SECRET_KEY_BASE` (and `MCP_SECRET_KEY_BASE` or
`EVENT_SECRET_KEY` if set) and the same public address (`TEJENTE_PUBLIC_URL`). The parts of one upload may go to
different servers, and only one completes it at a time (another answers `409 completing`).
`TEJENTE_CUSTODY_CONCURRENT_TRANSFERS` is a limit of each server, not of all of them.

**Updating to this version or going back from it** (ADR-105): with `s3`, do not mix the old and the new
release (no rolling update: stop every old server before serving with the new one), and do not delete networks
on the previous release, which does not know the tables of the parts. If one was deleted there, remove its
rows from `knowledge.vault_uploads`, `knowledge.vault_parts` and `knowledge.upload_claims` and, in the bucket,
what is under `<prefix>/<network>/`. These tables have row level security: run the deletes with
`app.network_id` set to that network in the same transaction, or with a role that bypasses it (a superuser or
`BYPASSRLS`); otherwise they delete nothing:

```sql
BEGIN;
SELECT set_config('app.network_id', '<network>', true);
DELETE FROM knowledge.vault_parts WHERE network_id = '<network>';
DELETE FROM knowledge.vault_uploads WHERE network_id = '<network>';
DELETE FROM knowledge.upload_claims WHERE network_id = '<network>';
COMMIT;
```

**Webhooks of MCP events** (MC26-MC29, ADR-112) work with several servers on one database, which need not be
connected to each other: they also need the same `EVENT_SECRET_KEY` (or `SECRET_KEY_BASE`). One server delivers
each subscription; `events/subscribe` and `events/unsubscribe` may go to any of them.

| What happens | What the receiver sees |
|---|---|
| The delivering server stops in order | another claims its subscriptions within 10 s and starts them in turn; nothing repeated, unless a post took over 6 s |
| It dies | another claims them within 40 s and goes on from the last saved position; what came after it is posted again |
| It loses the database | it stops posting new events at once and drops its deliveries 25 s after its last renewal |
| Unsubscribe or new secret on another server | no new event is posted by the old one; retries of events it had read may go on for 10 s (25 s without the database) |
| Refresh on another server | the subscription moves there: posts in flight are repeated, the count towards suspension starts again, and a second move within 5 minutes loses the grace of the old secret |
| The key or OAuth connection that subscribed or refreshed last is revoked, expires or loses the permission (a connection expires with its last token) | one signed `terminated`; the subscription is removed (MC36, ADR-124). A subscription made before this keeps going until it is refreshed |
| OAuth is turned off for the network | nothing new from the webhooks of its connections until it is on again; nothing is ended |
| The member loses the area or claim followed | one signed `terminated` within about 10 s (MC38, ADR-126); a lost role stops what is sent to it in the same time |
| Network suspended, later active again | nothing is posted and the row is kept; it resumes by itself from the saved position, with the events of that time, filtered by the permissions of now |
| Member removed | nothing is posted and the row is kept until it expires. The name stays reserved (MB3), so a person invited again joins under another name and subscribes again |
| The member gains access to an area | its new events are posted; one that happens within 5 s of the change may be skipped |

**Streams of MCP events** (`events/stream`, MC38, MC39, ADR-126) follow the same rules as they are open: each server
keeps the configuration of a network 5 s for its streams and webhooks, and asks for the key before each read.

| What happens | What the stream gets |
|---|---|
| The member loses the area or claim followed, is removed, or the network is deleted | one `notifications/events/terminated` within about 10 s |
| The member loses a role | nothing more that is sent to it, within about 10 s; what is sent by name goes on |
| The network is suspended | it stays open and reads as a poll does |
| Its key or OAuth connection is revoked, expires or loses the permission | one `notifications/events/terminated` within about 5 s, with nothing after it |
| OAuth is turned off for the network | nothing until it is on again; it is not ended |
| The database does not answer | `notifications/events/error` at each read, and then the events missed |

A repeated event has the same `eventId`. The server that starts first takes all the free subscriptions.

**During a rolling update** to the release with this (any backend of files that allows one): the old servers go on
delivering every subscription, so events may be posted twice until the last one stops; an unsubscribe or a new
secret sent to one kind of server may be undone or missed by the other. An old server saving its position may
bring back a subscription unsubscribed on a new one, and **it stays after the update**, for ever if it has no
expiry: unsubscribe again once the last old server has stopped. Refreshing settles a secret or an expiry. With `s3`, the rule above (no rolling update from a release before ADR-105) still comes first.

This covers files and webhooks. Other things each server still keeps to itself (screens that do not refresh,
limits counted per server) are not solved: see the list of SPRINT-088 before running more than one.

## Moving a disk vault to S3

Two commands of the release (ADR-108) copy the files of a disk vault to the bucket and then remove the local
copy. The server may keep running while the first one works. They are run with `bin/tejente eval` (in the
image, `/app/bin/tejente`), with the same environment as the server; they start no web server. Only one of them
runs at a time on a database: a second one says so and stops.

**Before.** Back up the database, the vault directory and `TEJENTE_VAULT_KEY`. Create the bucket and add the
`TEJENTE_S3_*` variables to the environment of the server; it ignores them while it is on disk.

**1. Copy, with the server still on disk.** The variable in front says S3 to this command only:

```bash
TEJENTE_VAULT_BACKEND=s3 /app/bin/tejente eval 'TejenteWeb.Release.copy_vault_to_s3()'
```

Each file goes as it is (the same ciphertext, wrapped key, format and retention), is read back from the bucket
and opened, and is recorded only if its sha256 is that of its ref. It can be stopped and run again: what is
recorded is skipped. It ends with counts and the refs that failed; the status is 1 when something failed.

**Before switching, see to the imports.** An import that is waiting reads its file from the vault. After the
switch, a file not copied yet is not there: the import fails and, after three attempts (`max_import_attempts`),
stays failed and is not tried again; the file has to be sent again. Either wait until no import is pending
(`list_imports`) and run step 1 once more just before switching, or switch with `TEJENTE_JOBS_INTERVAL=0`, which
stops every periodic job of the server (imports, notices, expiries), and restore it with another restart after
step 3.

**2. Switch.** Set `TEJENTE_VAULT_BACKEND=s3` in the environment of the server and restart it (with several
servers, all of them: stop every old one first). Keep `TEJENTE_VAULT_DIR`, the commands read it.

**3. Copy again**, now without the variable in front:

```bash
/app/bin/tejente eval 'TejenteWeb.Release.copy_vault_to_s3()'
```

It copies what was deposited on disk since step 1 (until this run ends, those files cannot be downloaded) and
removes from S3 what step 1 brought and was retired or expired on disk since. It never removes what was stored
on S3, and it brings back nothing retired on S3.

**4. Check.** `failed: 0` in the last run, download some documents, and see what the removal would delete:

```bash
/app/bin/tejente eval 'TejenteWeb.Release.remove_local_vault(dry_run: true)'
```

A file of a content retired less than an hour ago is listed as failed and the status is 1, although nothing is
wrong: wait an hour and look again.

**5. Remove the local copy.** It cannot be undone.

> **Every server must already be on S3 before you run this.** If any server is still on disk while it runs, a
> file sent to that server at that moment can be lost for good: nobody can bring it back, it has to be sent
> again. The command cannot tell what a server is serving from, so check it yourself. Never put the variable of
> step 1 in front of it.

```bash
/app/bin/tejente eval 'TejenteWeb.Release.remove_local_vault(confirm: true)'
```

It first reads back from S3 every file of the local copy, and then looks at each one again right before
deleting it: one whose files or records changed meanwhile is kept and reported, as is a content without its
record, a temporary file, or a file of a retired content, written less than an hour ago. Either ends the command
with status 1: run it again. If one is neither verified there nor shredded, or
something shredded on disk is still in S3, it deletes **nothing** and names it. It deletes only the files of the
vault (by their names) inside the folders of the networks of the database, follows no link, and leaves the
directory, the folders and anything else. It can be run again. Once it is done `TEJENTE_VAULT_DIR` may be unset.

### If the removal stopped half way

Before it deletes a file, the removal renames it to a hidden name in the same folder:
`.vault_<sha>.json.aside-<12 characters>` (the record, which holds the key) and
`.vault_<sha>.bin.aside-<12 characters>` (the content). If the process stops there (the machine goes away, the
container is killed), those hidden files may be **the only copy** of the file. **Do not delete them.**

Run the copy, or the removal again: both first put the pair back (`put back after a removal that stopped half
way`) when the record opens the content and the content was not retired, and never over a file that is there.
What they cannot put back they name in their messages. To put it back by hand (for example on a file system
without hard links, where the commands cannot):

```bash
cd "$TEJENTE_VAULT_DIR/<network>"
ls -a | grep aside-
# the content first, then the record; -n never writes over a file that is there
mv -n .vault_<sha>.bin.aside-<characters> vault_<sha>.bin
mv -n .vault_<sha>.json.aside-<characters> vault_<sha>.json
```

Before running either command, check that **both** plain names are free: moving only one of them would put an old
record beside a newer content. If a name is already taken, leave the hidden files where they are, check with the one-liner below that the pair
with the plain names opens, and only then decide about the hidden one. With only one hidden file of a ref, its
partner is the file with the plain name, or it was already deleted: then the file is in the bucket, or had been
retired. Run the copy and the removal again in any case and read what they say.

### What the commands report and leave

- **None of the folders is of a network of this database**: both commands stop without doing anything.
  `DATABASE_URL` and `TEJENTE_VAULT_DIR` are not those of the same server.
- **Recorded by an earlier run, not read again** (`copy`): those files are skipped. The dry run of the removal
  reads every one of them.
- **Folders of deleted networks, or of networks this database does not have**, are neither copied nor removed.
  A deleted network may have left its files on disk: see [Files of a deleted network](#files-of-a-deleted-network).
- **Parts of uploads that were not completed** (`<network>/.stage/`) are not copied and not removed: send those
  files again, and remove the folders by hand.
- **Gone from the disk but not shredded** (`copy`): the file is not on disk and no record says it was retired.
  It stays in S3. Look at why the file is missing.
- **A network folder that is not there or cannot be read** while files were copied from it: nothing of it is
  removed from S3. A directory that is not mounted is never read as "everything was shredded".
- **A file that fails** (`copy`) is named with the reason: a damaged record or content on disk, or what S3
  answered. Fix it (for a damaged file, restore it from the backup) and run the copy again. A file nothing can
  restore blocks the removal; decide about it by hand.
- **`its key does not open with TEJENTE_VAULT_KEY`**: the command does not have the key of the server, or
  the record was written with another. Nothing is wrong with the file: give the command the right key. **Do
  not delete any record.**
- **An object lost or damaged in the bucket** after it was recorded: the copy skips what is recorded, and the
  removal refuses it. The record holds the only key S3 has of that object, so first make sure that it is the
  object that is wrong:

  1. The command has the `TEJENTE_VAULT_KEY`, `TEJENTE_S3_BUCKET`, `TEJENTE_S3_PREFIX` and
     `TEJENTE_S3_ENDPOINT` of the server. A wrong bucket or prefix looks like a lost object.
  2. The removal said `what the bucket holds does not open with the content of its ref`, or `S3 answered 404`.
     Never do this for `S3 could not be reached`, for another answer of S3 (a `403`, a `500`) or for the key.
  3. The local file is still good: this prints a sha256 that must be that of the ref (`vault_<sha256>`).

     ```bash
     /app/bin/tejente eval 'alias Tejente.Knowledge.Shared.{Domain.Scope, Infrastructure.DiskVault}
       DiskVault.open(Scope.new("<network>"), "<ref>").stream
       |> Enum.reduce(:crypto.hash_init(:sha256), &:crypto.hash_update(&2, &1))
       |> :crypto.hash_final() |> Base.encode16(case: :lower) |> IO.puts()'
     ```

  Only then delete the record of that ref and run the copy again. S3 may keep a longer retention than the
  local file (a document stored again on S3 extends it): note `retain_until` and put it back afterwards.

  ```sql
  BEGIN;
  SELECT set_config('app.network_id', '<network>', true);
  SELECT retain_until FROM knowledge.vault_files WHERE network_id = '<network>' AND ref = '<ref>';
  DELETE FROM knowledge.vault_files WHERE network_id = '<network>' AND ref = '<ref>';
  COMMIT;
  -- after the copy, when retain_until was not empty:
  BEGIN;
  SELECT set_config('app.network_id', '<network>', true);
  UPDATE knowledge.vault_files SET retain_until = GREATEST(retain_until, '<noted>')
   WHERE network_id = '<network>' AND ref = '<ref>';
  COMMIT;
  ```

  The old object stays in the bucket with no record, which does no harm.
- A copy stopped half way may leave one object in the bucket; the job of a server on S3, or a later copy,
  removes it an hour or more later.
- Cost: the copy reads each file back once, and the removal reads all of them again. A file stored whole (up
  to the part size) is held whole in memory while it is checked; a file in blocks, 4 MiB at a time.

### After the move

- **Going back to `disk`** does not bring files back from S3. What was stored on S3 is not on disk, and after
  step 5 nothing is: those documents cannot be downloaded until the server is on S3 again. There is no copy
  from S3 to disk.
- **Until step 5 the local copy still holds the keys** of documents retired or expired after the switch: retiring
  on S3 does not touch the disk. The removal takes them.
- **Backups.** With S3 the backup of the files is that of the bucket, by the means of its provider or yours.
  Keep it together with the database (it has the keys) and `TEJENTE_VAULT_KEY`: any one of the three without the
  others restores nothing.

## Compatibility

A file in blocks cannot be opened by a release without this feature (ADR-092): do not roll back past it while
files in blocks exist. Files stored before open as they did.

## Examples

Not measured. "At once" is an assumption: change it to yours.

| | Small server | Medium server | Large server |
|---|---|---|---|
| Server memory | 1 GB | 4 GB | 16 GB |
| `TEJENTE_CUSTODY_DEFAULT_MB` | 10 | 25 | 25 |
| `TEJENTE_CUSTODY_MAX_MB` | 10 | 25 | 1024 |
| `TEJENTE_CUSTODY_CHUNK_MB` | 25 | 25 | 25 |
| `TEJENTE_CUSTODY_CONCURRENT_TRANSFERS` | 2 | 2 | 4 |
| Assumed uploads / downloads at once up to the part size | 3 / 5 | 5 / 10 | 10 / 20 |
| RAM for transfers | 220 MB | 1,000 MB | 2,020 MB |
| Files kept | 500 | 5,000 | 1,000 |
| Disk, worst case (every file at the maximum) | 5 GB | 125 GB | 1,000 GB |

## Recommended low values

Start with the defaults (25 MB, 30 minutes to upload, 15 to download, 2 hours for parts). On a server of 1 GB or
less use 10 MB for both sizes. Raise the maximum only when a real file needs it, and lengthen the link lifetimes
only for slow connections: a longer link is a longer time in which a leaked one works.

## Reverse proxy and Cloudflare

Tejente does not configure the proxy. Check it before raising any limit:

- **Request timeout.** Traefik v3 closes a request whose body takes more than 60 seconds to read
  (`respondingTimeouts.readTimeout` of the entry point). In that time 25 MB needs about 3.4 Mbit/s of upload.
  A file in parts is not bound by that, only each part is: for a slow connection lower
  `TEJENTE_CUSTODY_CHUNK_MB`. A longer link does not help: the proxy cuts the request, not the link.
- **Cloudflare** Free and Pro take at most 100 MB per request: keep the part size below it (the server does not
  accept a part size above 100 MB).
- **Body size.** Other proxies may have their own limit (nginx takes 1 MB unless `client_max_body_size` says
  otherwise).
- **Logs.** A link is a secret while it lives and it travels in the path, so it may appear in the logs of the
  proxy. The request log of the server writes `[FILTERED]` in place of the token.
- **Buffering.** A proxy that buffers a request or a response whole (nginx by default) holds each part, or the
  whole download, in its own memory or disk.

Files larger than 1024 MB are not supported.
