#!/usr/bin/env bash
# The recovery of an installation, for real (INS13-INS17): on a clean server it installs with install.sh, writes
# a network with a claim, a document in custody and a work, and through the `tejente` command: fails a backup
# for lack of disk during an update, updates, rolls back, backs up, destroys the installation and restores it on
# a new one.
#
#   deploy/recovery_e2e.sh
#
# E2E_IMAGE=<reference already present> tests that image instead of building one; it is not removed. The two
# releases it moves between are the same image under two tags. It isolates itself as install_e2e.sh does (see
# e2e_server.sh). No model is called: the embeddings are computed by a stand-in set inside the running
# application, and openrouter.ai resolves to nothing there. Needs Docker, curl and python3.
set -euo pipefail

DEPLOY_DIR="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source-path=SCRIPTDIR source=e2e_server.sh
. "$DEPLOY_DIR/e2e_server.sh"
e2e_start tejente-recovery

step "Two releases"
# as released, but for one line: whatever the test does, the application cannot reach a model
for version in v0.1.0 v0.2.0; do
  release="$WORK/releases/$version"
  "$DEPLOY_DIR/release_assets.sh" "$version" "$release"
  sed -i '0,/^    restart: unless-stopped$/s//    restart: unless-stopped\n    extra_hosts: ["openrouter.ai:127.0.0.1"]/' \
    "$release/docker-compose.yml"
  grep -q 'openrouter.ai:127.0.0.1' "$release/docker-compose.yml" || fail "the model provider was not blocked"
  (cd "$release" && sha256sum Caddyfile docker-compose.yml env.example install.sh tejente >SHA256SUMS)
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
server tejente update --from /releases/v0.2.0 2>&1 | tee "$WORK/update.log"
runs v0.2.0
[ "$(server find /opt/tejente/backups -name 'tejente-backup-*.tar' -perm 600 | wc -l)" = 1 ] ||
  fail "the update made no private backup"
verify "after the update"

step "Rollback"
server tejente rollback 2>&1 | tee "$WORK/rollback.log"
runs v0.1.0
verify "after the rollback"
if server tejente rollback >"$WORK/again.log" 2>&1; then fail "a second rollback went through"; fi
grep -q "tejente restore" "$WORK/again.log" || fail "it does not say that a restore is needed"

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

step "No command printed a secret"
# shellcheck disable=SC2016
secrets="$(server sh -c 'for n in POSTGRES_PASSWORD SECRET_KEY_BASE TEJENTE_VAULT_KEY; do
  sed -n "s/^$n='\''\(.*\)'\''\$/\1/p" /opt/tejente/.env; done')"
[ "$(grep -c . <<<"$secrets")" = 3 ] || fail "could not read the secrets"
while IFS= read -r secret; do
  if grep -qF -- "$secret" "$WORK"/*.log; then fail "a secret is in the output of a command"; fi
done <<<"$secrets"
ok "neither backup, restore, update nor rollback"

step "All checks passed"
