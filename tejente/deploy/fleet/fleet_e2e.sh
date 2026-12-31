#!/usr/bin/env bash
# `tejente-fleet` for real (INS23-INS29, FL7, FL10, FL12-FL14): from a server with a user and its password and
# nothing else, `prepare` and `create` leave Tejente installed, with a first backup in a store; it is opened through
# a tunnel, filled with a network, a claim, a document and a work, its server is destroyed
# and removed, and another one, which has the host key of the first as a clone does, is rebuilt from the backup. One server at a
# time. The server is the one of e2e_server.sh with sshd added, the store is the TEST STORE of `tejente-fleet
# store start` (FL15-FL17: SeaweedFS on 127.0.0.1 of this computer, which the server reaches only through the SSH
# tunnel), and the fleet folder is shared through a bare Git repository of this computer. The container and volume of
# the store are removed at the end, by their exact names.
#
#   deploy/fleet/fleet_e2e.sh
#
# In GitHub Actions the server runs systemd. Anywhere else there is no systemd (see e2e_server.sh): `create`
# stops at the backups saying so, a stand-in of systemctl is then put in the server, only there, `create` goes on,
# and THE TIMER IS NOT TESTED.
#
# The computer of the test has its own HOME, XDG directories, git configuration, SSH key and known hosts, all
# made for the run; no SSH agent reaches it, no key of the real user is read, OpenRouter is a stand-in on this
# computer, and the only server it connects to is the container of the run, on
# 127.0.0.1. The domain is `localhost`: DNS and certificates are not tested. No model is called: the embeddings are
# computed by a stand-in set inside the running application, as in recovery_e2e.sh.
#
# E2E_IMAGE=<reference already present> tests that image instead of building one; it is not removed. Needs Docker,
# curl, git, jq, python3 and ssh, and access to github.com, from where the server and this computer take rclone and age.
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
mkdir -p "$PC/home" "$PC/tmp"
printf '[user]\n\tname = Fleet Test\n\temail = fleet@example.invalid\n[init]\n\tdefaultBranch = main\n' \
  >"$PC/home/.gitconfig"
export GIT_CONFIG_SYSTEM=/dev/null GIT_CONFIG_GLOBAL="$PC/home/.gitconfig"
random_word() { head -c 12 /dev/urandom | od -An -tx1 | tr -d ' \n'; }

step "The files of a release"
release="$WORK/release"
"$DEPLOY_DIR/release_assets.sh" v0.1.0 "$release"
# as released, but for two lines: the image of this run, and no way to a model nor to Resend
sed -i 's#^TEJENTE_IMAGE=.*#TEJENTE_IMAGE=registry:5000/tejente#' "$release/env.example"
sed -i '0,/^    restart: unless-stopped$/s//    restart: unless-stopped\n    extra_hosts: ["openrouter.ai:127.0.0.1", "api.resend.com:127.0.0.1"]/' \
  "$release/docker-compose.yml"
grep -q '^TEJENTE_IMAGE=registry:5000/tejente$' "$release/env.example" || fail "the image was not set"
grep -q 'openrouter.ai:127.0.0.1' "$release/docker-compose.yml" || fail "the model provider was not blocked"
grep -q 'api.resend.com:127.0.0.1' "$release/docker-compose.yml" || fail "Resend was not blocked"
(cd "$release" && sha256sum Caddyfile docker-compose.yml env.example install.sh tejente >SHA256SUMS)
publish "$IMAGE" tejente:v0.1.0
clean_server --publish 127.0.0.1::22

step "SSH on the server, for a user who has a password and nothing else"
SERVER_PASSWORD="$(random_word)"
# the ssh of the test offers no key of the real user, whose home ssh takes from the system and not from HOME
mkdir "$PC/bin"
printf '#!/bin/sh\nexec %s -o IdentityFile=none -o IdentityAgent=none "$@"\n' "$(command -v ssh)" >"$PC/bin/ssh"
# and its browser only says what it was asked to open
printf '#!/bin/sh\necho "$1" >>"%s"\n' "$WORK/browser" >"$PC/bin/xdg-open"
chmod +x "$PC/bin/ssh" "$PC/bin/xdg-open"
# the OpenRouter and the Resend of the test: nothing of it is sent anywhere
cat >"$WORK/openrouter.py" <<'PYTHON'
import http.server, sys


class Key(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path == "/domains?limit=100":
            ok = "refused" not in self.headers.get("Authorization", "refused")
            body = (b'{"object":"list","has_more":false,"data":[{"name":"example.com","status":"verified"}]}' if ok
                    else b'{"statusCode":400,"name":"validation_error","message":"API key is invalid"}')
            self.send_response(200 if ok else 400)
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            return
        ok = self.path == "/api/v1/key" and "refused" not in self.headers.get("Authorization", "refused")
        self.send_response(200 if ok else 401)
        self.send_header("Content-Length", "0")
        self.end_headers()

    def log_message(self, *args):
        pass


server = http.server.HTTPServer(("127.0.0.1", 0), Key)
open(sys.argv[1], "w").write(str(server.server_port))
server.serve_forever()
PYTHON
python3 -I "$WORK/openrouter.py" "$WORK/openrouter.port" &
OPENROUTER_PID=$!
OPEN_PID=""
KEEP_PID=""
# the container and volume of the test store of this run, once it is made
STORE=""
drop_test_store() {
  [ -z "$STORE" ] || {
    docker rm --force "$STORE" >/dev/null 2>&1
    docker volume rm "$STORE-data" >/dev/null 2>&1
  }
}
# what this test starts on this computer ends with it
# shellcheck disable=SC2154  # `last` is set in the trap itself
trap 'last=$?; set +e; kill "$OPENROUTER_PID" $OPEN_PID $KEEP_PID 2>/dev/null; drop_test_store; (exit "$last"); e2e_cleanup' EXIT
for attempt in $(seq 50); do [ -s "$WORK/openrouter.port" ] && break; sleep 0.1; done
[ -s "$WORK/openrouter.port" ] || fail "the stand-in of OpenRouter did not start"
OPENROUTER="http://127.0.0.1:$(cat "$WORK/openrouter.port")"
# sets PORT, where the sshd of the server is on this computer
ssh_on_server() { # [host key of another server, its public half beside it]
  server sh -c 'apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends \
    openssh-server sudo >/dev/null' </dev/null || fail "sshd was not installed"
  server sh -c 'useradd -m -s /bin/sh -G sudo ops && mkdir -p /run/sshd &&
    echo "PasswordAuthentication yes" >/etc/ssh/sshd_config.d/e2e.conf'
  printf 'ops:%s\n' "$SERVER_PASSWORD" | docker exec -i "$RUN-server" chpasswd
  if [ -n "${1:-}" ]; then
    docker exec -i "$RUN-server" sh -c 'cat >/etc/ssh/ssh_host_ed25519_key' <"$1"
    docker exec -i "$RUN-server" sh -c 'cat >/etc/ssh/ssh_host_ed25519_key.pub' <"$1.pub"
  fi
  server /usr/sbin/sshd
  PORT="$(docker port "$RUN-server" 22/tcp | head -n 1 | sed 's/.*://')"
  ok "sshd on 127.0.0.1:$PORT"
}
ssh_on_server

step "A fleet folder, shared by a bare repository"
git init -q --bare "$WORK/fleet.git"
git clone -q "$WORK/fleet.git" "$PC/fleet" 2>/dev/null
fleet_environment() {
  PC_ENV=(env -i PATH="$PC/bin:/usr/local/bin:/usr/bin:/bin" HOME="$PC/home" XDG_CONFIG_HOME="$PC/config"
    XDG_CACHE_HOME="$PC/cache" XDG_DATA_HOME="$PC/data" GIT_CONFIG_SYSTEM=/dev/null
    GIT_CONFIG_GLOBAL="$PC/home/.gitconfig" GIT_TERMINAL_PROMPT=0 TEJENTE_FLEET_DIR="$PC/fleet"
    TEJENTE_FLEET_RELEASE="$release" TEJENTE_FLEET_OPENROUTER_API="$OPENROUTER"
    TEJENTE_FLEET_RESEND_API="$OPENROUTER" TMPDIR="$PC/tmp")
}
# fleet <input> [arguments of tejente-fleet]: sets OUT and STATUS
fleet() {
  local input="$1"
  shift
  STATUS=0
  fleet_environment
  OUT="$(printf '%s' "$input" | timeout 1800 "${PC_ENV[@]}" "$FLEET_DIR/tejente-fleet" "$@" 2>&1)" || STATUS=$?
  printf '%s\n' "$OUT" >>"$WORK/outputs.log"
  [ -z "$(ls -A "$PC/tmp")" ] || fail "tejente-fleet $* left files in the temporary directory of the computer"
}
lines() { printf '%s\n' "$@"; printf .; }
# prepare on a terminal, where ssh and sudo of the server ask its password: sets OUT and STATUS
prepare() {
  fleet_environment
  STATUS=0
  OUT="$(TERMINAL_PASSWORD="$SERVER_PASSWORD" python3 -I "$FLEET_DIR/terminal.py" \
    "${PC_ENV[@]}" "$FLEET_DIR/tejente-fleet" prepare "ops@127.0.0.1:$PORT" 2>&1)" || STATUS=$?
  printf '%s\n' "$OUT" >>"$WORK/outputs.log"
}
passwords_asked() { grep -c "$1" <<<"$OUT" || true; }
# no key to type: the account takes the one of the computer, which `prepare` then uses
input="$(lines own server '' '' '')"
fleet "${input%.}" init
[ "$STATUS" = 0 ] || { echo "$OUT"; fail "init"; }
[ "$(jq -r '.ssh_keys[]' "$PC/fleet/accounts/own.json" | cut -d' ' -f1,2)" = \
  "$(cut -d' ' -f1,2 "$PC/config/tejente-fleet/ssh/id_ed25519.pub")" ] || fail "not the key of the computer"
ok "account of a server of one's own, with the key of this computer"

step "store start: a test store on this computer"
fleet '' store start own
echo "$OUT"
[ "$STATUS" = 0 ] || fail "store start"
grep -q 'TEST STORE: it is on this computer' <<<"$OUT" || fail "it does not say what it is"
STORE_ID="$(jq -r '.backups[0].test_store' "$PC/fleet/accounts/own.json")"
[[ "$STORE_ID" =~ ^[0-9a-f]{16}$ ]] || fail "no identifier: $STORE_ID"
STORE="tejente-fleet-store-$STORE_ID"
ENDPOINT="$(jq -r '.backups[0].endpoint' "$PC/fleet/accounts/own.json")"
STORE_PORT="${ENDPOINT##*:}"
STORE_CONFIG="$PC/config/tejente-fleet/store/$STORE_ID/s3.json"
credential() { jq -r --arg name "$1" ".identities[] | select(.name == \$name) | .credentials[0].$2" "$STORE_CONFIG"; }
READ_ID="$(credential reader accessKey)" READ_SECRET="$(credential reader secretKey)"
WRITE_ID="$(credential writer accessKey)" WRITE_SECRET="$(credential writer secretKey)"
[ "$(docker port "$STORE")" = "9000/tcp -> 127.0.0.1:$STORE_PORT" ] || fail "published: $(docker port "$STORE")"
status_at() { curl -s -o /dev/null -w '%{http_code}' --max-time 3 "$@" || true; }
# positive: it does answer on the loopback, and there is another address of this computer to try
[ "$(status_at "http://127.0.0.1:$STORE_PORT/")" = 403 ] || fail "it does not answer on 127.0.0.1"
tried=0
for address in $(hostname -I); do
  case "$address" in *:*) continue ;; esac
  [ "$(status_at "http://$address:$STORE_PORT/")" = 000 ] || fail "it answers on $address"
  tried=$((tried + 1))
done
[ "$tried" -gt 0 ] || fail "this computer has no other address to try"
store_address="$(docker inspect --format '{{.NetworkSettings.Networks.bridge.IPAddress}}' "$STORE")"
[[ "$store_address" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "no address of its container: $store_address"
[ "$(status_at "http://$store_address:9000/")" = 403 ] || fail "its container cannot be reached from here"
for port in 8333 8888 9333 8080 18333 18888 19333; do
  [ "$(status_at "http://$store_address:$port/")" = 000 ] || fail "port $port of its container answers"
done
for request in "GET /" "GET /backups" "PUT /backups/anonymous" "DELETE /backups/anonymous"; do
  code="$(status_at -X "${request% *}" "http://127.0.0.1:$STORE_PORT${request#* }")"
  [ "$code" = 403 ] || fail "$request with no credential: $code"
done
ok "on 127.0.0.1 and no other address, only its S3 port, and nothing without a credential"
docker inspect "$STORE" >"$WORK/inspect.json"
for secret in "$READ_ID" "$READ_SECRET" "$WRITE_ID" "$WRITE_SECRET"; do
  ! grep -qF -- "$secret" "$WORK/inspect.json" || fail "docker inspect shows a credential"
done
ok "docker inspect shows no credential"
RCLONE="$(find "$PC/cache/tejente-fleet/bin" -name 'rclone-*' -type f)"
# as_writer <arguments of rclone>: with the credential that the server gets
as_writer() {
  env -i RCLONE_CONFIG=/dev/null RCLONE_CONFIG_DEST_TYPE=s3 RCLONE_CONFIG_DEST_PROVIDER=Other \
    RCLONE_CONFIG_DEST_ENDPOINT="$ENDPOINT" RCLONE_CONFIG_DEST_ACCESS_KEY_ID="$WRITE_ID" \
    RCLONE_CONFIG_DEST_SECRET_ACCESS_KEY="$WRITE_SECRET" "$RCLONE" "$@" --retries 1 --low-level-retries 1 \
    --s3-no-check-bucket
}
held_object() { docker exec "$STORE" curl -fsS "http://localhost:8888/buckets/backups/$1"; }
printf 'kept' >"$WORK/probe"
as_writer copyto --no-check-dest --s3-no-head "$WORK/probe" DEST:backups/probe/one 2>/dev/null ||
  fail "the writer cannot write"
[ "$(held_object probe/one)" = kept ] || fail "it was not written"
! as_writer lsf DEST:backups/probe >"$WORK/listed" 2>/dev/null || fail "the writer lists"
[ ! -s "$WORK/listed" ] || fail "the writer lists"
! as_writer cat DEST:backups/probe/one >"$WORK/got" 2>/dev/null || fail "the writer reads"
[ ! -s "$WORK/got" ] || fail "the writer reads"
as_writer deletefile DEST:backups/probe/one >/dev/null 2>&1 || true
as_writer delete DEST:backups/probe >/dev/null 2>&1 || true
as_writer purge DEST:backups >/dev/null 2>&1 || true
[ "$(held_object probe/one)" = kept ] || fail "the writer deleted"
ok "the credential of the server writes, and cannot list, read nor delete"

ADMIN=fleet-admin@example.com
KEY="sk-or-fleet-$(random_word)"
RESEND_KEY="re_fleet_$(random_word)"
SENDER='Tejente <red@example.com>'
env_has_mail() { # <key> <sender>
  server grep -qx "RESEND_API_KEY='$1'" /opt/tejente/.env && server grep -qx "TEJENTE_MAIL_FROM='$2'" /opt/tejente/.env
}
env_sum() { server sha256sum /opt/tejente/.env | cut -c1-64; }
step_of() { jq -r .step "$PC/fleet/instances/acme/instance.json"; }
password_shown() { sed -n 's/^  Password       //p' <<<"$OUT" | head -n 1; }
recovery_shown() { sed -n 's/^  Recovery key   //p' <<<"$OUT" | head -n 1; }

stand_in_systemd() {
  server sh -c 'mkdir -p /run/systemd/system && printf "#!/bin/sh\necho \"\$*\" >>/root/systemctl.calls\n" \
    >/usr/local/bin/systemctl && chmod 755 /usr/local/bin/systemctl'
}

step "init takes a bucket that is there, with a prefix that nothing is in yet"
input="$(lines probe server '' '' backups "$ENDPOINT" '' not/yet/there "$WRITE_ID" "$WRITE_SECRET" "$READ_ID" \
  "$READ_SECRET" '')"
fleet_environment
probe="$(printf '%s' "${input%.}" | timeout 600 "${PC_ENV[@]}" TEJENTE_FLEET_DIR="$PC/probe" "$FLEET_DIR/tejente-fleet" init 2>&1)" ||
  { echo "$probe"; fail "init of the probe"; }
{ grep -q 'destination 1 answers' <<<"$probe" && ! grep -q 'no bucket\|Save this destination' <<<"$probe"; } ||
  { echo "$probe"; fail "a prefix with nothing in it was not taken"; }
ok "init accepts it: the real rclone and SeaweedFS list it as empty"

step "prepare, with the password of the user and nothing else"
prepare
echo "$OUT"
[ "$STATUS" = 0 ] || fail "prepare did not end"
{ [ "$(passwords_asked "'s password:")" = 1 ] && [ "$(passwords_asked "password for ops")" = 1 ]; } ||
  fail "the passwords were not asked once each"
[ "$(server grep -c . /home/ops/.ssh/authorized_keys)" = 1 ] || fail "not one key"
[ "$(server stat -c '%a %U' /etc/sudoers.d/tejente-fleet)" = "440 root" ] || fail "no file of sudoers"
server visudo -c >/dev/null || fail "sudoers is broken"
ok "the key added and sudo with no password, each password asked once by ssh and sudo"
prepare
{ [ "$STATUS" = 0 ] && [ "$(passwords_asked "password:\|password for")" = 0 ]; } || { echo "$OUT"; fail "prepare again"; }
[ "$(server grep -c . /home/ops/.ssh/authorized_keys)" = 1 ] || fail "a second key"
ok "prepare again changes nothing and asks no password"

step "create, from a clean server, not yet saying that the secrets are stored"
input="$(lines "127.0.0.1:$PORT" ops localhost "$ADMIN" "$KEY" "$RESEND_KEY" "$SENDER" y y no)"
fleet "${input%.}" create acme
echo "$OUT" | grep -v -e '^  Password' -e '^  Recovery key'
[ "$STATUS" = 1 ] && [ "$(step_of)" = recovery ] || fail "it did not stop at the showing: $STATUS $(step_of)"
! grep -qE 'Pulling|Pulled|Pull complete|Downloading \[|Extracting' <<<"$OUT" || fail "create showed the pull"
ok "no line of the pull of the images"
env_has_mail "$RESEND_KEY" "$SENDER" || fail "the .env has not the key and the sender"
app="$(server docker ps --quiet --filter label=com.docker.compose.project=tejente-prod \
  --filter label=com.docker.compose.service=app)"
server docker inspect --format '{{range .Config.Env}}{{println .}}{{end}}' "$app" | grep -q '^RESEND_API_KEY=.' ||
  fail "the application has not the key"
ok "the first .env has the key of Resend and the sender, and the application runs with the key"
FIRST_APP="$app"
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
  stand_in_systemd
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
[ "$(server docker ps --all --quiet --filter label=com.docker.compose.project=tejente-prod \
  --filter label=com.docker.compose.service=app)" = "$FIRST_APP" ] || fail "the container of the application was made again"
ok "the second run did not make the container of the application again"
[ -z "$(server find /tmp -maxdepth 1 -name 'tejente-fleet.*')" ] || fail "files are left on the server"
ok "nothing left in /tmp of the server"

# prints the status of a page of the administrator after signing in with that password
sign_in() {
  printf '%s' "$1" | docker exec -i -e ADMIN="$ADMIN" "$RUN-server" sh -euc '
  jar="$(mktemp)"
  cat >"$jar.password"
  token="$(curl -fsS -c "$jar" -b "$jar" http://localhost/log-in |
    sed -n "s/.*name=\"_csrf_token\"[^>]*value=\"\([^\"]*\)\".*/\1/p" | head -n 1)"
  curl -sS -o /dev/null -c "$jar" -b "$jar" --data-urlencode "_csrf_token=$token" \
    --data-urlencode "user[email]=$ADMIN" --data-urlencode "user[password]@$jar.password" http://localhost/log-in
  curl -sS -o /dev/null -w "%{http_code}" -b "$jar" http://localhost/admin/networks
  rm -f "$jar" "$jar.password"'
}
step "Sign in as the administrator"
code="$(sign_in "$PASSWORD")"
[ "$code" = 200 ] || fail "cannot sign in with the password shown: $code"
ok "signed in with the password shown"

step "open: a tunnel, the web on another port of localhost, and its end"
fleet_environment
"${PC_ENV[@]}" DISPLAY=:0 "$FLEET_DIR/tejente-fleet" open acme </dev/null >"$WORK/open.log" 2>&1 &
OPEN_PID=$!
for attempt in $(seq 60); do
  [ -s "$WORK/browser" ] && break
  kill -0 "$OPEN_PID" 2>/dev/null || break
  sleep 1
done
cat "$WORK/open.log"
address="$(cat "$WORK/browser" 2>/dev/null)" || address=""
[[ "$address" =~ ^http://localhost:([0-9]+)/log-in$ ]] || fail "open did not open an address: $address"
port="${BASH_REMATCH[1]}"
[ "$port" != 80 ] || fail "port 80"
token="$(curl -fsS -c "$WORK/jar" -b "$WORK/jar" "http://localhost:$port/log-in" |
  sed -n 's/.*name="_csrf_token"[^>]*value="\([^"]*\)".*/\1/p' | head -n 1)"
printf '%s' "$PASSWORD" >"$WORK/jar.password"
curl -sS -o /dev/null -c "$WORK/jar" -b "$WORK/jar" --data-urlencode "_csrf_token=$token" \
  --data-urlencode "user[email]=$ADMIN" --data-urlencode "user[password]@$WORK/jar.password" \
  "http://localhost:$port/log-in"
[ "$(curl -sS -o /dev/null -w '%{http_code}' -b "$WORK/jar" "http://localhost:$port/admin/networks")" = 200 ] ||
  fail "cannot sign in through the tunnel"
# websocket <origin>: what the application answers to the upgrade
websocket() {
  curl -sS -o /dev/null -w '%{http_code}' --max-time 5 -b "$WORK/jar" -H "Origin: $1" -H 'Connection: Upgrade' \
    -H 'Upgrade: websocket' -H 'Sec-WebSocket-Version: 13' -H 'Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==' \
    "http://localhost:$port/live/websocket?vsn=2.0.0" 2>/dev/null || true
}
[ "$(websocket "http://localhost:$port")" = 101 ] || fail "the websocket of port $port is refused"
[ "$(websocket http://other.example)" = 403 ] || fail "another origin is taken"
ok "signed in and the websocket connects on port $port; another host is refused"
kill -TERM "$OPEN_PID"
wait "$OPEN_PID" || fail "open did not end well"
OPEN_PID=""
! curl -s -o /dev/null --max-time 2 "http://127.0.0.1:$port/" || fail "the tunnel is still open"
rm -f "$WORK/jar" "$WORK/jar.password"
ok "ending it closes the tunnel"

step "config openrouter: a key that is refused, and one that works"
ENV_BEFORE="$(env_sum)"
fleet $'y\nsk-or-fleet-refused\n' config acme openrouter
{ [ "$STATUS" = 1 ] && [ "$(env_sum)" = "$ENV_BEFORE" ]; } || { echo "$OUT"; fail "a refused key was saved"; }
KEY="sk-or-fleet-$(random_word)"
fleet "$(printf 'y\n%s' "$KEY")"$'\n' config acme openrouter
echo "$OUT"
[ "$STATUS" = 0 ] || fail "config openrouter"
server grep -qx "OPENROUTER_API_KEY='$KEY'" /opt/tejente/.env || fail "the key is not in .env"
healthy
ENV_SUM="$(env_sum)"
ok "the refused one is not saved, the other one is and Tejente is healthy"

step "config resend: a key that is refused, --clear, and set again"
fleet "$(printf 'y\nre_refused_%s\n%s' "$(random_word)" "$SENDER")"$'\n' config acme resend
{ [ "$STATUS" = 1 ] && [ "$(env_sum)" = "$ENV_SUM" ]; } || { echo "$OUT"; fail "a refused key was saved"; }
fleet $'y\ny\n' config acme resend --clear
echo "$OUT"
[ "$STATUS" = 0 ] || fail "config resend --clear"
env_has_mail '' '' || fail "the mail is still in .env"
healthy
ok "without mail again, it starts and is healthy"
FIRST_RESEND_KEY="$RESEND_KEY"
RESEND_KEY="re_fleet_$(random_word)"
fleet "$(printf 'y\n%s\n%s' "$RESEND_KEY" "$SENDER")"$'\n' config acme resend
echo "$OUT"
[ "$STATUS" = 0 ] || fail "config resend"
env_has_mail "$RESEND_KEY" "$SENDER" || fail "the key and the sender are not in .env"
healthy
server test ! -e /opt/tejente/.env.before-mail || fail "a copy of .env stays"
ENV_SUM="$(env_sum)"
ok "both set, one restart, healthy: the backup and the restore that follow keep them"

step "The first backup is in the store, and opens with the recovery key alone"
status_of() { server sed -n "s/^$1=//p" /opt/tejente/backup.status; }
[ "$(status_of result)" = ok ] || fail "the first backup: $(status_of result)"
file="$(status_of file)"
held_object "acme/$file" >"$WORK/backup.age"
[ "$(wc -c <"$WORK/backup.age")" = "$(status_of size)" ] || fail "the store has another size"
AGE="$(find "$PC/cache/tejente-fleet/bin" -name 'age-v*')"
printf '%s\n' "$RECOVERY" | "$AGE" -d -i - -o "$WORK/backup.tar" "$WORK/backup.age" ||
  fail "the recovery key does not open it"
[ "$(tar -tf "$WORK/backup.tar" | LC_ALL=C sort | tr '\n' ' ')" = \
  "SHA256SUMS database.dump env manifest vault.tar " ] || fail "it is not a backup"
"$(find "$PC/cache/tejente-fleet/bin" -name 'age-keygen-v*')" -pq -o "$WORK/other.key" 2>/dev/null
if "$AGE" -d -i "$WORK/other.key" "$WORK/backup.age" >/dev/null 2>&1; then fail "another key opens it"; fi
ok "a backup of the database, the files and .env, under acme/ in the test store, that another key does not open"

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
input="$(lines "127.0.0.1:$PORT" ops localhost "$ADMIN" "$KEY" '' y y)"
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
for secret in "$KEY" "$RESEND_KEY" "$FIRST_RESEND_KEY" "$SERVER_PASSWORD" "$PASSWORD" "$RECOVERY" "$WRITE_ID" "$WRITE_SECRET" "$READ_ID" \
  "$READ_SECRET"; do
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

# ── A network with data, as recovery_e2e.sh makes it ────────────────────────────────────────────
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
verify "before the loss"

step "destroy a server of one's own: a last backup, found in the store, and nothing of its data removed"
# the computer records the new host key of the server, as its owner would after checking it
ssh-keyscan -p "$PORT" -t ed25519 127.0.0.1 2>/dev/null | grep -v '^#' | sed 's/^[^ ]*/tejente-fleet-acme/' \
  >"$PC/fleet/instances/acme/known_hosts"
commit_fleet() { git -C "$PC/fleet" commit -qam "$1" && git -C "$PC/fleet" push -q; }
commit_fleet "test: the new host key"
fleet '' store stop own
[ "$STATUS" = 0 ] || { echo "$OUT"; fail "store stop"; }
fleet $'y\nacme\n' destroy acme
{ [ "$STATUS" = 1 ] && grep -q 'tejente-fleet store start own' <<<"$OUT"; } || { echo "$OUT"; fail "destroy went on"; }
[ -f "$PC/fleet/instances/acme/instance.json" ] || fail "the record was removed"
healthy
ok "with the test store stopped, destroy says how to start it, before stopping the application"
fleet '' store start own
[ "$STATUS" = 0 ] || { echo "$OUT"; fail "store start again"; }
held_object "acme/$file" | cmp -s - "$WORK/backup.age" || fail "the data did not stay"
ok "stopped and started, it keeps its data"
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
grep -q 'opens and its checksums match' <<<"$OUT" || fail "the last backup was not opened"
ok "checked with rclone, opened, stopped, its data kept, archived with the recovery key"

step "With the old server answering, create --from-backup changes nothing"
folder_of() { find "$PC/fleet" -path "$PC/fleet/.git" -prune -o -type f -exec sha256sum {} + | sort; }
before="$(folder_of)"
fleet '' create acme --from-backup latest
{ [ "$STATUS" = 1 ] && grep -q 'still answers' <<<"$OUT"; } || { echo "$OUT"; fail "it was not refused"; }
[ "$(folder_of)" = "$before" ] || fail "the folder changed"
ok "refused: the old server still answers"

step "The server is lost: removed, and another clean one"
server cat /etc/ssh/ssh_host_ed25519_key >"$WORK/clone_key"
server cat /etc/ssh/ssh_host_ed25519_key.pub >"$WORK/clone_key.pub"
docker rm --force --volumes "$RUN-server" >/dev/null
clean_server --publish 127.0.0.1::22
ssh_on_server "$WORK/clone_key"
# what the provisional installation wrote, kept aside by the test to see that nothing of it stays
docker exec --detach "$RUN-server" sh -c 'for i in $(seq 9000); do
  grep -qs provisional-until-restore /opt/tejente/.env && { cp /opt/tejente/.env /root/provisional.env; break; }
  sleep 0.2; done'

step "prepare the new server, which has the host key of the old one, as a clone does"
prepare
echo "$OUT"
[ "$STATUS" = 0 ] || fail "prepare did not end"
grep -q 'keeps for acme' <<<"$OUT" || fail "it does not say whose the host key is"
[ "$(server awk '{ print $2 }' /etc/ssh/ssh_host_ed25519_key.pub)" != "$(awk '{ print $2 }' "$WORK/clone_key.pub")" ] ||
  fail "the host key did not change"
ok "new host keys after a yes"

step "create --from-backup latest, from the archive, on the new server"
input="$(lines 'the old server is gone' "127.0.0.1:$PORT" ops '' y y)"
fleet "${input%.}" create acme --from-backup latest
echo "$OUT"
grep -q 'what was written after it is lost' <<<"$OUT" || fail "the date of the backup was not said"
if [ -z "$SERVER_SYSTEMD" ]; then
  { [ "$STATUS" = 1 ] && grep -q 'does not run systemd' <<<"$OUT"; } || fail "it did not stop at the backups"
  [ "$(jq -r .restore "$PC/fleet/instances/acme/instance.json")" = restored ] || fail "it is not recorded as restored"
  [ -f "$PC/fleet/archived/acme/recovery.age" ] || fail "what was archived was removed before the end"
  stand_in_systemd
  step "Run again, with a stand-in of systemd in the server of the test"
  echo "NOTE: THE TIMER IS NOT TESTED HERE"
  fleet $'y\n' create acme
  echo "$OUT"
fi
{ [ "$STATUS" = 0 ] && [ "$(step_of)" = "done" ]; } || fail "the restore did not end: $STATUS $(step_of)"
[ "$(jq -r '.restore // ""' "$PC/fleet/instances/acme/instance.json")" = "" ] || fail "it is still marked"
[ ! -e "$PC/fleet/archived/acme" ] || fail "it is still archived"
grep -q 'are those of the backup' <<<"$OUT" || fail "it does not say whose the secrets are"
ok "restored and finished"

step "What survives: the data, the password of the backup and nothing provisional"
verify "after the loss"
[ "$(env_sum)" = "$ENV_SUM" ] || fail ".env is not that of the backup"
server test -f /root/provisional.env || fail "the test did not see the provisional .env"
provisional="$(server sed -n "s/^TEJENTE_ADMIN_PASSWORD=//p" /root/provisional.env | tr -d "\"'")"
[ "${#provisional}" = 32 ] && [ "$provisional" != "$PASSWORD" ] || fail "no random provisional password"
[ "$(sign_in "$PASSWORD")" = 200 ] || fail "cannot sign in with the password of the backup"
[ "$(sign_in "$provisional")" != 200 ] || fail "the provisional password still signs in"
ok "signed in with the password of the backup and not with the provisional one"
left="$(server sh -c 'grep -l provisional-until-restore /opt/tejente/.env* 2>/dev/null
  find /opt/tejente /tmp -name ".fleet-restore.*" -o -name ".restore.*" -o -name ".env.before-restore*" \
    -o -name "tejente-fleet.*"')"
[ -z "$left" ] || fail "left on the server: $left"
ok "no provisional value in .env, and nothing decrypted left on the server"
for secret in "$PASSWORD" "$provisional" "$KEY" "$RESEND_KEY" "$RECOVERY" "$READ_SECRET" "$WRITE_SECRET"; do
  ! grep -qF -- "$secret" <<<"$OUT" || fail "the last output shows a secret"
done
! grep -v -e '^  Password ' -e '^  Recovery key ' "$WORK/outputs.log" | grep -qF -e "$provisional" -e "$PASSWORD" ||
  fail "an output shows a password"
ok "the output shows no password"

step "The night after: only while store start --keep-open holds the tunnel"
if server tejente backup-run >/dev/null 2>&1; then fail "the server reached the store with no tunnel"; fi
ok "with nothing held, the backup of the night fails"
fleet_environment
# it has files of its own while it runs, which are not to be taken for those a command leaves behind
mkdir "$PC/tmp.keep"
"${PC_ENV[@]}" TMPDIR="$PC/tmp.keep" "$FLEET_DIR/tejente-fleet" store start --keep-open own </dev/null >"$WORK/keep.log" 2>&1 &
KEEP_PID=$!
for attempt in $(seq 60); do
  grep -q 'The tunnel is open to acme' "$WORK/keep.log" && break
  kill -0 "$KEEP_PID" 2>/dev/null || break
  sleep 1
done
cat "$WORK/keep.log"
grep -q 'The tunnel is open to acme' "$WORK/keep.log" || fail "no tunnel was held"
server tejente backup-run >/dev/null || fail "backup-run failed"
[ "$(status_of result)" = ok ] || fail "the backup of the night: $(status_of result)"
file="$(status_of file)"
held_object "acme/$file" >"$WORK/night.age"
printf '%s\n' "$RECOVERY" | "$AGE" -d -i - -o "$WORK/night.tar" "$WORK/night.age" ||
  fail "the recovery key of before does not open it"
fleet $'y\n' backup acme
echo "$OUT"
[ "$STATUS" = 0 ] || fail "backup, with the port held by keep-open"
kill -TERM "$KEEP_PID"
wait "$KEEP_PID" || fail "keep-open did not end well"
KEEP_PID=""
[ -z "$(ls -A "$PC/tmp.keep")" ] || fail "keep-open left files in the temporary directory of the computer"
# <port in hex>: whether something on the server listens on it
listening() { server cat /proc/net/tcp | awk -v end=":$1" '$4 == "0A" && substr($2, length($2) - 4) == end { n = 1 } END { exit !n }'; }
hex="$(printf '%04X' "$STORE_PORT")"
for attempt in $(seq 20); do listening "$hex" || break; sleep 0.5; done
! listening "$hex" || fail "the tunnel is still open on the server"
ok "made by hand with backup-run (no timer) through the tunnel held, opened with the same recovery key"

step "verify, list and backup, each saying that it is a test store"
fleet '' verify acme
echo "$OUT"
{ [ "$STATUS" = 0 ] && grep -q "ok: tejente-backup-" <<<"$OUT" && grep -q 'TEST STORE' <<<"$OUT"; } || fail "verify"
fleet '' list
{ [ "$STATUS" = 0 ] && grep -q 'TEST STORE' <<<"$OUT"; } || { echo "$OUT"; fail "list"; }
fleet $'y\n' backup acme
[ "$STATUS" = 0 ] || { echo "$OUT"; fail "backup"; }
! listening "$hex" || fail "backup left its tunnel open"
ok "verify, list and backup; no tunnel is left"

step "store remove"
fleet $'n\n' store remove own
{ [ "$STATUS" = 0 ] && grep -q 'ONLY destination of the backups of: acme' <<<"$OUT"; } || { echo "$OUT"; fail "remove, no"; }
docker inspect "$STORE" >/dev/null || fail "a no removed it"
fleet $'y\n' store remove own
echo "$OUT"
[ "$STATUS" = 0 ] || fail "store remove"
! docker inspect "$STORE" >/dev/null 2>&1 || fail "the container is still there"
! docker volume inspect "$STORE-data" >/dev/null 2>&1 || fail "the volume is still there"
STORE=""
[ "$(jq '.backups | length' "$PC/fleet/accounts/own.json")" = 0 ] || fail "the account still has it"
! grep -qF -e "$READ_SECRET" -e "$WRITE_SECRET" "$WORK/outputs.log" || fail "an output shows a credential of the store"
ok "it says whose only backups are there, asks, and removes its container, volume and destination"

[ -n "$SERVER_SYSTEMD" ] || echo "NOTE: THE TIMER WAS NOT TESTED: a server without systemd, with a stand-in of systemctl"
step "All checks passed"
