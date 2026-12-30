#!/usr/bin/env bash
# `tejente-fleet` for real (INS23-INS29): from a clean server with SSH, one command leaves Tejente installed, with
# a first backup in a store. The server is the one of e2e_server.sh with sshd added, the store is SeaweedFS and
# the fleet folder is shared through a bare Git repository of this computer.
#
#   deploy/fleet/fleet_e2e.sh
#
# In GitHub Actions the server runs systemd. Anywhere else there is no systemd (see e2e_server.sh): `create`
# stops at the backups saying so, a stand-in of systemctl is then put in the server, only there, `create` goes on,
# and THE TIMER IS NOT TESTED.
#
# The computer of the test has its own HOME, XDG directories, git configuration, SSH key and known hosts, all
# made for the run; no SSH agent reaches it, and the only server it connects to is the container of the run, on
# 127.0.0.1. The domain is `localhost`: DNS and certificates are not tested. No model is called.
#
# E2E_IMAGE=<reference already present> tests that image instead of building one; it is not removed. Needs Docker,
# curl, git, jq and ssh, and access to github.com, from where the server and this computer take rclone and age.
# shellcheck disable=SC2016  # code of the server and of jq
set -euo pipefail

FLEET_DIR="$(cd "$(dirname "$0")" && pwd)"
DEPLOY_DIR="$(dirname "$FLEET_DIR")"
# shellcheck source-path=SCRIPTDIR source=../e2e_server.sh
. "$DEPLOY_DIR/e2e_server.sh"
# the real timer only on the disposable runner of CI, never on a person's computer
SERVER_SYSTEMD=""
[ "${GITHUB_ACTIONS:-}" != true ] || SERVER_SYSTEMD=yes
[ -n "$SERVER_SYSTEMD" ] || echo "NOTE: not in GitHub Actions: a server without systemd; the timer is NOT tested"
E2E_SERVER_LIMITS="${E2E_SERVER_LIMITS:---cpus 3 --memory 6g}"
e2e_start tejente-fleet
# neither here nor in tejente-fleet is the git configuration of this machine read
PC="$WORK/computer"
mkdir -p "$PC/home"
printf '[user]\n\tname = Fleet Test\n\temail = fleet@example.invalid\n[init]\n\tdefaultBranch = main\n' \
  >"$PC/home/.gitconfig"
export GIT_CONFIG_SYSTEM=/dev/null GIT_CONFIG_GLOBAL="$PC/home/.gitconfig"
random_word() { head -c 12 /dev/urandom | od -An -tx1 | tr -d ' \n'; }

step "The files of a release, and a store"
release="$WORK/release"
"$DEPLOY_DIR/release_assets.sh" v0.1.0 "$release"
# as released, but for two lines: the image of this run, and no way to a model
sed -i 's#^TEJENTE_IMAGE=.*#TEJENTE_IMAGE=registry:5000/tejente#' "$release/env.example"
sed -i '0,/^    restart: unless-stopped$/s//    restart: unless-stopped\n    extra_hosts: ["openrouter.ai:127.0.0.1"]/' \
  "$release/docker-compose.yml"
grep -q '^TEJENTE_IMAGE=registry:5000/tejente$' "$release/env.example" || fail "the image was not set"
grep -q 'openrouter.ai:127.0.0.1' "$release/docker-compose.yml" || fail "the model provider was not blocked"
(cd "$release" && sha256sum Caddyfile docker-compose.yml env.example install.sh tejente >SHA256SUMS)
publish "$IMAGE" tejente:v0.1.0
clean_server --publish 127.0.0.1::22

# one credential that writes and reads, and the one the server gets, which only writes
READ_ID="reader$(random_word)" READ_SECRET="$(random_word)$(random_word)"
WRITE_ID="writer$(random_word)" WRITE_SECRET="$(random_word)$(random_word)"
mkdir "$WORK/s3"
printf '{"identities":[
  {"name":"reader","credentials":[{"accessKey":"%s","secretKey":"%s"}],"actions":["Read:backups","List:backups","Write:backups"]},
  {"name":"writer","credentials":[{"accessKey":"%s","secretKey":"%s"}],"actions":["Write:backups"]}]}\n' \
  "$READ_ID" "$READ_SECRET" "$WRITE_ID" "$WRITE_SECRET" >"$WORK/s3/s3.json"
chmod 755 "$WORK/s3"
chmod 644 "$WORK/s3/s3.json"
SIDECARS+=("$RUN-s3")
docker run --detach --name "$RUN-s3" --network "$RUN" --network-alias s3 --cpus 1 --memory 1g \
  --volume /data --volume "$WORK/s3:/etc/seaweedfs:ro" "${SEAWEEDFS_IMAGE:-chrislusf/seaweedfs:4.58}" \
  server -s3 -s3.config=/etc/seaweedfs/s3.json -ip.bind=0.0.0.0 -volume.max=100 >/dev/null
for attempt in $(seq 60); do
  docker exec "$RUN-s3" curl -fsS --max-time 2 -o /dev/null http://localhost:8333/healthz 2>/dev/null && break
  [ "$attempt" -lt 60 ] || fail "the store did not start"
  sleep 1
done
docker exec "$RUN-s3" sh -c "echo 's3.bucket.create -name backups' | weed shell" >/dev/null 2>&1 ||
  fail "the bucket was not made"
ok "SeaweedFS with its bucket"

step "SSH on the server, for a user with sudo"
ssh-keygen -q -t ed25519 -N '' -C fleet-e2e -f "$PC/id"
# unzip is what the nightly backups ask of a server
server sh -c 'apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends \
  openssh-server sudo unzip >/dev/null' </dev/null || fail "sshd was not installed"
server sh -c 'useradd -m -s /bin/sh ops && install -d -m 700 -o ops -g ops /home/ops/.ssh && mkdir -p /run/sshd &&
  echo "ops ALL=(ALL) NOPASSWD:ALL" >/etc/sudoers.d/ops && chmod 440 /etc/sudoers.d/ops &&
  echo "PasswordAuthentication no" >/etc/ssh/sshd_config.d/e2e.conf'
docker exec -i "$RUN-server" sh -c 'umask 077; cat >/home/ops/.ssh/authorized_keys &&
  chown ops:ops /home/ops/.ssh/authorized_keys' <"$PC/id.pub"
server /usr/sbin/sshd
PORT="$(docker port "$RUN-server" 22/tcp | head -n 1 | sed 's/.*://')"
ok "sshd on 127.0.0.1:$PORT"

step "A fleet folder, shared by a bare repository"
git init -q --bare "$WORK/fleet.git"
git clone -q "$WORK/fleet.git" "$PC/fleet" 2>/dev/null
# fleet <input> [arguments of tejente-fleet]: sets OUT and STATUS
fleet() {
  local input="$1"
  shift
  STATUS=0
  OUT="$(printf '%s' "$input" | timeout 1800 env -i PATH=/usr/local/bin:/usr/bin:/bin HOME="$PC/home" \
    XDG_CONFIG_HOME="$PC/config" XDG_CACHE_HOME="$PC/cache" GIT_CONFIG_SYSTEM=/dev/null \
    GIT_CONFIG_GLOBAL="$PC/home/.gitconfig" GIT_TERMINAL_PROMPT=0 TEJENTE_FLEET_DIR="$PC/fleet" \
    TEJENTE_FLEET_RELEASE="$release" TEJENTE_FLEET_SSH_IDENTITY="$PC/id" TMPDIR="$WORK" \
    "$FLEET_DIR/tejente-fleet" "$@" 2>&1)" || STATUS=$?
  printf '%s\n' "$OUT" >>"$WORK/outputs.log"
}
lines() { printf '%s\n' "$@"; printf .; }
input="$(lines own server '' "$PC/id.pub" '' backups http://s3:8333 '' fleet "$WRITE_ID" "$WRITE_SECRET" \
  "$READ_ID" "$READ_SECRET" '')"
fleet "${input%.}" init
[ "$STATUS" = 0 ] || { echo "$OUT"; fail "init"; }
ok "account of a server of one's own"

ADMIN=fleet-admin@example.com
KEY="sk-or-fleet-$(random_word)"
env_sum() { server sha256sum /opt/tejente/.env | cut -c1-64; }
step_of() { jq -r .step "$PC/fleet/instances/acme/instance.json"; }
password_shown() { sed -n 's/^  Password       //p' <<<"$OUT" | head -n 1; }
recovery_shown() { sed -n 's/^  Recovery key   //p' <<<"$OUT" | head -n 1; }

step "create, from a clean server, not yet saying that the secrets are stored"
input="$(lines "127.0.0.1:$PORT" ops localhost "$ADMIN" "$KEY" containers seaweedfs y y no)"
fleet "${input%.}" create acme
echo "$OUT" | grep -v -e '^  Password' -e '^  Recovery key'
[ "$STATUS" = 1 ] && [ "$(step_of)" = recovery ] || fail "it did not stop at the showing: $STATUS $(step_of)"
shown_host="$(sed -n 's/^  \(SHA256:[^ ]*\) .*/\1/p' <<<"$OUT")"
real_host="$(server ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub | awk '{ print $2 }')"
[ "$shown_host" = "$real_host" ] || fail "the host key shown is not that of the server: $shown_host"
ok "the host key shown is the one of the server"
healthy
PASSWORD="$(password_shown)"
RECOVERY="$(recovery_shown)"
[ "${#PASSWORD}" = 32 ] && [[ "$RECOVERY" == AGE-SECRET-KEY-* ]] || fail "the password or the recovery key was not shown"
ENV_SUM="$(env_sum)"

step "Run again, stored"
fleet $'y\nyes\n' create acme
echo "$OUT" | grep -v -e '^  Password' -e '^  Recovery key'
[ "$(password_shown)" = "$PASSWORD" ] && [ "$(recovery_shown)" = "$RECOVERY" ] || fail "other secrets were shown"
if [ -z "$SERVER_SYSTEMD" ]; then
  [ "$STATUS" = 1 ] && [ "$(step_of)" = shown ] || fail "it did not stop at the backups: $STATUS $(step_of)"
  grep -q 'does not run systemd' <<<"$OUT" || fail "it does not say why"
  ok "without systemd it stops at the backups, saying so"
  server test ! -e /opt/tejente/backup.conf || fail "settings were written without systemd"
  server sh -c 'mkdir -p /run/systemd/system && printf "#!/bin/sh\necho \"\$*\" >>/root/systemctl.calls\n" \
    >/usr/local/bin/systemctl && chmod 755 /usr/local/bin/systemctl'
  step "Run again, with a stand-in of systemd in the server of the test"
  echo "NOTE: THE TIMER IS NOT TESTED HERE"
  fleet $'y\n' create acme
  echo "$OUT"
  [ -z "$(password_shown)" ] || fail "the password was shown again"
  server grep -qx 'restart tejente-backup.timer' /root/systemctl.calls || fail "the timer was not asked for"
else
  server systemctl is-active tejente-backup.timer >/dev/null || fail "the timer is not active"
fi
[ "$STATUS" = 0 ] && [ "$(step_of)" = "done" ] || fail "create did not end: $STATUS $(step_of)"
[ "$(env_sum)" = "$ENV_SUM" ] || fail ".env changed"
ok "created, installed once: the same .env byte for byte"
[ -z "$(server find /tmp -maxdepth 1 -name 'tejente-fleet.*')" ] || fail "files are left on the server"
ok "nothing left in /tmp of the server"

step "Sign in as the administrator"
code="$(printf '%s' "$PASSWORD" | docker exec -i -e ADMIN="$ADMIN" "$RUN-server" sh -euc '
  jar="$(mktemp)"
  cat >"$jar.password"
  token="$(curl -fsS -c "$jar" -b "$jar" http://localhost/log-in |
    sed -n "s/.*name=\"_csrf_token\"[^>]*value=\"\([^\"]*\)\".*/\1/p" | head -n 1)"
  curl -sS -o /dev/null -c "$jar" -b "$jar" --data-urlencode "_csrf_token=$token" \
    --data-urlencode "user[email]=$ADMIN" --data-urlencode "user[password]@$jar.password" http://localhost/log-in
  curl -sS -o /dev/null -w "%{http_code}" -b "$jar" http://localhost/admin/networks
  rm -f "$jar" "$jar.password"')"
[ "$code" = 200 ] || fail "cannot sign in with the password shown: $code"
ok "signed in with the password shown"

step "The first backup is in the store, and opens with the recovery key alone"
status_of() { server sed -n "s/^$1=//p" /opt/tejente/backup.status; }
[ "$(status_of result)" = ok ] || fail "the first backup: $(status_of result)"
file="$(status_of file)"
docker exec "$RUN-s3" curl -fsS "http://localhost:8888/buckets/backups/fleet/acme/$file" >"$WORK/backup.age"
[ "$(wc -c <"$WORK/backup.age")" = "$(status_of size)" ] || fail "the store has another size"
AGE="$(find "$PC/cache/tejente-fleet/bin" -name 'age-v*')"
printf '%s\n' "$RECOVERY" | "$AGE" -d -i - -o "$WORK/backup.tar" "$WORK/backup.age" ||
  fail "the recovery key does not open it"
[ "$(tar -tf "$WORK/backup.tar" | LC_ALL=C sort | tr '\n' ' ')" = \
  "SHA256SUMS database.dump env manifest vault.tar " ] || fail "it is not a backup"
"$(find "$PC/cache/tejente-fleet/bin" -name 'age-keygen-v*')" -pq -o "$WORK/other.key" 2>/dev/null
if "$AGE" -d -i "$WORK/other.key" "$WORK/backup.age" >/dev/null 2>&1; then fail "another key opens it"; fi
ok "a backup of the database, the files and .env, under <prefix>/acme/, that another key does not open"

step "A finished instance, list and ssh"
head="$(git -C "$WORK/fleet.git" rev-parse main)"
fleet '' create acme
{ [ "$STATUS" = 0 ] && grep -q 'nothing to do' <<<"$OUT"; } || fail "create again: $OUT"
[ "$(git -C "$WORK/fleet.git" rev-parse main):$(env_sum)" = "$head:$ENV_SUM" ] || fail "something changed"
ok "create again changes nothing"
fleet '' list
echo "$OUT"
grep -q '^acme .*v0\.1\.0 .*healthy .*ok ' <<<"$OUT" || fail "list: version, health and last backup"
mkdir "$PC/fleet/instances/gone"
cp "$PC/fleet/instances/acme/known_hosts" "$PC/fleet/instances/gone/"
# an address of the block for documentation: nothing answers there, and nothing is sent anywhere else
jq '.name = "gone" | .address = "127.0.0.1:1"' "$PC/fleet/instances/acme/instance.json" \
  >"$PC/fleet/instances/gone/instance.json"
started=$SECONDS
fleet '' list
echo "$OUT"
[ $((SECONDS - started)) -lt 60 ] || fail "list took $((SECONDS - started)) s"
{ grep -q '^gone .*unreachable' <<<"$OUT" && grep -q '^acme .*healthy' <<<"$OUT"; } || fail "list with one down"
rm -r "$PC/fleet/instances/gone"
ok "with one server down, list shows the others"
fleet 'echo "in $(hostname) as $(id -un)"' ssh acme
[[ "$OUT" == *"in server as ops"* ]] || fail "ssh: $OUT"
ok "ssh opens a session on its server"

step "A server with Tejente that is not in the folder"
input="$(lines "127.0.0.1:$PORT" ops localhost "$ADMIN" "$KEY" containers seaweedfs y y)"
fleet "${input%.}" create other
{ [ "$STATUS" = 1 ] && grep -q 'already installed' <<<"$OUT"; } || { echo "$OUT"; fail "it was not refused"; }
[ "$(env_sum)" = "$ENV_SUM" ] && [ ! -e "$PC/fleet/instances/other" ] || fail "something was touched"
ok "it stops and touches nothing"

step "No secret in the folder, its history nor the output, but for the showing"
grep -v -e '^  Password ' -e '^  Recovery key ' "$WORK/outputs.log" >"$WORK/output.but"
{
  git -C "$WORK/fleet.git" log --all -p
  find "$PC/fleet" -path "$PC/fleet/.git" -prune -o -type f -exec cat {} +
} >"$WORK/folder.all"
for secret in "$KEY" "$PASSWORD" "$RECOVERY" "$WRITE_ID" "$WRITE_SECRET" "$READ_ID" "$READ_SECRET"; do
  ! grep -qF -- "$secret" "$WORK/output.but" "$WORK/folder.all" || fail "a secret is in the folder or the output"
done
ok "neither"

step "A host key that changed"
server sh -c 'kill "$(cat /run/sshd.pid)" && rm /etc/ssh/ssh_host_* && ssh-keygen -A >/dev/null'
server /usr/sbin/sshd
fleet '' list
grep -q '^acme .*host key changed' <<<"$OUT" || { echo "$OUT"; fail "list does not see it"; }
fleet 'echo in' ssh acme
{ [ "$STATUS" != 0 ] && grep -q 'host key of its server is not the one' <<<"$OUT"; } || { echo "$OUT"; fail "ssh went on"; }
ok "list and ssh stop"

step "destroy a server of one's own: a last backup, found in the store, and nothing of its data removed"
# the computer records the new host key of the server, as its owner would after checking it
ssh-keyscan -p "$PORT" -t ed25519 127.0.0.1 2>/dev/null | grep -v '^#' | sed 's/^[^ ]*/tejente-fleet-acme/' \
  >"$PC/fleet/instances/acme/known_hosts"
commit_fleet() { git -C "$PC/fleet" commit -qam "$1" && git -C "$PC/fleet" push -q; }
commit_fleet "test: the new host key"
# s3 is a name only the server knows: the computer cannot find the backup there, and nothing is removed
fleet $'y\nacme\n' destroy acme
{ [ "$STATUS" = 1 ] && grep -q 'does not have the last backup' <<<"$OUT"; } || { echo "$OUT"; fail "destroy went on"; }
[ -f "$PC/fleet/instances/acme/instance.json" ] || fail "the record was removed"
healthy
ok "a store that cannot be asked stops destroy"
s3_address="$(docker inspect --format '{{(index .NetworkSettings.Networks "'"$RUN"'").IPAddress}}' "$RUN-s3")"
jq --arg endpoint "http://$s3_address:8333" '.backups[0].endpoint = $endpoint' "$PC/fleet/accounts/own.json" \
  >"$WORK/own.json"
cp "$WORK/own.json" "$PC/fleet/accounts/own.json"
commit_fleet "test: the address of the store for this computer"
fleet $'y\nacme\n' destroy acme
echo "$OUT"
[ "$STATUS" = 0 ] || fail "destroy did not end"
grep -q 'is in the store' <<<"$OUT" || fail "the last backup was not checked"
for secret in "$READ_ID" "$READ_SECRET"; do
  ! grep -qF -- "$secret" <<<"$OUT" || fail "destroy showed a credential"
done
[ "$(server docker ps --quiet --filter label=com.docker.compose.project=tejente-prod | wc -l)" = 0 ] ||
  fail "Tejente is still running"
[ "$(env_sum)" = "$ENV_SUM" ] || fail ".env changed"
[ "$(server docker volume ls --quiet --filter label=com.docker.compose.project=tejente-prod | wc -l)" -ge 2 ] ||
  fail "the volumes are gone"
[ -f "$PC/fleet/archived/acme/recovery.age" ] && [ ! -e "$PC/fleet/instances/acme" ] || fail "it was not archived"
ok "checked with rclone, stopped, its data kept, archived with the recovery key"

[ -n "$SERVER_SYSTEMD" ] || echo "NOTE: THE TIMER WAS NOT TESTED: a server without systemd, with a stand-in of systemctl"
step "All checks passed"
