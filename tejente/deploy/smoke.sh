#!/usr/bin/env bash
# Smoke test of the production compose (SPEC "Server installation", INS1-INS5): from an empty state it builds
# the image, starts `docker-compose.yml` and signs in as the administrator, then removes what it created.
#
#   deploy/smoke.sh
#
# SMOKE_IMAGE=<name:tag or name@digest> tests that image, already present, instead of building one; it is not
# removed. SMOKE_FROM_DIR=<directory with the files of a release> is the upgrade test (INS7): it installs with
# those files and their image, writes the data, and moves to the files of this directory and the new image.
#
# Needs Docker with Compose, curl, openssl and python3, and ports 80 and 443 free. When they are taken, set
# SMOKE_HTTP_PORT and SMOKE_HTTPS_PORT: only this run maps them, the production file keeps 80 and 443.
# It works on copies of the files in a temporary directory, under its own compose project, with throwaway
# secrets; a real `.env` next to the compose file is never read.
set -euo pipefail

DEPLOY_DIR="$(cd "$(dirname "$0")" && pwd)"
TEJENTE_DIR="$(dirname "$DEPLOY_DIR")"
HTTP_PORT="${SMOKE_HTTP_PORT:-80}"
HTTPS_PORT="${SMOKE_HTTPS_PORT:-443}"
PROJECT="tejente-smoke-$$-$(openssl rand -hex 3)"
IMAGE_NAME="tejente-smoke"
IMAGE="$IMAGE_NAME:$PROJECT"
# `.localhost` names get a certificate from Caddy's own authority and, unlike `localhost`, are not excluded from
# the HTTPS redirect of the application: this is what a real domain goes through.
DOMAIN="tejente.localhost"
ADMIN_EMAIL="smoke-admin@example.com"
# what `.env` names: the image under test, and first the one of the previous release in an upgrade
IMAGE_REPO="$IMAGE_NAME"
IMAGE_TAG="$PROJECT"
FROM_DIR="${SMOKE_FROM_DIR:-}"
REQUIRED="TEJENTE_IMAGE TEJENTE_TAG TEJENTE_PUBLIC_URL POSTGRES_PASSWORD SECRET_KEY_BASE TEJENTE_VAULT_KEY OPENROUTER_API_KEY"

step() { echo; echo "== $*"; }
ok() { echo "ok   $*"; }
fail() { echo "FAIL $*" >&2; exit 1; }

for file in docker-compose.yml Caddyfile .env.example; do
  [ -f "$DEPLOY_DIR/$file" ] || fail "deploy/$file is missing"
done
if [ -n "${SMOKE_IMAGE:-}" ]; then
  # the compose joins TEJENTE_IMAGE and TEJENTE_TAG with a colon: splitting at the last one also keeps a digest
  [[ "${SMOKE_IMAGE##*/}" == *:* ]] || fail "SMOKE_IMAGE needs a tag or a digest: $SMOKE_IMAGE"
  docker image inspect "$SMOKE_IMAGE" >/dev/null 2>&1 || fail "SMOKE_IMAGE is not on this machine: $SMOKE_IMAGE"
  IMAGE="$SMOKE_IMAGE"
  IMAGE_REPO="${IMAGE%:*}"
  IMAGE_TAG="${IMAGE##*:}"
fi
if [ -n "$FROM_DIR" ]; then
  for file in docker-compose.yml Caddyfile env.example; do
    [ -f "$FROM_DIR/$file" ] || fail "$FROM_DIR/$file is missing"
  done
fi

WORK="$(mktemp -d)"
SINK=""
STARTED=""
BUILT=""

# A variable exported in this shell would win over the .env of the test: compose sees none of them.
compose() {
  local unset=() name
  while read -r name; do
    unset+=(-u "$name")
  done < <(sed -nE 's/^#? ?([A-Z][A-Z0-9_]*)=.*/\1/p' "$DEPLOY_DIR/.env.example")
  env "${unset[@]}" -u COMPOSE_FILE -u COMPOSE_PROFILES -u COMPOSE_PROJECT_NAME -u COMPOSE_ENV_FILES \
    docker compose --project-directory "$WORK" --env-file "$WORK/.env" -p "$PROJECT" "${FILES[@]}" "$@"
}

cleanup() {
  local status=$?
  trap - EXIT
  set +e
  if [ -n "$STARTED" ]; then
    if [ "$status" -ne 0 ]; then
      step "State and logs of the failed run"
      compose ps -a
      compose logs --no-color --tail 60
    fi
    compose down --volumes --remove-orphans --timeout 20 >/dev/null 2>&1
  fi
  [ -n "$BUILT" ] && docker image rm "$IMAGE" >/dev/null 2>&1
  [ -n "$SINK" ] && kill "$SINK" 2>/dev/null
  rm -rf "$WORK"
  exit "$status"
}
trap cleanup EXIT
trap 'exit 130' INT TERM

cp "$DEPLOY_DIR/docker-compose.yml" "$DEPLOY_DIR/Caddyfile" "$WORK/"
FILES=(-f "$WORK/docker-compose.yml")

POSTGRES_PASSWORD="$(openssl rand -hex 24)"
SECRET_KEY_BASE="$(openssl rand -hex 48)"
VAULT_KEY="$(openssl rand -base64 32)"
# with a `$` and a ` #`, which compose would alter in an unquoted value: the sign-in proves it arrived whole
ADMIN_PASSWORD="$(openssl rand -hex 8)\$ecret #$(openssl rand -hex 8)"

# write_env <public url> [variable to leave out]
write_env() {
  {
    echo "TEJENTE_IMAGE=$IMAGE_REPO"
    echo "TEJENTE_TAG=$IMAGE_TAG"
    echo "TEJENTE_PUBLIC_URL=$1"
    echo "POSTGRES_PASSWORD=$POSTGRES_PASSWORD"
    echo "SECRET_KEY_BASE=$SECRET_KEY_BASE"
    echo "TEJENTE_VAULT_KEY=$VAULT_KEY"
    # no call to the provider is made: nothing in this test asks a model
    echo "OPENROUTER_API_KEY=smoke-dummy-key"
    if [ -n "$ADMIN_PASSWORD_IN_ENV" ]; then
      echo "TEJENTE_ADMIN_EMAIL=$ADMIN_EMAIL"
      echo "TEJENTE_ADMIN_PASSWORD='$ADMIN_PASSWORD'"
    fi
  } | grep -v "^${2:-__none__}=" >"$WORK/.env"
}
ADMIN_PASSWORD_IN_ENV=yes

step "INS2 the template carries no usable secret"
for name in POSTGRES_PASSWORD SECRET_KEY_BASE TEJENTE_VAULT_KEY OPENROUTER_API_KEY TEJENTE_ADMIN_PASSWORD; do
  grep -qE "^$name=$" "$DEPLOY_DIR/.env.example" || fail ".env.example must have an empty '$name='"
done
cp "$DEPLOY_DIR/.env.example" "$WORK/.env"
if compose config --quiet >/dev/null 2>&1; then fail "the untouched .env.example must not start"; fi
ok "the secrets of .env.example are empty and it does not start as it is"

step "INS2 a missing required variable stops with its name"
for name in $REQUIRED; do
  write_env "http://localhost" "$name"
  if output="$(compose config --quiet 2>&1)"; then fail "compose accepted a .env without $name"; fi
  grep -q "$name" <<<"$output" || fail "the error without $name does not name it: $output"
  ok "without $name: $(grep -m1 "$name" <<<"$output")"
done
write_env "http://localhost"
output="$(compose config --quiet 2>&1)" || fail "the complete .env is refused: $output"

step "INS1 only ports 80 and 443 are published"
compose config --format json | python3 -I -c '
import json, sys
services = json.load(sys.stdin)["services"]
published = sorted((name, str(p["published"]), p["target"], p.get("protocol", "tcp"))
                   for name, s in services.items() for p in s.get("ports", []))
print("published:", published)
expected = [("caddy", "443", 443, "tcp"), ("caddy", "443", 443, "udp"), ("caddy", "80", 80, "tcp")]
hosts = [name for name, s in services.items() if s.get("network_mode") == "host"]
sys.exit(0 if published == expected and not hosts else 1)
' || fail "the production file must publish 80 and 443 of caddy and nothing else"
ok "the production file publishes only 80 and 443"

if [ "$HTTP_PORT:$HTTPS_PORT" != "80:443" ]; then
  cat >"$WORK/ports.yml" <<PORTS
services:
  caddy:
    ports: !override ["$HTTP_PORT:80", "$HTTPS_PORT:443"]
PORTS
  FILES+=(-f "$WORK/ports.yml")
  echo "note: this run maps host ports $HTTP_PORT and $HTTPS_PORT instead of 80 and 443"
fi

if [ -n "${SMOKE_IMAGE:-}" ]; then
  step "Test the image $IMAGE"
else
  step "Build the image"
  docker build --quiet --tag "$IMAGE" "$TEJENTE_DIR"
  BUILT=yes
fi

# who holds the ports, for a start that fails: without root `ss` names no process of another user
listeners() {
  step "Who listens on ports 80, 443, $HTTP_PORT and $HTTPS_PORT"
  if command -v ss >/dev/null 2>&1; then
    { sudo -n ss -lntup 2>/dev/null || ss -lntup; } |
      awk -v ports=":(80|443|$HTTP_PORT|$HTTPS_PORT)$" 'NR == 1 || $5 ~ ports'
  else
    echo "ss is not installed"
  fi
  docker ps --format '{{.Names}}: {{.Ports}}'
}

up() {
  STARTED=yes
  if ! compose up --detach --wait --wait-timeout 300; then
    listeners
    fail "the services did not become healthy (are ports $HTTP_PORT and $HTTPS_PORT free?)"
  fi
}

# http and https requests go to this machine whatever the port mapping, keeping the name and the Host header
request() {
  curl --silent --show-error --max-time 20 \
    --connect-to "localhost:80:127.0.0.1:$HTTP_PORT" \
    --connect-to "$DOMAIN:80:127.0.0.1:$HTTP_PORT" \
    --connect-to "$DOMAIN:443:127.0.0.1:$HTTPS_PORT" \
    "$@"
}
status_of() { request --output /dev/null --write-out '%{http_code}' "$@"; }

# Real sign-in through Caddy: form with its CSRF token, session cookie, then a page only the instance admin sees.
# sign_in <base url> [curl option...]
sign_in() {
  local base="$1" jar token code
  shift
  jar="$(mktemp -p "$WORK")"
  [ "$(status_of "$@" "$base/admin/networks")" = 302 ] || fail "$base/admin/networks is open to anyone"
  token="$(request "$@" --cookie-jar "$jar" --cookie "$jar" "$base/log-in" |
    python3 -I -c 'import re, sys; print(re.search(r"name=\"_csrf_token\"[^>]*value=\"([^\"]+)\"", sys.stdin.read()).group(1))')"
  code="$(status_of "$@" --cookie-jar "$jar" --cookie "$jar" \
    --data-urlencode "_csrf_token=$token" \
    --data-urlencode "user[email]=$ADMIN_EMAIL" \
    --data-urlencode "user[password]=$ADMIN_PASSWORD" "$base/log-in")"
  [ "$code" = 302 ] || fail "POST $base/log-in answered $code, not a redirect"
  code="$(status_of "$@" --cookie-jar "$jar" --cookie "$jar" "$base/admin/networks")"
  [ "$code" = 200 ] || fail "signed in, $base/admin/networks answered $code"
  ok "signed in as the instance admin at $base (/admin/networks: 302 before, 200 after)"
}

# the LiveView socket is accepted only from the public address
socket_status() {
  local base="$1" origin="$2"
  shift 2
  status_of "$@" --http1.1 --max-time 5 --no-buffer \
    -H 'Connection: Upgrade' -H 'Upgrade: websocket' -H 'Sec-WebSocket-Version: 13' \
    -H 'Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==' -H "Origin: $origin" \
    "$base/live/websocket?vsn=2.0.0" 2>/dev/null || true
}

# the application container runs the image it should: <image reference>
running() {
  local image
  image="$(docker inspect --format '{{.Config.Image}}' "$(compose ps -q app)")"
  [ "$image" = "$1" ] || fail "the application runs $image, not $1"
  ok "the application runs $1"
}

psql_value() { compose exec -T db psql -U postgres -d tejente -tAc "$1"; }
vault_rpc() {
  compose exec -T app /app/bin/tejente rpc "
    alias Tejente.Knowledge.Shared.Infrastructure.DiskVault
    scope = Tejente.Knowledge.Shared.Domain.Scope.new(\"smoke\")
    $1"
}
ADMIN_ID_SQL="select id from accounts.users where email = '$ADMIN_EMAIL'"

first="$IMAGE"
if [ -n "$FROM_DIR" ]; then
  step "INS7 install the previous release from its files, with no tag chosen"
  cp "$FROM_DIR/docker-compose.yml" "$FROM_DIR/Caddyfile" "$WORK/"
  IMAGE_REPO="$(sed -n 's/^TEJENTE_IMAGE=//p' "$FROM_DIR/env.example")"
  IMAGE_TAG=""
  write_env "http://localhost"
  first="$(compose config --images | grep "^$IMAGE_REPO:")" || fail "the previous compose names no application image"
  [ "$first" != "$IMAGE" ] || fail "the previous release and the new image are the same: $first"
fi

step "INS3 INS5 from an empty state, on http://localhost"
up
running "$first"
[ "$(request http://localhost/health-check | python3 -I -c 'import json,sys; print(json.load(sys.stdin)["status"])')" = ok ] ||
  fail "/health-check is not ok"
ok "/health-check is ok through Caddy"
sign_in http://localhost

step "INS1 what the running containers publish"
listening="$(docker ps --filter "label=com.docker.compose.project=$PROJECT" --format '{{.Label "com.docker.compose.service"}} {{.Ports}}')"
echo "$listening"
if grep -v '^caddy ' <<<"$listening" | grep -q -- '->'; then fail "a service other than caddy publishes a port"; fi
ok "only caddy publishes ports"

step "Data to find again"
admin_id="$(psql_value "$ADMIN_ID_SQL")"
[ -n "$admin_id" ] || fail "no administrator row"
marker="smoke-vault-$(openssl rand -hex 8)"
ref="$(vault_rpc "
    {:ok, %{ref: ref}} = DiskVault.put(scope, \"$marker\", %{name: \"smoke.txt\", media_type: \"text/plain\", area: \"smoke\", visibility: \"public\"})
    IO.puts(ref)")"
[[ "$ref" == vault_* ]] || fail "the vault did not store the file: $ref"
ok "administrator $admin_id and vault file $ref"

step "INS3 INS4 recreate the containers, now with a domain and without the admin variables"
compose down --timeout 30
if [ -n "$FROM_DIR" ]; then
  echo "INS7 moving to the files of this directory and the image $IMAGE"
  cp "$DEPLOY_DIR/docker-compose.yml" "$DEPLOY_DIR/Caddyfile" "$WORK/"
  IMAGE_REPO="${IMAGE%:*}"
  IMAGE_TAG="${IMAGE##*:}"
fi
ADMIN_PASSWORD_IN_ENV=""
write_env "https://$DOMAIN"
up
running "$IMAGE"
compose exec -T caddy cat /data/caddy/pki/authorities/local/root.crt >"$WORK/ca.crt"
# the certificate is issued in the background, seconds after Caddy starts
for attempt in $(seq 30); do
  request --cacert "$WORK/ca.crt" --output /dev/null "https://$DOMAIN/health-check" 2>/dev/null && break
  [ "$attempt" -lt 30 ] || fail "no HTTPS answer from https://$DOMAIN"
  sleep 1
done
[ "$(status_of --cacert "$WORK/ca.crt" "https://$DOMAIN/health-check")" = 200 ] || fail "HTTPS health check"
redirect="$(request --output /dev/null --write-out '%{http_code} %{redirect_url}' "http://$DOMAIN/log-in")"
[[ "$redirect" == "308 https://$DOMAIN/log-in" ]] || fail "http does not redirect to https: $redirect"
ok "HTTPS answers and http redirects there"

[ "$(psql_value "$ADMIN_ID_SQL")" = "$admin_id" ] || fail "the database was not kept"
ok "INS4 the database was kept"
found="$(vault_rpc "
    case DiskVault.get(scope, \"$ref\") do
      %{content: content} -> IO.puts(content)
      nil -> IO.puts(\"no such file\")
    end")"
[ "$found" = "$marker" ] || fail "the vault file was not kept: $found"
ok "INS4 the vault file was kept and opens with the same key"
# the admin variables are gone: only the account kept in the database can sign in
sign_in "https://$DOMAIN" --cacert "$WORK/ca.crt"
[ "$(socket_status "https://$DOMAIN" "https://$DOMAIN" --cacert "$WORK/ca.crt")" = 101 ] ||
  fail "the LiveView socket is refused from the public address"
[ "$(socket_status "https://$DOMAIN" "https://other.example.com" --cacert "$WORK/ca.crt")" = 403 ] ||
  fail "the LiveView socket accepts another origin"
ok "LiveView socket: 101 from the public address, 403 from another"

compose up --detach --force-recreate --wait --wait-timeout 300 caddy
[ "$(compose exec -T caddy cat /data/caddy/pki/authorities/local/root.crt)" = "$(cat "$WORK/ca.crt")" ] ||
  fail "the certificates of Caddy were not kept"
ok "INS4 the certificates were kept"

# ML3: the production image sends through an SMTP server with STARTTLS, trusting the authority of the system.
# The server is on this machine; its authority takes the place of the system's ones in the application container.
step "ML3 the production image sends a mail over an encrypted connection"
openssl req -x509 -newkey rsa:2048 -nodes -days 2 -subj /CN=tejente-smoke-ca \
  -addext basicConstraints=critical,CA:TRUE -addext keyUsage=critical,keyCertSign \
  -keyout "$WORK/smtp-ca.key" -out "$WORK/smtp-ca.pem" 2>/dev/null
openssl req -newkey rsa:2048 -nodes -subj /CN=host.docker.internal \
  -keyout "$WORK/smtp.key" -out "$WORK/smtp.csr" 2>/dev/null
printf 'subjectAltName=DNS:host.docker.internal\nextendedKeyUsage=serverAuth\n' >"$WORK/smtp.ext"
openssl x509 -req -days 2 -in "$WORK/smtp.csr" -CA "$WORK/smtp-ca.pem" -CAkey "$WORK/smtp-ca.key" \
  -CAcreateserial -extfile "$WORK/smtp.ext" -out "$WORK/smtp.pem" 2>/dev/null
chmod 644 "$WORK/smtp-ca.pem"
python3 -I "$DEPLOY_DIR/smtp_sink.py" "$WORK/smtp.pem" "$WORK/smtp.key" "$WORK/smtp.port" "$WORK/smtp.log" &
SINK=$!
for attempt in $(seq 50); do
  [ ! -s "$WORK/smtp.port" ] || break
  [ "$attempt" -lt 50 ] || fail "the test SMTP server did not start"
  sleep 0.2
done
cat >"$WORK/smtp.yml" <<SMTP
services:
  app:
    extra_hosts: ["host.docker.internal:host-gateway"]
    volumes: ["$WORK/smtp-ca.pem:/etc/ssl/certs/ca-certificates.crt:ro"]
SMTP
FILES+=(-f "$WORK/smtp.yml")
SMTP_PASSWORD="smtp-$(openssl rand -hex 12)"
{
  echo "TEJENTE_SMTP_HOST=host.docker.internal"
  echo "TEJENTE_SMTP_PORT=$(cat "$WORK/smtp.port")"
  echo "TEJENTE_SMTP_USERNAME=smoke"
  echo "TEJENTE_SMTP_PASSWORD=$SMTP_PASSWORD"
  echo "TEJENTE_MAIL_FROM='Tejente <smoke@example.com>'"
} >>"$WORK/.env"
up
running "$IMAGE"
answer="$(compose exec -T app /app/bin/tejente rpc '
  IO.puts(inspect(TejenteWeb.Mail.deliver(%{to: "smoke-to@example.com", subject: "Smoke", text: "hola", html: "<p>hola</p>"})))')"
[ "$answer" = ":ok" ] || fail "the mail was not sent: $answer $(cat "$WORK/smtp.log" 2>/dev/null)"
grep -q '^clear STARTTLS' "$WORK/smtp.log" || fail "the application did not ask for STARTTLS"
if grep -qE '^clear (AUTH|MAIL|RCPT|DATA)' "$WORK/smtp.log"; then fail "something went in clear"; fi
for command in AUTH "MAIL FROM: <smoke@example.com>" "RCPT TO: <smoke-to@example.com>" DATA "Subject: Smoke"; do
  grep -qF "tls $command" "$WORK/smtp.log" || fail "the server did not receive: $command"
done
ok "a mail with user and password, all of it encrypted:"
grep -E '^tls (MAIL|RCPT|Subject|From|To)|^clear ' "$WORK/smtp.log" | sed 's/^/     /'
# to a file and not a pipe: `grep -q` leaves at the first match, and under pipefail the SIGPIPE of the writer
# would make the check pass with the password there
compose logs --no-color app >"$WORK/app.log"
[ -s "$WORK/app.log" ] || fail "the log of the application could not be read"
if grep -qF "$SMTP_PASSWORD" "$WORK/app.log"; then fail "the password is in the log"; fi
ok "the password is not in the log of the application"

step "All checks passed"
