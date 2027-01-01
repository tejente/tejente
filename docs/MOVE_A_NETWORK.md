# Move a network to another Tejente

[En español](MOVE_A_NETWORK.es.md)

One whole network (its knowledge, documents, works, workflows, forms, members and settings) can leave an instance
as one file and come into another. It is for moving to your own server, or to hand a client their network.

**It is not a backup.** It takes one network, not the instance: accounts, keys and secrets stay behind. Keep
[backing up the instance](INSTALL.md#backups-by-hand).

## Before you start

- You need an **administrator of the network** at the origin, and the **instance account** at the destination.
- `TEJENTE_JOBS_INTERVAL=0` leaves both off: at the origin an export is refused, and at the destination the file
  uploads and then waits without being imported.
- The destination should run the same version of Tejente or a newer one. A file of a newer format is refused
  and says so: update the destination.
- Every release takes the formats written by the releases of the last two years.
- **Do not import during an update**, while a server of the earlier release is still starting: it can take the
  network being imported for a deleted one, and that is only put right by hand in the database.
- The file must come from **somebody you trust**. Its workflows and skills are instructions that agents follow.

## 1. Take the network away

1. At the origin, sign in as an administrator of the network and open **Settings** of the network,
   **Export network** (`/n/<network>/settings/export`).
2. Read what it holds: everything, also what you cannot see, with the e-mails of the members. The other
   administrators are told by mail.
3. Choose whether to give it a password (next section).
4. Press **Export network**. You can leave the page: it is prepared in the background.
5. When it is ready, press **Download**.

Without a password you get a `.zip` that any tool opens: whoever has it can read everything. With one you get a
`.tejente` file that only Tejente opens.

With files kept on the server's disk, a ready export and an upload in progress are among them: the
[nightly backup](../tejente/README.md#nightly-backups-in-another-place) includes them, so it grows and keeps the
application stopped for longer. Remove an export when you are done with it.

The export stays on the server for **7 days**. What is purged or retired afterwards is still inside it: when you
have what you need, press **Remove it**.

### The password

- It is optional, of 12 to 256 characters. A long phrase of your own is better than a short code.
- **Nobody can recover it**, not even whoever runs the server. Without it the file is useless: export again.
- Send it by another way than the file.
- An export made without a password keeps having none. To protect one, make another export.

### Check what you downloaded

Of a file without password (`zip` and `unzip` are on macOS and most Linux):

```sh
unzip -tq example.zip
```

It answers `No errors detected in compressed data of example.zip.` A protected file is not a zip; it starts with
the letters `TJNP`:

```sh
head -c 4 example.tejente
```

If you copy the file between machines, this number has to be the same on both:

```sh
shasum -a 256 example.tejente
```

## 2. Bring it to the other instance

### Room and limits

- The largest file taken is `TEJENTE_IMPORT_MAX_MB`, 5120 MB unless you change it
  ([ENVIRONMENT.md](ENVIRONMENT.md#jobs-and-limits)).
- While it imports, the server holds the upload, an opened copy and the files of the new network. With files kept
  on the server's disk, have **three times the size of the file** free. The opened copy is made in the folder of
  work, `/tmp` of the application: in an installation with Docker Compose that is inside the `app` container. From
  the folder of `docker-compose.yml` (`/opt/tejente` with the install script):

  ```sh
  sudo docker compose exec app df -h /tmp /data/vault
  ```

  Running Tejente with no container, `df -h /tmp`.
- A reverse proxy in front of Tejente has to take request bodies of **at least 8 MiB**, the size of each part.
  Caddy does; nginx takes 1 MiB unless you set `client_max_body_size`
  ([INSTALL.md](INSTALL.md#3-docker-compose-behind-your-own-proxy)).
- The rows of administration of a network (members, roles, their histories and the admin log) are imported up to
  200,000 rows and 128 MiB. An export has no such limit: a network beyond it exports and cannot be imported.

### Import

1. Sign in with the instance account and open **Networks of the instance**, **Import network**
   (`/admin/networks/import`).
2. Choose the file. If it has a password, the page asks for it at once.
3. Write the e-mail of whoever will administer the network there. It cannot be an account that runs the
   instance. A file with a password can only be opened and imported by the account that began its upload: from
   another one, upload it again.
4. Press **Import** and **keep the page open** while it uploads. A lost connection is retried; if you press
   **Stop the upload**, pressing **Import** again goes on from where it was.
5. A wrong password is said after the first part is sent, and you can try again without sending the file again.
   After **10 wrong passwords** the file is removed from the server. An upload left unfinished is removed a day
   after its last part.
6. Once the file has arrived, the import goes on by itself. The page shows where it is. When the address of the
   network is already used here, send the file again and write another one in the field that appears.
7. The invitation goes to the administrator by mail; where there is no mail, its link is shown once.

Nobody can use the network until all of it is there. If anything fails, nothing is left: not a row, not a file.
A damaged, cut or changed file is refused. For a file with a password, a wrong password and a damaged beginning
of the file cannot always be told apart.

## 3. Set again what does not travel

The new administrator accepts the invitation and then:

- **Members.** They are listed as waiting, with their e-mail and roles, and have no access. Open the members of
  the network and press **Invite all**, or invite one by one. Read the warning before inviting who would
  administer. An address can be corrected, or a person discarded. Names called `system`, `system:…` or
  `instance-admin` make the whole file be refused: rename them at the origin before exporting.
- **External systems.** Their addresses travel, readable in the file; their signing secrets do not. Open
  **Settings**, **External systems**, make the new secret of each one, give it to your system and confirm with
  the PIN and the test. Nothing is sent to them before. The PIN goes by mail: where neither the destination nor
  the network sends mail, the secret cannot be made nor the system confirmed. The mail settings of a network do
  not travel, so set up the mail first (**Settings**, **E-mail**).
- **API keys of agents** and their connections (Claude, ChatGPT): make new ones.
- **Webhooks** that agents subscribed.
- **Open links of forms**: make new ones. What was already submitted is there.
- **AI key, model settings, mail and limits** of the network.
- **Pending imports of documents** arrive as failed: ingest those documents again. Works held by an agent or a
  system are free.
- A network that was **suspended** arrives **active**: suspend it again if you need to.

Accounts, sessions and one-time secrets do not travel either. Search works by words at once and by meaning when
the indexes have been built again, which the page says.

## If you go back to an earlier release

Updating only adds to the database, so the earlier release starts. If it has no import:

- Wait for imports to end, or cancel them, before going back.
- A network already imported keeps working. Members who wait cannot be invited until you update again.
- Exports already made stay stored until you update again, which removes the expired ones, or delete their
  network.
