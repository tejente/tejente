#!/usr/bin/env bash
# The recovery of an installation (INS13-INS17) and its nightly backups (INS18-INS22), for real: on a clean server
# it installs with install.sh, writes a network with a claim, a document in custody and a work, and through the
# `tejente` command: schedules the nightly backups and makes one, encrypted, to two destinations in SeaweedFS;
# fails a backup for lack of disk during an update, updates, rolls back, fails nightly
# runs, backs up, destroys the installation and restores it on a new one, also from the backup of the timer.
#
#   deploy/recovery_e2e.sh
#
# In GitHub Actions the server runs systemd and the timer makes the backup. Anywhere else there is no systemd (see
# e2e_server.sh): a stand-in of systemctl lets `backup-schedule set` write the schedule, the test calls
# `backup-run` itself, and THE TIMER IS NOT TESTED.
#
# E2E_IMAGE=<reference already present> tests that image instead of building one; it is not removed. The two
# releases it moves between are the same image under two tags. It isolates itself as install_e2e.sh does (see
# e2e_server.sh). No model is called: the embeddings are computed by a stand-in set inside the running
# application, and openrouter.ai resolves to nothing there. Needs Docker, curl and python3, and access to
# github.com, from where the server and this machine take rclone and age.
set -euo pipefail

DEPLOY_DIR="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source-path=SCRIPTDIR source=e2e_server.sh
. "$DEPLOY_DIR/e2e_server.sh"
# the real timer only on the disposable runner of CI, never on a person's computer
SERVER_SYSTEMD=""
[ "${GITHUB_ACTIONS:-}" != true ] || SERVER_SYSTEMD=yes
[ -n "$SERVER_SYSTEMD" ] || echo "NOTE: not in GitHub Actions: a server without systemd; the timer is NOT tested"
e2e_start tejente-recovery

step "Two releases"
# as released, but for one line: whatever the test does, the application cannot reach a model
for version in v0.1.0 v0.2.0; do
  release="$WORK/releases/$version"
  "$DEPLOY_DIR/release_assets.sh" "$version" "$release"
  sed -i '0,/^    restart: unless-stopped$/s//    restart: unless-stopped\n    extra_hosts: ["openrouter.ai:127.0.0.1"]/' \
    "$release/docker-compose.yml"
  grep -q 'openrouter.ai:127.0.0.1' "$release/docker-compose.yml" || fail "the model provider was not blocked"
  # the same names as the release, those of tejente-fleet included: `tejente update` has to read such a file
  (cd "$release" && awk '{ print $2 }' SHA256SUMS | xargs sha256sum >SHA256SUMS.new && mv SHA256SUMS.new SHA256SUMS)
  grep -q "  tejente-fleet-$version.tar.gz\$" "$release/SHA256SUMS" || fail "SHA256SUMS does not list tejente-fleet"
  publish "$IMAGE" "tejente:$version"
done
clean_server --volume "$WORK/releases:/releases:ro"

ADMIN=recovery-admin@example.com
PASSWORD="recovery-$(head -c 8 /dev/urandom | od -An -tx1 | tr -d ' \n')"
install_clean() {
  docker exec -e TEJENTE_PUBLIC_URL=http://localhost -e TEJENTE_ADMIN_EMAIL="$ADMIN" \
    -e TEJENTE_ADMIN_PASSWORD="$PASSWORD" -e OPENROUTER_API_KEY=sk-or-recovery-dummy \
    -e TEJENTE_IMAGE=registry:5000/tejente "$RUN-server" \
    sh /releases/v0.1.0/install.sh --unattended --from /releases/v0.1.0 >"$WORK/install.log" 2>&1 ||
    { cat "$WORK/install.log"; fail "the installation failed"; }
  healthy
}

step "An installation of v0.1.0"
install_clean

# runs Elixir in the running application
rpc() { server docker compose -p tejente-prod exec -T app /app/bin/tejente rpc "$1"; }

# a container that was recreated asks the real provider again (and cannot reach it): set it after each one
stub_models() {
  local answer
  answer="$(rpc '
    module = Tejente.Knowledge.Shared.Infrastructure.OpenRouter
    post = fn _url, _headers, body ->
      case JSON.decode!(body) do
        %{"input" => texts} ->
          data =
            for {text, index} <- Enum.with_index(texts) do
              words = text |> String.downcase() |> String.split(~r/[^a-z0-9]+/, trim: true)
              counts = Enum.frequencies_by(words, &:erlang.phash2(&1, 1024))
              %{"index" => index, "embedding" => for(n <- 0..1023, do: Map.get(counts, n, 0) + 0.001)}
            end

          {:ok, 200, JSON.encode!(%{"data" => data})}

        _ ->
          {:ok, 400, "{}"}
      end
    end
    Application.put_env(:tejente_knowledge, module, Keyword.put(module.config(), :post, post))
    IO.puts("STUBBED")')"
  [[ "$answer" == *STUBBED* ]] || fail "the stand-in for the models was not set: $answer"
}

step "A network, a member and a key"
stub_models
answer="$(rpc '
  alias Tejente.Shared.Actor
  user = Ecto.UUID.generate()
  {:ok, _} =
    Tejente.Networks.Networks.Application.CreateNetwork.run(%{actor: Actor.system(), id: "recovery", name: "Recovery",
      settings: %{areas: [%{"id" => "projects", "owner" => "role:partner", "policy" => %{"level" => "open"}}]}})
  registered =
    Tejente.Accounts.Users.Application.RegisterUser.run(%{id: user, email: "owner@example.com",
      password: "not-used-by-this-test"})
  false = match?({:error, _}, registered)
  :ok =
    Tejente.Networks.Memberships.Application.AddMember.run(%{actor: Actor.system(), network: "recovery",
      user_id: user, actor_id: "owner", kind: :person, roles: ["role:partner"], admin: true})
  {:ok, %{token: token}} =
    Tejente.Accounts.ApiKeys.Application.CreateApiKey.run(%{actor: Actor.user(user, []), id: Ecto.UUID.generate(),
      name: "recovery", network: "recovery", full: true, admin_of: "recovery"})
  IO.puts("TOKEN=" <> token)')"
TOKEN="$(sed -n 's/^TOKEN=//p' <<<"$answer")"
[[ "$TOKEN" == ak_* ]] || fail "no API key: $answer"
ok "network recovery with its member"

uuid() { python3 -I -c 'import uuid; print(uuid.uuid4())'; }
# call <tool> <arguments in JSON>: prints the answer of the tool in JSON, or fails
call() {
  python3 -I -c 'import json,sys
meta = {"io.modelcontextprotocol/protocolVersion": "2026-07-28", "io.modelcontextprotocol/clientCapabilities": {}}
print(json.dumps({"jsonrpc": "2.0", "id": 1, "method": "tools/call",
  "params": {"name": sys.argv[1], "arguments": json.loads(sys.argv[2]), "_meta": meta}}))' "$1" "$2" |
    docker exec -i "$RUN-server" curl -sS --max-time 60 http://localhost/n/recovery/mcp \
      -H "authorization: Bearer $TOKEN" -H 'content-type: application/json' \
      -H 'accept: application/json, text/event-stream' -H 'mcp-protocol-version: 2026-07-28' \
      -H 'mcp-method: tools/call' -H "mcp-name: $1" --data-binary @- |
    python3 -I -c 'import json,sys
raw = sys.stdin.read()
events = [line[5:] for line in raw.splitlines() if line.startswith("data:")]
message = json.loads(events[-1] if events else raw)
result = message.get("result") or {}
if "error" in message or result.get("isError"):
    sys.exit("the tool refused: " + raw)
print(json.dumps(result.get("structuredContent") or json.loads(result["content"][0]["text"])))'
}
# field <JSON> <python expression over `d`>
field() { python3 -I -c 'import json,sys; d = json.loads(sys.argv[1]); print(eval(sys.argv[2]))' "$1" "$2"; }

step "A claim, a document in custody and a work"
CLAIM="The north pumping station is serviced every ninety days."
call propose "{\"requestId\":\"$(uuid)\",\"type\":\"new\",\"area\":\"projects\",\"text\":\"$CLAIM\",
  \"source\":{\"location\":\"drive://maintenance.md\"}}" >"$WORK/propose.json"
CONTENT="Maintenance manual of the north station, $(head -c 16 /dev/urandom | od -An -tx1 | tr -d ' \n')"
HASH="$(printf '%s' "$CONTENT" | sha256sum | awk '{ print $1 }')"
deposited="$(call custody "{\"action\":\"deposit\",\"requestId\":\"$(uuid)\",\"area\":\"projects\",
  \"name\":\"manual.txt\",\"text\":\"$CONTENT\"}")"
DOCUMENT="$(field "$deposited" 'd["documentId"]')"
created="$(call work "{\"action\":\"create\",\"requestId\":\"$(uuid)\",\"area\":\"projects\",
  \"title\":\"Check the north station\"}")"
WORK_ID="$(field "$created" 'd["workId"]')"
call work "{\"action\":\"update\",\"requestId\":\"$(uuid)\",\"id\":\"$WORK_ID\",\"state\":\"in_progress\"}" >"$WORK/start.json"
call work "{\"action\":\"update\",\"requestId\":\"$(uuid)\",\"id\":\"$WORK_ID\",\"state\":\"blocked\",
  \"reason\":\"waiting for the spare valve\"}" >"$WORK/update.json"
ok "claim, document $DOCUMENT and work $WORK_ID"

# everything that must survive, asked through the application: search, the bytes of the document and the history
verify() {
  local found document work
  healthy
  stub_models
  found="$(call search '{"question":"How often is the north pumping station serviced?"}')"
  [[ "$found" == *"$CLAIM"* && "$found" != *'"outcome": "none"'* ]] || fail "$1: search does not answer: $found"
  document="$(call custody "{\"action\":\"get\",\"documentId\":\"$DOCUMENT\"}")"
  # the content, decrypted from the vault, and the hash the record holds
  [ "$(field "$document" 'd["text"]' | head -c -1 | sha256sum | awk '{ print $1 }')" = "$HASH" ] &&
    [ "$(field "$document" 'd["sha256"]')" = "sha256:$HASH" ] || fail "$1: the document does not have its hash: $document"
  work="$(call work "{\"action\":\"get\",\"id\":\"$WORK_ID\"}")"
  [[ "$work" == *"waiting for the spare valve"* ]] || fail "$1: the work lost its history: $work"
  if [ -z "${HISTORY:-}" ]; then HISTORY="$(history_of "$work")"; fi
  [ "$(history_of "$work")" = "$HISTORY" ] || fail "$1: the history of the work changed: $(history_of "$work")"
  ok "$1: search answers, the document has its hash and the work keeps its history"
}
history_of() { field "$1" 'json.dumps(d.get("history") or d["work"]["history"], sort_keys=True)'; }
verify "before anything"

# ── Nightly backups (INS18-INS22) ───────────────────────────────────────────────────────────────
random_word() { head -c 12 /dev/urandom | od -An -tx1 | tr -d ' \n'; }
S3_IMAGE="${SEAWEEDFS_IMAGE:-chrislusf/seaweedfs:4.58}"

step "Two buckets and an address to notify"
# one credential that writes and reads, and one that only writes
READ_ID="reader$(random_word)" READ_SECRET="$(random_word)$(random_word)"
WRITE_ID="writer$(random_word)" WRITE_SECRET="$(random_word)$(random_word)"
NOTICE_TOKEN="$(random_word)"
mkdir "$WORK/s3"
printf '{"identities":[
  {"name":"reader","credentials":[{"accessKey":"%s","secretKey":"%s"}],"actions":["Read:backups","List:backups","Write:backups"]},
  {"name":"writer","credentials":[{"accessKey":"%s","secretKey":"%s"}],"actions":["Write:copies"]}]}\n' \
  "$READ_ID" "$READ_SECRET" "$WRITE_ID" "$WRITE_SECRET" >"$WORK/s3/s3.json"
chmod 755 "$WORK/s3"
chmod 644 "$WORK/s3/s3.json"
SIDECARS+=("$RUN-s3" "$RUN-notice")
docker run --detach --name "$RUN-s3" --network "$RUN" --network-alias s3 --cpus 1 --memory 1g \
  --volume /data --volume "$WORK/s3:/etc/seaweedfs:ro" "$S3_IMAGE" \
  server -s3 -s3.config=/etc/seaweedfs/s3.json -ip.bind=0.0.0.0 -volume.max=100 >/dev/null
# it answers 200 to anything and logs each request
docker run --detach --name "$RUN-notice" --network "$RUN" --network-alias notice --cpus 0.5 --memory 128m \
  caddy:2.10-alpine caddy respond --listen :80 --access-log ok >/dev/null
store_up() {
  local attempt
  for attempt in $(seq 60); do
    docker exec "$RUN-s3" curl -fsS --max-time 2 -o /dev/null http://localhost:8333/healthz 2>/dev/null && break
    [ "$attempt" -lt 60 ] || fail "the store did not start"
    sleep 1
  done
}
store_up
for bucket in backups copies; do
  docker exec "$RUN-s3" sh -c "echo 's3.bucket.create -name $bucket' | weed shell" >/dev/null 2>&1 ||
    fail "the bucket $bucket was not made"
done
notices() { docker logs "$RUN-notice" 2>&1 | grep -oE "\"uri\":\"/${NOTICE_TOKEN}[^\"]*\"" | cut -d'"' -f4; }

# the key pair of the administrator: made on this machine, with the age the command pins, never on the server
mkdir "$WORK/laptop" "$WORK/laptop/download"
case "$(uname -m)" in x86_64) arch=amd64 ;; *) arch=arm64 ;; esac
age_version="$(sed -n 's/^AGE_VERSION=//p' "$DEPLOY_DIR/tejente")"
age_sum="$(sed -n "s/^AGE_${arch^^}_SHA256=//p" "$DEPLOY_DIR/tejente")"
curl --proto '=https' --proto-redir '=https' --tlsv1.2 -fsSL -o "$WORK/laptop/download/age.tar.gz" \
  "https://github.com/FiloSottile/age/releases/download/$age_version/age-$age_version-linux-$arch.tar.gz"
printf '%s  %s\n' "$age_sum" "$WORK/laptop/download/age.tar.gz" | sha256sum --check --quiet ||
  fail "age does not match the checksum of the command"
tar -xzf "$WORK/laptop/download/age.tar.gz" -C "$WORK/laptop"
"$WORK/laptop/age/age-keygen" -o "$WORK/laptop/key.txt" 2>/dev/null
RECIPIENT="$("$WORK/laptop/age/age-keygen" -y "$WORK/laptop/key.txt")"

# settings <HH:MM> <secret of the first destination>
settings() {
  printf '%s\n' "BACKUP_AT=$1" "BACKUP_AGE_RECIPIENT=$RECIPIENT" "BACKUP_NOTIFY_URL=http://notice/$NOTICE_TOKEN" \
    "BACKUP_1_ENDPOINT=http://s3:8333" "BACKUP_1_BUCKET=backups" "BACKUP_1_PREFIX=acme" \
    "BACKUP_1_ACCESS_KEY_ID=$READ_ID" "BACKUP_1_SECRET_ACCESS_KEY=$2" \
    "BACKUP_2_ENDPOINT=http://s3:8333" "BACKUP_2_BUCKET=copies" \
    "BACKUP_2_ACCESS_KEY_ID=$WRITE_ID" "BACKUP_2_SECRET_ACCESS_KEY=$WRITE_SECRET"
}
# without systemd the command refuses to schedule, as it must. For `backup-schedule set` alone, and only in this
# server, a systemctl that does nothing and a directory that stands for /run/systemd/system
SCHEDULE_ENV=()
if [ -z "$SERVER_SYSTEMD" ]; then
  if settings 03:00 "$READ_SECRET" | docker exec -i "$RUN-server" tejente backup-schedule set --stdin \
    >"$WORK/no_systemd.log" 2>&1; then fail "it scheduled on a server without systemd"; fi
  grep -q 'does not run systemd' "$WORK/no_systemd.log" || { cat "$WORK/no_systemd.log"; fail "another reason"; }
  server test ! -e /opt/tejente/backup.conf || fail "settings were written without systemd"
  ok "without systemd backup-schedule set refuses and writes nothing"
  server sh -c 'mkdir -p /root/stand-in/runtime && printf "#!/bin/sh\necho \"\$*\" >>/root/stand-in/calls\n" \
    >/root/stand-in/systemctl && chmod +x /root/stand-in/systemctl'
  SCHEDULE_ENV=(-e TEJENTE_SYSTEMD_RUNTIME=/root/stand-in/runtime
    -e PATH=/root/stand-in:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin)
fi
schedule() {
  settings "$1" "$2" |
    docker exec -i "${SCHEDULE_ENV[@]}" "$RUN-server" tejente backup-schedule set --stdin
}
# one run of the night: by the service that the timer starts, or, without systemd, the command it would run
run_night() {
  if [ -n "$SERVER_SYSTEMD" ]; then
    server systemctl start tejente-backup.service
  else
    server tejente backup-run >>"$WORK/journal.log" 2>&1
  fi
}
night_log() {
  if [ -n "$SERVER_SYSTEMD" ]; then
    server journalctl --no-pager -u tejente-backup -n 15
  else
    tail -n 15 "$WORK/journal.log"
  fi
}
timer_kept() {
  if [ -n "$SERVER_SYSTEMD" ]; then
    server systemctl is-enabled tejente-backup.timer >/dev/null || fail "the timer is not enabled"
    server systemctl is-active tejente-backup.timer >/dev/null || fail "the timer is not active"
  fi
  server sh -c 'cat /etc/systemd/system/tejente-backup.timer /etc/systemd/system/tejente-backup.service'
}
status_of() { server sed -n "s/^$1=//p" /opt/tejente/backup.status; }
nightly_files() { server find /opt/tejente/backups/nightly -maxdepth 1 -type f -name 'tejente-backup-*.tar' | wc -l; }

step "A backup of the night"
# what the command asks of a server to unpack rclone
server sh -c 'command -v unzip >/dev/null || apt-get install -y unzip >/dev/null'
# `set` downloads rclone and age, which may take long: it is given an hour far away, and the hour of the test is
# fixed after, when nothing is left to download
schedule "$(server date -u -d '+12 hours' +%H:%M)" "$READ_SECRET" 2>&1 | tee "$WORK/schedule.log"
SERVER_AT="$(server date -u -d '+2 min' +%H:%M)"
docker exec "${SCHEDULE_ENV[@]}" "$RUN-server" tejente backup-schedule set --at "$SERVER_AT" 2>&1 |
  tee -a "$WORK/schedule.log"
if [ -n "$SERVER_SYSTEMD" ]; then
server systemctl is-enabled tejente-backup.timer >/dev/null || fail "the timer is not enabled"
server systemctl list-timers --no-pager tejente-backup.timer
server test ! -e /opt/tejente/backup.status || fail "a run before the timer"
for attempt in $(seq 300); do
  server test -e /opt/tejente/backup.status &&
    [ "$(server systemctl is-active tejente-backup.service || true)" != activating ] && break
  [ "$attempt" -lt 300 ] || fail "the timer made no backup"
  sleep 1
done
# who started it: the timer, and the service it starts; this test has not called `backup-run`
server systemctl show -p LastTriggerUSec tejente-backup.timer | tee "$WORK/trigger.log"
grep -q '^LastTriggerUSec=..*' "$WORK/trigger.log" || fail "the timer did not fire"
server journalctl --no-pager -u tejente-backup | tee "$WORK/journal.log"
grep -qE 'Start(ed|ing)' "$WORK/journal.log" || fail "systemd does not record that it started it"
else
  server grep -qx 'restart tejente-backup.timer' /root/stand-in/calls || fail "the timer was not asked for"
  server grep -qx "OnCalendar=\*-\*-\* $SERVER_AT:00 UTC" /etc/systemd/system/tejente-backup.timer ||
    fail "the timer file has another hour"
  echo "NOTE: THE TIMER IS NOT TESTED HERE: the test calls backup-run, which is what the timer would run"
  run_night || { cat "$WORK/journal.log"; fail "backup-run failed"; }
  cat "$WORK/journal.log"
fi
server cat /opt/tejente/backup.status | tee "$WORK/status.log"
[ "$(status_of result)" = ok ] || fail "the run failed"
[ "$(status_of destination_1_result)" = ok ] || fail "the first destination was not checked"
[ "$(status_of destination_2_result)" = ok-unchecked ] || fail "the write-only destination is not said to be unchecked"
[ "$(notices)" = "/$NOTICE_TOKEN" ] || fail "no notice of success: $(notices)"
healthy
[ "$(nightly_files)" = 1 ] || fail "no file of the night"
ok "made, sent to both destinations and told to the address${SERVER_SYSTEMD:+, by the timer}"

step "The file in the store, and what the server can do with it"
NIGHTLY_FILE="$(status_of file)"
# taken from the store by its own interface, with none of the credentials of the server
docker exec "$RUN-s3" curl -fsS "http://localhost:8888/buckets/backups/acme/$NIGHTLY_FILE" >"$WORK/laptop/nightly.age"
[ "$(wc -c <"$WORK/laptop/nightly.age")" = "$(status_of size)" ] || fail "the store has another size"
[ "$(head -n 1 "$WORK/laptop/nightly.age")" = age-encryption.org/v1 ] || fail "it is not an age file"
if tar -tf "$WORK/laptop/nightly.age" >/dev/null 2>&1; then fail "the file opens as an archive"; fi
docker cp "$WORK/laptop/nightly.age" "$RUN-server:/root/nightly.age" >/dev/null
# a private key of age, anywhere on the server, its volumes and its images
# classic, or post-quantum, which age-keygen makes unless it is told not to
PRIVATE_KEY='AGE-SECRET-KEY-(PQ-)?1[A-Z0-9]{58}'
grep -qE "$PRIVATE_KEY" "$WORK/laptop/key.txt" || fail "the search would not find a key"
found="$(server sh -c "grep -rsaEl '$PRIVATE_KEY' /bin /etc /home /opt /root /run /srv /tmp /usr /var || true")"
[ -z "$found" ] || fail "a private key is on the server: $found"
# shellcheck disable=SC2016  # expanded inside the server
server sh -c '
  age=/opt/tejente/bin/age
  "$age" --version >/dev/null || exit 1
  if "$age" -d /root/nightly.age >/dev/null 2>&1 </dev/null; then exit 1; fi
  if "$age" -d -i /opt/tejente/backup.conf /root/nightly.age >/dev/null 2>&1; then exit 1; fi
  if "$age" -d -i /opt/tejente/.env /root/nightly.age >/dev/null 2>&1; then exit 1; fi' ||
  fail "the server can open the file"
if server tejente restore --yes /root/nightly.age >"$WORK/sealed.log" 2>&1; then fail "restore took the sealed file"; fi
grep -q 'is not a complete archive' "$WORK/sealed.log" || fail "restore refused it for another reason"
ok "no private key on the server, and neither age nor restore opens the file there"
"$WORK/laptop/age/age" -d -i "$WORK/laptop/key.txt" -o "$WORK/laptop/nightly.tar" "$WORK/laptop/nightly.age"
[ "$(tar -tf "$WORK/laptop/nightly.tar" | LC_ALL=C sort | tr '\n' ' ')" = \
  "SHA256SUMS database.dump env manifest vault.tar " ] || fail "with the private key it is not a backup"
ok "with the private key, on another machine, it is a backup"

step "What the containers and the journal see of backup.conf"
containers="$(server docker ps -q)"
[ "$(wc -l <<<"$containers")" = 3 ] || fail "not the three containers"
: >"$WORK/container_env"
for container in $containers; do
  server docker inspect --format '{{range .Config.Env}}{{println .}}{{end}}' "$container" >>"$WORK/container_env"
done
server docker compose -p tejente-prod exec -T app env >>"$WORK/container_env"
grep -q '^SECRET_KEY_BASE=' "$WORK/container_env" || fail "the environment of the application was not read"
if [ -n "$SERVER_SYSTEMD" ]; then
  server journalctl --no-pager >"$WORK/journal_all"
else
  cp "$WORK/journal.log" "$WORK/journal_all"
fi
[ "$(server stat -c %a /opt/tejente/backup.conf)" = 600 ] || fail "backup.conf can be read by others"
for word in BACKUP_ "$READ_ID" "$READ_SECRET" "$WRITE_ID" "$WRITE_SECRET" "$NOTICE_TOKEN"; do
  if grep -qF -- "$word" "$WORK/container_env"; then fail "a container sees a setting of backup.conf"; fi
done
for secret in "$READ_ID" "$READ_SECRET" "$WRITE_ID" "$WRITE_SECRET" "$NOTICE_TOKEN"; do
  if grep -qF -- "$secret" "$WORK/journal_all" "$WORK/status.log" "$WORK/schedule.log"; then
    fail "a secret is in the journal, the output or backup.status"
  fi
done
ok "no variable of backup.conf in a container, no secret in the journal, the output or backup.status"

app_image() {
  # shellcheck disable=SC2016  # expanded inside the server
  server sh -c 'docker inspect --format "{{.Config.Image}}" \
    $(docker ps -q --filter label=com.docker.compose.project=tejente-prod --filter label=com.docker.compose.service=app)'
}
runs() {
  [ "$(app_image)" = "registry:5000/tejente:$1" ] || fail "the application runs $(app_image), not $1"
  ok "the application runs $1"
}

step "An update whose backup does not fit leaves the previous version running"
server mkdir -p -m 700 /opt/tejente/backups
server mount -t tmpfs -o size=8k tmpfs /opt/tejente/backups
if server tejente update --from /releases/v0.2.0 >"$WORK/failed_update.log" 2>&1; then
  fail "the update went on without a backup"
fi
cat "$WORK/failed_update.log"
grep -q "the backup was not made" "$WORK/failed_update.log" || fail "it did not fail for the backup"
[ -z "$(server ls -A /opt/tejente/backups)" ] || fail "a partial file was left"
server umount /opt/tejente/backups
runs v0.1.0
server grep -q 'TEJENTE_TAG:-v0.1.0' /opt/tejente/docker-compose.yml || fail "the files changed"
verify "after the failed update"

step "Update to v0.2.0"
conf_before="$(server sha256sum /opt/tejente/backup.conf)"
units_before="$(timer_kept)"
server tejente update --from /releases/v0.2.0 2>&1 | tee "$WORK/update.log"
runs v0.2.0
[ "$(server find /opt/tejente/backups -maxdepth 1 -name 'tejente-backup-*.tar' -perm 600 | wc -l)" = 1 ] ||
  fail "the update made no private backup"
verify "after the update"

step "The update kept the schedule"
[ "$(server sha256sum /opt/tejente/backup.conf)" = "$conf_before" ] || fail "backup.conf changed"
[ "$(timer_kept)" = "$units_before" ] || fail "the timer or the service changed"
server tejente backup-schedule show | tee "$WORK/show.log"
{ grep -qx "BACKUP_AT=$SERVER_AT" "$WORK/show.log" && grep -qx 'BACKUP_2_BUCKET=copies' "$WORK/show.log"; } ||
  fail "the configuration changed"
server tejente status | tee "$WORK/tejente_status.log"
grep -q "Nightly backups: every day at $SERVER_AT UTC" "$WORK/tejente_status.log" || fail "status says nothing of them"
ok "backup.conf, the timer and the service as before"

step "Rollback"
server tejente rollback 2>&1 | tee "$WORK/rollback.log"
runs v0.1.0
verify "after the rollback"
if server tejente rollback >"$WORK/again.log" 2>&1; then fail "a second rollback went through"; fi
grep -q "tejente restore" "$WORK/again.log" || fail "it does not say that a restore is needed"

step "Nightly runs that fail leave the application running"
# manual and of the update, which the nightly runs must not touch
beside="$(server find /opt/tejente/backups -maxdepth 1 -type f | LC_ALL=C sort)"
[ -n "$beside" ] || fail "there is no backup beside the nightly ones"
failures_told() { notices | grep -c '/fail$' || true; }
# failed_night <name>: the service fails, and everything is as it should
failed_night() {
  local before
  before="$(failures_told)"
  if run_night; then fail "$1: the run succeeded"; fi
  night_log
  [ "$(status_of result)" = failed ] || fail "$1: backup.status does not say it failed"
  [ "$(failures_told)" = "$((before + 1))" ] || fail "$1: no notice of failure"
  [ -z "$(server find /opt/tejente/backups /opt/tejente/bin -name '.*')" ] || fail "$1: something half made is left"
  healthy
  ok "$1: failed, told, the application runs, nothing half made"
}
docker stop "$RUN-s3" >/dev/null
failed_night "the store down"
docker start "$RUN-s3" >/dev/null
store_up

schedule "$SERVER_AT" "wrong$(random_word)" >"$WORK/wrong.log" 2>&1
failed_night "a wrong credential"
[ "$(status_of destination_1_result):$(status_of destination_2_result)" = failed:ok-unchecked ] ||
  fail "the other destination did not get its file: $(status_of destination_1_result)"
docker exec "$RUN-s3" curl -fsS -o /dev/null "http://localhost:8888/buckets/copies/$(status_of file)" ||
  fail "the second destination has no file"
ok "with one destination refused, the other has its file and the run is failed"
schedule "$SERVER_AT" "$READ_SECRET" >"$WORK/again_schedule.log" 2>&1

files="$(nightly_files)"
server mount -t tmpfs -o size=8k tmpfs /opt/tejente/backups/nightly
failed_night "no room"
[ -z "$(server ls -A /opt/tejente/backups/nightly)" ] || fail "a partial file was left"
server umount /opt/tejente/backups/nightly
[ "$(nightly_files)" = "$files" ] || fail "the nightly files changed"

run_night || fail "the good run failed"
[ "$(status_of result)" = ok ] || fail "the good run is not said to be good"
[ "$(nightly_files)" = 3 ] || fail "not 3 nightly files: $(nightly_files)"
[ "$(server find /opt/tejente/backups -maxdepth 1 -type f | LC_ALL=C sort)" = "$beside" ] ||
  fail "a backup beside the nightly ones changed"
ok "a fourth file leaves 3, and those made by hand and by update are intact"

step "Back up, and destroy the installation"
server tejente backup /root/saved 2>&1 | tee "$WORK/backup.log"
BACKUP="$(server find /root/saved -name 'tejente-backup-*.tar')"
[ "$(server stat -c %a "$BACKUP")" = 600 ] || fail "the backup can be read by others"
healthy
server cp /opt/tejente/.env /root/env.before
# the volumes of the installation go, inside the server: nothing of this machine is involved
server docker compose -p tejente-prod down --volumes >/dev/null 2>&1
server rm -rf /opt/tejente /usr/local/bin/tejente
[ -z "$(server docker volume ls -q --filter name=tejente-prod_)" ] || fail "the volumes are still there"
ok "no installation, no data; the backup is at $BACKUP"

step "Restore on a clean installation"
install_clean
if server cmp -s /root/env.before /opt/tejente/.env; then fail "the clean installation has the same secrets"; fi
if server tejente restore "$BACKUP" >"$WORK/refused.log" 2>&1; then fail "restore replaced data without asking"; fi
grep -q -- "--yes" "$WORK/refused.log" || { cat "$WORK/refused.log"; fail "it does not name the flag"; }
ok "without a terminal nor --yes it refuses"
server tejente restore --yes "$BACKUP" 2>&1 | tee "$WORK/restore.log"
server cmp -s /root/env.before /opt/tejente/.env || fail ".env is not that of the backup"
verify "after the restore"
# the role the application runs its statements as: granted to the login role (a superuser would pass any question
# about privileges, so the membership is read from the catalogue), and under it, with row level security, the
# document of the network is read and no other network sees it
sql() { server docker compose -p tejente-prod exec -T db psql -U postgres -d tejente -v ON_ERROR_STOP=1 -qtAc "$1"; }
member="$(sql "select count(*) from pg_auth_members m join pg_roles r on r.oid = m.roleid
  join pg_roles u on u.oid = m.member where r.rolname = 'tejente_app' and u.rolname = 'postgres'")"
[ "$member" -ge 1 ] || fail "postgres is not a member of tejente_app"
seen="$(sql "begin; set local role tejente_app;
  select current_user;
  select set_config('app.network_id', 'recovery', true); select count(*) from knowledge.documents;
  select set_config('app.network_id', 'another', true); select count(*) from knowledge.documents;
  commit" | tr '\n' ' ')"
[ "$seen" = "tejente_app recovery 1 another 0 " ] || fail "tejente_app does not read as before under RLS: $seen"
ok "tejente_app is granted, reads the document of its network and none of another"
call propose "{\"requestId\":\"$(uuid)\",\"type\":\"new\",\"area\":\"projects\",
  \"text\":\"The south gate opens at seven.\",\"source\":{\"location\":\"drive://gate.md\"}}" >"$WORK/after.json"
ok "and the restored installation takes new knowledge"

step "The backup of the night restores on a clean server"
server docker compose -p tejente-prod down --volumes >/dev/null 2>&1
server rm -rf /opt/tejente /usr/local/bin/tejente
[ -z "$(server docker volume ls -q --filter name=tejente-prod_)" ] || fail "the volumes are still there"
install_clean
server test ! -e /opt/tejente/backup.conf || fail "the clean installation has settings of backups"
docker cp "$WORK/laptop/nightly.tar" "$RUN-server:/root/nightly.tar" >/dev/null
server tejente restore --yes /root/nightly.tar 2>&1 | tee "$WORK/restore_nightly.log"
server cmp -s /root/env.before /opt/tejente/.env || fail ".env is not that of the backup"
verify "after restoring the backup of the night"

step "No command printed a secret"
# shellcheck disable=SC2016
secrets="$(server sh -c 'for n in POSTGRES_PASSWORD SECRET_KEY_BASE TEJENTE_VAULT_KEY; do
  sed -n "s/^$n='\''\(.*\)'\''\$/\1/p" /opt/tejente/.env; done')"
[ "$(grep -c . <<<"$secrets")" = 3 ] || fail "could not read the secrets"
while IFS= read -r secret; do
  if grep -qF -- "$secret" "$WORK"/*.log; then fail "a secret is in the output of a command"; fi
done <<<"$secrets"
ok "neither backup, restore, update nor rollback"

[ -n "$SERVER_SYSTEMD" ] || echo "NOTE: THE TIMER WAS NOT TESTED: a server without systemd, backup-run called by the test"
step "All checks passed"
