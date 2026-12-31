#!/usr/bin/env bash
# Tests of deploy/tejente with a stand-in for `docker`. The round trip of the values of .env is checked with the
# real `docker compose config`, which needs no daemon. Nothing outside a temporary directory is written.
#   deploy/tejente_test.sh
set -euo pipefail
DEPLOY_DIR="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source-path=SCRIPTDIR source=test_helpers.sh
. "$DEPLOY_DIR/test_helpers.sh"
WORK="$(mktemp -d)"
trap 'rm -rf "${WORK:?}"' EXIT
REAL_DOCKER="$(command -v docker)"
SHELL_UNDER_TEST="${SHELL_UNDER_TEST:-$(command -v dash || command -v sh)}"

tool_path "$WORK/bin"
docker_stub "$WORK/bin" "$WORK"
# an installation holds the files of a release
"$DEPLOY_DIR/release_assets.sh" v9.8.7 "$WORK/release"
HOME_DIR="$WORK/opt/tejente"
ENV_FILE="$HOME_DIR/.env"
ALL_OUTPUT="$WORK/all_output"
: >"$ALL_OUTPUT"

# waits until a background command got where the test wants it; long enough for a loaded machine
wait_for() {
  for _ in $(seq 600); do
    [ ! -s "$1" ] || return 0
    sleep 0.1
  done
}
fresh() {
  rm -rf "${WORK:?}/opt"
  rm -f "${WORK:?}"/{calls,volumes,config_status,config_output,up_status,up_output,rpc_output,stall,holding}
  : >"$WORK/calls"
  mkdir -p "$HOME_DIR"
  cp "$WORK/release/docker-compose.yml" "$WORK/release/Caddyfile" "$WORK/release/env.example" "$HOME_DIR/"
}
# runs the command; sets OUT and STATUS. run [VAR=value ...] -- arguments
run() {
  local vars=()
  while [ $# -gt 0 ] && [ "$1" != -- ]; do vars+=("$1"); shift; done
  [ $# -gt 0 ] && shift
  STATUS=0
  OUT="$(env -i PATH="$WORK/bin" HOME="$WORK" TEJENTE_HOME="$HOME_DIR" "${vars[@]}" \
    "$SHELL_UNDER_TEST" "$DEPLOY_DIR/tejente" "$@" 2>&1 </dev/null)" || STATUS=$?
  printf '%s\n' "$OUT" >>"$ALL_OUTPUT"
}
# like run, with a text on stdin: run_stdin <text> arguments
run_stdin() {
  local text="$1"
  shift
  STATUS=0
  OUT="$(printf '%s' "$text" | env -i PATH="$WORK/bin" HOME="$WORK" TEJENTE_HOME="$HOME_DIR" \
    "$SHELL_UNDER_TEST" "$DEPLOY_DIR/tejente" "$@" 2>&1)" || STATUS=$?
  printf '%s\n' "$OUT" >>"$ALL_OUTPUT"
}

# shellcheck disable=SC2016  # literal characters that compose would alter
PASSWORD='p4ss $word #x '\''q'\'' "d" \n ${HOME} $$ end'
# shellcheck disable=SC2016
KEY='sk-or-$abc#def'
URL=https://tejente.localhost
unattended() {
  run TEJENTE_PUBLIC_URL="$URL" TEJENTE_ADMIN_EMAIL=owner@example.com \
    TEJENTE_ADMIN_PASSWORD="$PASSWORD" OPENROUTER_API_KEY="$KEY" "$@" -- install --unattended
}
# the variable the application would get, by the real compose: compose_value <name>
compose_value() {
  env -i PATH="$PATH" HOME="$HOME" "$REAL_DOCKER" compose --project-directory "$HOME_DIR" \
    --env-file "$ENV_FILE" -f "$HOME_DIR/docker-compose.yml" config --format json |
    python3 -I -c 'import json,sys
env = json.load(sys.stdin)["services"]["app"]["environment"]
sys.stdout.write((env.get(sys.argv[1]) or "").replace("$$", "$"))' "$1"
}
secret_of() { sed -n "s/^$1='\(.*\)'\$/\1/p" "$ENV_FILE" 2>/dev/null || true; }
written() { if [ -e "$ENV_FILE" ]; then echo written; fi; }
unchanged() { cmp -s "$WORK/first.env" "$ENV_FILE" && echo same || echo changed; }

echo "== the pull of the images is quiet"
fresh
printf ' app Pulling \n 4f4fb700ef54 Downloading [==>  ]  1MB/9MB\n app Pulled \n' >"$WORK/up_output"
unattended
check "FL13 an install that goes well shows no line of the pull" "$STATUS:$(grep -c -e Pull -e Downloading <<<"$OUT")" 0:0
contains "  and says what it is doing" "$OUT" "downloads the images"
fresh
printf ' app Pulling \n error: manifest unknown \n' >"$WORK/up_output"
echo 1 >"$WORK/up_status"
unattended
check "  one that fails stops" "$STATUS" 1
contains "  and shows why" "$OUT" "manifest unknown"
rm -f "$WORK/up_output" "$WORK/up_status"
echo "== install, unattended"
fresh
unattended
check "install succeeds" "$STATUS" 0
[ "$STATUS" = 0 ] || echo "$OUT"
check ".env is readable only by its owner" "$(stat -c %a "$ENV_FILE" 2>/dev/null || true)" 600
check "the database password is 48 hex characters" \
  "$(secret_of POSTGRES_PASSWORD | grep -cE '^[0-9a-f]{48}$' || true)" 1
check "the secret key base is long enough" "$(secret_of SECRET_KEY_BASE | grep -cE '^[0-9a-f]{128}$' || true)" 1
check "the vault key is 32 bytes" "$(secret_of TEJENTE_VAULT_KEY | base64 -d | wc -c)" 32
check "the password reaches compose as typed" "$(compose_value TEJENTE_ADMIN_PASSWORD)" "$PASSWORD"
check "the provider key reaches compose as typed" "$(compose_value OPENROUTER_API_KEY)" "$KEY"
check "without mail OAuth stays off" "$(compose_value TEJENTE_OAUTH_NETWORKS)" ""
# ML9: a mail under way when the application stops has 40 s; Docker would kill it after 10
check "a stop gives the application time to send" "$(env -i PATH="$PATH" HOME="$HOME" "$REAL_DOCKER" compose \
  --project-directory "$HOME_DIR" --env-file "$ENV_FILE" -f "$HOME_DIR/docker-compose.yml" config --format json |
  python3 -I -c 'import json,sys; print(json.load(sys.stdin)["services"]["app"].get("stop_grace_period",""))')" 45s
contains "the services are started and waited for" "$(cat "$WORK/calls")" "up --detach --wait"
contains "it prints the address" "$OUT" "https://tejente.localhost/log-in"
contains "it says to keep the vault key outside the server" "$OUT" "outside this server"
contains "it explains the administrator account" "$OUT" "not your everyday e-mail"
for name in POSTGRES_PASSWORD SECRET_KEY_BASE TEJENTE_VAULT_KEY; do
  lacks "the generated $name is not printed" "$OUT" "$(secret_of "$name")"
done
FIRST_SECRETS=("$(secret_of POSTGRES_PASSWORD)" "$(secret_of SECRET_KEY_BASE)" "$(secret_of TEJENTE_VAULT_KEY)")

echo "== a second run keeps .env byte for byte"
cp "$ENV_FILE" "$WORK/first.env"
: >"$WORK/calls"
printf 'tejente-prod_pgdata\ntejente-prod_vault\n' >"$WORK/volumes"
unattended
check "the second run succeeds" "$STATUS" 0
check ".env is unchanged" "$(unchanged)" same
contains "and starts what is there" "$(cat "$WORK/calls")" "up --detach --wait"
printf '\n# mine\nTEJENTE_JOBS_INTERVAL=5 # kept\n' >>"$ENV_FILE"
cp "$ENV_FILE" "$WORK/first.env"
run -- install --unattended
check "a run without any variable succeeds" "$STATUS" 0
check "and keeps hand edits" "$(unchanged)" same

echo "== what install refuses"
fresh
echo tejente-prod_pgdata >"$WORK/volumes"
unattended
check "data of an earlier installation without .env gets no new secrets" "$STATUS:$(written)" "1:"
contains "and says what to restore" "$OUT" "Restore"
# refused <name> <password> <key> <url>
refused() {
  local keep_password="$PASSWORD" keep_key="$KEY"
  fresh
  PASSWORD="$2" KEY="$3" URL="$4"
  unattended
  check "refused: $1" "$STATUS:$(written)" "1:"
  PASSWORD="$keep_password" KEY="$keep_key" URL=https://tejente.localhost
}
good_url=https://tejente.localhost
refused "a short password" short "$KEY" "$good_url"
refused "a password over 72 bytes" "$(printf 'x%.0s' $(seq 73))" "$KEY" "$good_url"
refused "a password that starts with a space" " leading space is here" "$KEY" "$good_url"
refused "a password with a line break" "$(printf 'two\nlines of password')" "$KEY" "$good_url"
# shellcheck disable=SC1003
refused "a password that ends with a backslash" 'ends with a backslash \' "$KEY" "$good_url"
refused "a password with a backslash before a quote" "has \\' inside it" "$KEY" "$good_url"
refused "an empty provider key" "$PASSWORD" "" "$good_url"
refused "a key with a carriage return" "$PASSWORD" "$(printf 'a\rb')" "$good_url"
refused "http on a domain" "$PASSWORD" "$KEY" http://tejente.example.com
refused "an address with a path" "$PASSWORD" "$KEY" https://tejente.example.com/x
refused "a bare IP address" "$PASSWORD" "$KEY" https://10.0.0.1
refused "no address" "$PASSWORD" "$KEY" ""
fresh
run TEJENTE_PUBLIC_URL=https://tejente.localhost -- install --unattended
check "unattended without the required variables" "$STATUS:$(written)" "1:"
contains "names the one that is missing" "$OUT" "TEJENTE_ADMIN_EMAIL"
fresh
unattended RESEND_API_KEY=re_123
check "a mail key without a sender is refused" "$STATUS:$(written)" "1:"
fresh
STATUS=0
OUT="$(env -i PATH="$WORK/bin" HOME="$WORK" TEJENTE_HOME="$HOME_DIR" \
  "$(command -v setsid)" -w "$SHELL_UNDER_TEST" "$DEPLOY_DIR/tejente" install 2>&1 </dev/null)" || STATUS=$?
check "without a terminal and without --unattended it stops" "$STATUS:$(written)" "1:"
contains "and says so" "$OUT" "--unattended"
fresh
echo 1.2.0 >"$WORK/compose_version"
unattended
check "an old Compose is refused" "$STATUS" 1
contains "with the version needed" "$OUT" "2.24.0"
rm -f "${WORK:?}/compose_version"
fresh
echo 1 >"$WORK/up_status"
unattended
check "a start that does not get healthy fails" "$STATUS" 1
contains "and points to the logs" "$OUT" "tejente logs"
check "keeping .env for the next try" "$(stat -c %a "$ENV_FILE" 2>/dev/null || true)" 600

echo "== mail and OAuth"
fresh
unattended RESEND_API_KEY=re_secret123 TEJENTE_MAIL_FROM='Tejente <red@example.com>'
check "install with mail" "$STATUS" 0
check "with Resend OAuth is on for every network" "$(compose_value TEJENTE_OAUTH_NETWORKS)" "*"
check "the sender arrives whole" "$(compose_value TEJENTE_MAIL_FROM)" "Tejente <red@example.com>"
fresh
unattended RESEND_API_KEY=re_secret123 TEJENTE_MAIL_FROM=red@example.com TEJENTE_OAUTH_NETWORKS=one,two
check "a value already given is kept" "$(compose_value TEJENTE_OAUTH_NETWORKS)" "one,two"
fresh
unattended
run_stdin re_later123 config set RESEND_API_KEY --stdin
check "config set of the key alone" "$STATUS" 0
contains "warns that the sender is missing" "$OUT" "TEJENTE_MAIL_FROM"
check "and does not turn OAuth on yet" "$(compose_value TEJENTE_OAUTH_NETWORKS)" ""
run -- config validate
check "validate refuses half of the mail pair" "$STATUS" 1
: >"$WORK/calls"
run -- restart
check "restart refuses it too" "$STATUS:$(grep -c ' up ' "$WORK/calls" || true)" "1:0"
run -- config set TEJENTE_MAIL_FROM red@example.com
check "config set of the sender" "$STATUS" 0
check "completes Resend and turns OAuth on" "$(compose_value TEJENTE_OAUTH_NETWORKS)" "*"
run -- config set TEJENTE_OAUTH_NETWORKS one
run_stdin re_other456 config set RESEND_API_KEY --stdin
check "a value set by the person is kept" "$(compose_value TEJENTE_OAUTH_NETWORKS)" one

echo "== mail over SMTP"
# shellcheck disable=SC2016
SMTP_PASSWORD='smtp $ecret #pass'
fresh
unattended TEJENTE_SMTP_HOST=smtp.example.com TEJENTE_SMTP_PORT=465 TEJENTE_SMTP_USERNAME=red@example.com \
  TEJENTE_SMTP_PASSWORD="$SMTP_PASSWORD" TEJENTE_MAIL_FROM='Tejente <red@example.com>'
check "unattended install with SMTP" "$STATUS" 0
check "the server arrives" "$(compose_value TEJENTE_SMTP_HOST)" smtp.example.com
check "and the port" "$(compose_value TEJENTE_SMTP_PORT)" 465
check "the password arrives whole" "$(compose_value TEJENTE_SMTP_PASSWORD)" "$SMTP_PASSWORD"
check "with SMTP OAuth is on for every network" "$(compose_value TEJENTE_OAUTH_NETWORKS)" "*"
lacks "the install does not print the password" "$OUT" "$SMTP_PASSWORD"
run -- config show
contains "config show hides the password" "$OUT" "TEJENTE_SMTP_PASSWORD=(set, hidden)"
contains "and shows the server" "$OUT" "TEJENTE_SMTP_HOST=smtp.example.com"
lacks "without printing it" "$OUT" "$SMTP_PASSWORD"
run -- config validate
check "validate accepts SMTP" "$STATUS" 0
lacks "and does not print the password" "$OUT" "$SMTP_PASSWORD"
run -- config set TEJENTE_MAIL_ALLOW_PRIVATE true
check "the mail of the networks may be let into the internal network" "$STATUS" 0
run -- config show
contains "which is no secret" "$OUT" "TEJENTE_MAIL_ALLOW_PRIVATE=true"
run_stdin re_other123 config set RESEND_API_KEY --stdin
check "config set refuses a second provider" "$STATUS" 1
contains "naming the one that is set" "$OUT" "TEJENTE_SMTP_HOST"
check "and writes nothing" "$(compose_value RESEND_API_KEY)" ""
run -- config set TEJENTE_SMTP_PORT 70000
check "a port that is not one is refused" "$STATUS:$(compose_value TEJENTE_SMTP_PORT)" "1:465"
run -- config set TEJENTE_SMTP_TLS none
check "a way of encrypting that is not one is refused" "$STATUS" 1
run -- config set TEJENTE_SMTP_HOST smtp://smtp.example.com
check "a server with a scheme is refused" "$STATUS:$(compose_value TEJENTE_SMTP_HOST)" "1:smtp.example.com"
run -- config set TEJENTE_SMTP_PASSWORD typed-as-argument
check "the password is not taken as an argument" "$STATUS" 1
run -- config set TEJENTE_SMTP_PASSWORD --clear
contains "half a login is warned" "$OUT" "TEJENTE_SMTP_USERNAME"
run -- config validate
check "and validate refuses it" "$STATUS" 1
run_stdin smtp-new-s3cret config set TEJENTE_SMTP_PASSWORD --stdin
check "config set of the password" "$STATUS:$(compose_value TEJENTE_SMTP_PASSWORD)" "0:smtp-new-s3cret"
lacks "without printing it" "$OUT" smtp-new-s3cret
run -- config set TEJENTE_SMTP_HOST --clear
contains "clearing the server alone is warned" "$OUT" "TEJENTE_SMTP_HOST is empty"
run -- config validate
check "and validate refuses it" "$STATUS" 1
for name in TEJENTE_SMTP_PORT TEJENTE_SMTP_USERNAME TEJENTE_SMTP_PASSWORD; do
  run -- config set "$name" --clear
done
run_stdin re_change123 config set RESEND_API_KEY --stdin
check "after clearing SMTP, Resend can be set" "$STATUS" 0
run -- config validate
check "and is valid" "$STATUS" 0
run -- config set TEJENTE_SMTP_HOST smtp.example.com
check "with Resend set, SMTP is refused" "$STATUS:$(compose_value TEJENTE_SMTP_HOST)" "1:"

# the sender as the application takes it: an address, or a name and the address between < and >
for sender in 'Tejente red@example.com' 'red@example.com>' 'Tejente <red at example.com>' 'a@x.es, b@x.es' \
  '<a@x.es>c>'; do
  fresh
  unattended TEJENTE_SMTP_HOST=smtp.example.com TEJENTE_MAIL_FROM="$sender"
  check "unattended SMTP refuses the sender $sender" "$STATUS:$(written)" "1:"
  contains "  naming it" "$OUT" "TEJENTE_MAIL_FROM"
done
for sender in red@example.com 'Tejente, SL <red+1@mail.example.com>' '<red@example.com>'; do
  fresh
  unattended TEJENTE_SMTP_HOST=smtp.example.com TEJENTE_MAIL_FROM="$sender"
  check "unattended SMTP takes the sender $sender" "$STATUS" 0
done
run -- config set TEJENTE_MAIL_FROM 'Tejente red@example.com'
check "config set refuses that sender with SMTP" "$STATUS:$(compose_value TEJENTE_MAIL_FROM)" "1:<red@example.com>"
sed -i.bak "s/^TEJENTE_MAIL_FROM=.*/TEJENTE_MAIL_FROM='Tejente red@example.com'/" "$ENV_FILE"
rm -f "$ENV_FILE.bak"
run -- config validate
check "validate refuses it too" "$STATUS" 1
contains "naming it" "$OUT" "TEJENTE_MAIL_FROM"

fresh
STATUS=0
answers="$(printf '%s\t%s\n' \
  "Domain" localhost \
  "Administrator e-mail:" owner@example.com \
  "Administrator password" typed-password-4 \
  "again" typed-password-4 \
  "OpenRouter API key" sk-or-typed4 \
  "Mail:" smtp \
  "SMTP server" smtp.example.com \
  "SMTP port" '' \
  "SMTP user" '' \
  "Sender" 'Tejente red@example.com' \
  "Sender" 'Tejente <red@example.com>')"
OUT="$(on_tty "$answers" env -i PATH="$WORK/bin" HOME="$WORK" TEJENTE_HOME="$HOME_DIR" \
  "$SHELL_UNDER_TEST" "$DEPLOY_DIR/tejente" install 2>&1)" || STATUS=$?
printf '%s\n' "$OUT" >>"$ALL_OUTPUT"
check "install asks for the sender again" "$STATUS" 0
check "  and keeps the good one" "$(compose_value TEJENTE_MAIL_FROM 2>/dev/null)" 'Tejente <red@example.com>'

fresh
unattended RESEND_API_KEY=re_secret123 TEJENTE_SMTP_HOST=smtp.example.com TEJENTE_MAIL_FROM=red@example.com
check "unattended with both providers is refused" "$STATUS:$(written)" "1:"
contains "and says so" "$OUT" "one provider"
fresh
unattended TEJENTE_SMTP_HOST=smtp.example.com
check "unattended SMTP without a sender is refused" "$STATUS:$(written)" "1:"
contains "naming it" "$OUT" "TEJENTE_MAIL_FROM"
fresh
unattended TEJENTE_SMTP_PORT=465 TEJENTE_MAIL_FROM=red@example.com
check "unattended SMTP without a server is refused" "$STATUS:$(written)" "1:"
contains "naming it" "$OUT" "TEJENTE_SMTP_HOST"
fresh
unattended TEJENTE_SMTP_HOST=smtp.example.com TEJENTE_SMTP_PASSWORD="$SMTP_PASSWORD" TEJENTE_MAIL_FROM=red@example.com
check "unattended SMTP with a password and no user is refused" "$STATUS:$(written)" "1:"
contains "naming it" "$OUT" "TEJENTE_SMTP_USERNAME"
lacks "without the password" "$OUT" "$SMTP_PASSWORD"
fresh
unattended TEJENTE_SMTP_HOST=relay.example.com TEJENTE_MAIL_FROM=red@example.com
check "a relay with no user installs" "$STATUS" 0

fresh
STATUS=0
answers="$(printf '%s\t%s\n' \
  "Domain" localhost \
  "Administrator e-mail:" owner@example.com \
  "Administrator password" typed-password-3 \
  "again" typed-password-3 \
  "OpenRouter API key" sk-or-typed3 \
  "Mail:" smtp \
  "SMTP server" smtp.example.com \
  "SMTP port" '' \
  "SMTP user" red@example.com \
  "SMTP password" typed-smtp-s3cret \
  "Sender" red@example.com)"
OUT="$(on_tty "$answers" env -i PATH="$WORK/bin" HOME="$WORK" TEJENTE_HOME="$HOME_DIR" \
  "$SHELL_UNDER_TEST" "$DEPLOY_DIR/tejente" install 2>&1)" || STATUS=$?
printf '%s\n' "$OUT" >>"$ALL_OUTPUT"
check "install asks for SMTP and succeeds" "$STATUS" 0
[ "$STATUS" = 0 ] || echo "$OUT"
check "  the password is kept" "$(compose_value TEJENTE_SMTP_PASSWORD 2>/dev/null)" typed-smtp-s3cret
check "  no port, so the application takes 587" "$(compose_value TEJENTE_SMTP_PORT 2>/dev/null)" ""
lacks "  and the password is typed without echo" "$OUT" typed-smtp-s3cret

echo "== config set"
fresh
unattended
cp "$ENV_FILE" "$WORK/first.env"
for name in TEJENTE_VAULT_KEY TEJENTE_EMBEDDING_MODEL TEJENTE_EMBEDDING_DIMENSIONS SECRET_KEY_BASE \
  EVENT_SECRET_KEY POSTGRES_PASSWORD; do
  run -- config set "$name" other
  check "$name is refused as an argument" "$STATUS" 1
  contains "$name: says it cannot change" "$OUT" "after the first start"
  run_stdin other config set "$name" --stdin
  check "$name is refused from stdin" "$STATUS" 1
done
for name in DATABASE_URL TEJENTE_VAULT_DIR PORT; do
  run -- config set "$name" other
  check "$name, set by the compose, is refused" "$STATUS" 1
done
check ".env was not touched" "$(unchanged)" same
run -- config set OPENROUTER_API_KEY sk-argument-secret
check "a secret given as an argument is refused" "$STATUS" 1
lacks "without repeating it" "$OUT" sk-argument-secret
run -- config set SOME_NEW_VARIABLE sk-argument-secret
check "an unknown variable counts as secret" "$STATUS" 1
run -- config set "OPENROUTER_API_KEY=sk-argument-secret"
check "name=value is refused" "$STATUS" 1
lacks "without repeating it either" "$OUT" sk-argument-secret
# shellcheck disable=SC2016
NEW='n3w$key#1it'\''s\d${X}'
run_stdin "$NEW" config set OPENROUTER_API_KEY --stdin
check "from stdin it is set" "$STATUS" 0
check "and arrives as typed" "$(compose_value OPENROUTER_API_KEY)" "$NEW"
check "the other lines are kept" "$(grep -v '^OPENROUTER_API_KEY=' "$ENV_FILE")" \
  "$(grep -v '^OPENROUTER_API_KEY=' "$WORK/first.env")"
check ".env stays private" "$(stat -c %a "$ENV_FILE")" 600
# no key has a space: it is something else that was pasted
run_stdin 'sudo tejente restart' config set OPENROUTER_API_KEY --stdin
check "FL12 a key with a space inside is refused" "$STATUS:$(compose_value OPENROUTER_API_KEY)" "1:$NEW"
contains "  saying why" "$OUT" "space"
run_stdin "$(printf 'sk-or-a\tb')" config set OPENROUTER_API_KEY --stdin
check "  a tab too" "$STATUS:$(compose_value OPENROUTER_API_KEY)" "1:$NEW"
run_stdin "$(printf 'one\ntwo')" config set OPENROUTER_API_KEY --stdin
check "a line break is refused" "$STATUS" 1
run_stdin '' config set OPENROUTER_API_KEY --stdin
check "a required value cannot be emptied" "$STATUS" 1
run_stdin short config set TEJENTE_ADMIN_PASSWORD --stdin
check "a short administrator password is refused" "$STATUS" 1
run -- config set TEJENTE_PUBLIC_URL https://other.example.com/path
check "an address with a path is refused" "$STATUS" 1
run -- config set TEJENTE_PUBLIC_URL http://other.example.com
check "plain http on a domain is refused" "$STATUS" 1
run -- config set TEJENTE_ADMIN_PASSWORD --clear
contains "clearing only one administrator variable warns" "$OUT" "both"
run -- config set TEJENTE_JOBS_INTERVAL 120
check "a setting that is not secret goes as an argument" "$STATUS" 0
check "and is written quoted" "$(grep '^TEJENTE_JOBS_INTERVAL=' "$ENV_FILE")" "TEJENTE_JOBS_INTERVAL='120'"

echo "== config show"
printf '%s\n' "SOME_UNKNOWN=unknown-s3cret" "TEJENTE_S3_SECRET_KEY = 's3-s3cret'" \
  'export TEJENTE_WEBHOOK_URL="https://x/hook-s3cret"' "MCP_SECRET_KEY_BASE: colon-s3cret" \
  "DATABASE_DIRECT_URL=ecto://u:url-s3cret@h/db" "base64tail-s3cret==" >>"$ENV_FILE"
run -- config show
check "show succeeds" "$STATUS" 0
contains "it shows the address" "$OUT" "TEJENTE_PUBLIC_URL=https://tejente.localhost"
contains "it names a hidden variable" "$OUT" "OPENROUTER_API_KEY=(set, hidden)"
contains "an unknown variable is hidden" "$OUT" "SOME_UNKNOWN=(set, hidden)"
for secret in unknown-s3cret s3-s3cret hook-s3cret colon-s3cret url-s3cret base64tail "$NEW" "$PASSWORD" \
  "$(secret_of POSTGRES_PASSWORD)" "$(secret_of SECRET_KEY_BASE)" "$(secret_of TEJENTE_VAULT_KEY)"; do
  lacks "show hides $(printf %q "$secret" | head -c 24)" "$OUT" "$secret"
done
run -- config
contains "config alone shows too" "$OUT" "TEJENTE_PUBLIC_URL="
printf '%s\n' "MULTI='first-s3cret" "TEJENTE_IMAGE=second-s3cret'" >>"$ENV_FILE"
run -- config show
check "a value over several lines is not interpreted" "$STATUS" 1
lacks "nor printed" "$OUT" second-s3cret

echo "== config validate"
fresh
unattended
run -- config validate
check "a fresh installation is valid" "$STATUS" 0
[ "$STATUS" = 0 ] || echo "$OUT"
chmod 644 "$ENV_FILE"
run -- config validate
check "an .env others can read is not valid" "$STATUS" 1
chmod 600 "$ENV_FILE"
echo 'level=warning msg="The \"w0rd-fragment\" variable is not set. Defaulting to a blank string."' \
  >"$WORK/config_output"
run -- config validate
check "a \$ outside single quotes is reported" "$STATUS" 1
lacks "without the fragment compose prints" "$OUT" w0rd-fragment
echo 'failed to read .env: line 3: unexpected character in variable name "p4rser-s3cret"' >"$WORK/config_output"
echo 1 >"$WORK/config_status"
run -- config validate
check "a file compose cannot read is not valid" "$STATUS" 1
lacks "without the parser's message" "$OUT" p4rser-s3cret
: >"$WORK/calls"
run -- start
check "nothing starts with it" "$STATUS:$(grep -c ' up ' "$WORK/calls" || true)" "1:0"
for arguments in stop status logs "admin owner@example.com"; do
  : >"$WORK/calls"
  # shellcheck disable=SC2086
  run -- $arguments
  check "$arguments: compose is not left to print what it cannot read" \
    "$STATUS:$(grep -cE ' (stop|ps|logs|exec)( |$)' "$WORK/calls" || true)" "1:0"
  lacks "  and its message is not shown" "$OUT" p4rser-s3cret
done
rm -f "${WORK:?}/config_output" "${WORK:?}/config_status"

echo "== the rest of the commands"
: >"$WORK/calls"
run SECRET_KEY_BASE=exported TEJENTE_TAG=exported COMPOSE_PROJECT_NAME=other -- start
check "start" "$STATUS" 0
lacks "variables of the shell do not reach compose" "$(cat "$WORK/compose_env")" exported
lacks "nor another project name" "$(cat "$WORK/compose_env")" COMPOSE_PROJECT_NAME
contains "start waits for health" "$(cat "$WORK/calls")" "up --detach --wait"
run -- stop
contains "stop" "$(cat "$WORK/calls")" " stop"
run -- restart
contains "restart recreates, so that .env is read again" "$(cat "$WORK/calls")" "--force-recreate"
: >"$WORK/calls"
run -- config restart
contains "config restart does the same" "$(cat "$WORK/calls")" "--force-recreate"
run -- status
contains "status" "$(cat "$WORK/calls")" " ps"
run -- logs
contains "logs are those of the application" "$(tail -n 1 "$WORK/calls")" "logs --tail 200 app"
run -- logs -f db
contains "or of another service" "$(tail -n 1 "$WORK/calls")" "logs --tail 200 -f db"
run -- logs other
check "and of nothing else" "$STATUS" 1
run -- admin second@example.com
check "admin promotes" "$STATUS" 0
call="$(grep ' exec ' "$WORK/calls" | tail -n 1)"
contains "in the running release" "$call" "exec -T app /app/bin/tejente rpc"
contains "the address travels encoded" "$call" "$(printf %s second@example.com | base64)"
lacks "not as text of the code" "$call" second@example.com
: >"$WORK/calls"
# shellcheck disable=SC2016
for bad in 'x@example.com")' 'a b@example.com' 'x@y@example.com' '#{1}@example.com' 'nobody' \
  "$(printf 'a@b.com\nx')" ''; do
  run -- admin "$bad"
  check "admin refuses $(printf %q "$bad")" "$STATUS:$(grep -c ' exec ' "$WORK/calls" || true)" "1:0"
done
run -- admin "o'brien+x@example.com"
check "an apostrophe is a valid address" "$STATUS" 0
echo "TEJENTE_ADMIN_ERROR No account with that e-mail." >"$WORK/rpc_output"
run -- admin nobody@example.com
check "an address without account fails" "$STATUS" 1
contains "with the reason" "$OUT" "No account with that e-mail."
run -- nonsense
check "an unknown command fails" "$STATUS" 1
run -- help
check "help" "$STATUS" 0

echo "== OAuth turned off on purpose"
fresh
unattended
check "without mail the variable is not written at all" "$(grep -c '^TEJENTE_OAUTH_NETWORKS=' "$ENV_FILE" || true)" 0
run -- config set TEJENTE_OAUTH_NETWORKS ''
check "it can be set to empty" "$STATUS" 0
run_stdin re_later789 config set RESEND_API_KEY --stdin
run -- config set TEJENTE_MAIL_FROM red@example.com
check "mail configured later does not turn OAuth on" "$(compose_value TEJENTE_OAUTH_NETWORKS)" ""
fresh
unattended
run_stdin re_later789 config set RESEND_API_KEY --stdin
run -- config set TEJENTE_MAIL_FROM red@example.com
check "with no choice made, mail configured later turns it on" "$(compose_value TEJENTE_OAUTH_NETWORKS)" "*"

echo "== COMPOSE_ variables"
fresh
unattended
cp "$ENV_FILE" "$WORK/first.env"
for name in COMPOSE_PROJECT_NAME COMPOSE_FILE COMPOSE_PROFILES; do
  run -- config set "$name" other
  check "config set refuses $name" "$STATUS" 1
  contains "  naming what it would do" "$OUT" "Compose"
  run_stdin other config set "$name" --stdin
  check "  from stdin too" "$STATUS" 1
done
check ".env was not touched" "$(unchanged)" same
fresh
unattended COMPOSE_PROJECT_NAME=other
check "unattended install refuses a COMPOSE_ variable" "$STATUS:$(written)" "1:"
contains "  naming it" "$OUT" "COMPOSE_PROJECT_NAME"

echo "== where the files are stored"
fresh
unattended
for name in TEJENTE_VAULT_BACKEND TEJENTE_S3_BUCKET TEJENTE_S3_PREFIX; do
  run -- config set "$name" s3
  check "$name can be set" "$STATUS" 0
  contains "  with the warning that files are not moved" "$OUT" "does not move the stored files"
  contains "  pointing to the guide" "$OUT" "docs/FILE_UPLOADS.md"
  contains "  and to copy before the restart" "$OUT" "before"
done

echo "== clearing a value"
fresh
unattended RESEND_API_KEY=re_secret123 TEJENTE_MAIL_FROM=red@example.com
cp "$ENV_FILE" "$WORK/first.env"
for name in OPENROUTER_API_KEY RESEND_API_KEY TEJENTE_ADMIN_PASSWORD SOME_UNKNOWN; do
  run_stdin '' config set "$name" --stdin
  check "empty input does not clear the secret $name" "$STATUS" 1
  lacks "  nor says it is set" "$OUT" "is set"
done
check ".env was not touched" "$(unchanged)" same
run -- config set RESEND_API_KEY --clear
check "--clear clears a secret" "$STATUS" 0
contains "  and says so" "$OUT" "RESEND_API_KEY is cleared"
run -- config set TEJENTE_MAIL_FROM --clear
check "and mail can be turned off" "$STATUS:$(compose_value RESEND_API_KEY):$(compose_value TEJENTE_MAIL_FROM)" "0::"
run -- config validate
check "  leaving a valid configuration" "$STATUS" 0
run -- config set OPENROUTER_API_KEY --clear
check "a required value cannot be cleared" "$STATUS" 1
run -- config set SECRET_KEY_BASE --clear
check "nor a protected one" "$STATUS" 1
run -- config set TEJENTE_OAUTH_NETWORKS ''
contains "a setting cleared by hand is reported as cleared" "$OUT" "TEJENTE_OAUTH_NETWORKS is cleared"

echo "== lines that cannot be altered safely"
fresh
unattended
cp "$ENV_FILE" "$WORK/good.env"
for line in "A='x' B=trailing-s3cret" 'A="x" B=trailing-s3cret'; do
  cp "$WORK/good.env" "$ENV_FILE"
  printf '%s\n' "$line" >>"$ENV_FILE"
  cp "$ENV_FILE" "$WORK/first.env"
  number="$(wc -l <"$ENV_FILE")"
  for arguments in "config set TEJENTE_JOBS_INTERVAL 5" "config set A --clear" "config show" "config validate"; do
    # shellcheck disable=SC2086
    run -- $arguments
    check "text after a quoted value: $arguments is refused" "$STATUS:$(unchanged)" "1:same"
    contains "  with the line number" "$OUT" "line $number "
    lacks "  without its content" "$OUT" trailing-s3cret
  done
done
cp "$WORK/good.env" "$ENV_FILE"
printf '%s\n' "A='x' # a comment" "B=\"y\"#another" >>"$ENV_FILE"
run -- config set TEJENTE_JOBS_INTERVAL 5
check "a comment after a quoted value is fine" "$STATUS" 0
for line in 'SOME_DOUBLE="ab\\"' "SOME_SINGLE='ab\\\\'" 'TEJENTE_MAIL_FROM="red@example.com\\"'; do
  cp "$WORK/good.env" "$ENV_FILE"
  printf '%s\n' "$line" >>"$ENV_FILE"
  for arguments in stop status; do
    run -- $arguments
    check "$arguments works with $line" "$STATUS" 0
  done
  run -- config set TEJENTE_JOBS_INTERVAL 5
  check "  and so does config set" "$STATUS" 0
done
cp "$WORK/good.env" "$ENV_FILE"
printf '%s\n' 'OPENROUTER_API_KEY="ab\\"' >>"$ENV_FILE"
run -- config validate
check "validate accepts a double quoted value that ends in a backslash" "$STATUS" 0
cp "$WORK/good.env" "$ENV_FILE"
mv "$ENV_FILE" "$HOME_DIR/elsewhere"
ln -s "$HOME_DIR/elsewhere" "$ENV_FILE"
cp "$HOME_DIR/elsewhere" "$WORK/first.env"
run -- config set TEJENTE_JOBS_INTERVAL 5
check "a symlinked .env is not altered" "$STATUS:$([ -L "$ENV_FILE" ] && echo link):$(unchanged)" "1:link:same"
contains "  saying that it is a link" "$OUT" "link"
run -- status
check "  and is still read" "$STATUS" 0
rm -f "${ENV_FILE:?}"
ln -s "$HOME_DIR/nowhere" "$ENV_FILE"
unattended
check "install does not replace a link that leads nowhere" "$STATUS:$([ -L "$ENV_FILE" ] && echo link)" "1:link"

# the lock, with flock and, where a server has none, without it
for flavour in flock no-flock; do
  echo "== one writer at a time ($flavour)"
  tool_path "$WORK/bin"
  [ "$flavour" = flock ] || rm -f "${WORK:?}/bin/flock"
  fresh
  unattended
  pids=()
  for number in 1 2 3 4 5 6; do
    env -i PATH="$WORK/bin" HOME="$WORK" TEJENTE_HOME="$HOME_DIR" \
      "$SHELL_UNDER_TEST" "$DEPLOY_DIR/tejente" config set "TEJENTE_S3_REGION_$number" --stdin \
      <<<"value$number" >>"$ALL_OUTPUT" 2>&1 &
    pids+=("$!")
  done
  failures=0
  for pid in "${pids[@]}"; do wait "$pid" || failures=$((failures + 1)); done
  check "six writers at once all succeed" "$failures" 0
  check "and none loses the value of another" "$(grep -c '^TEJENTE_S3_REGION_' "$ENV_FILE")" 6

  # a writer that stays inside the lock: an installer whose `docker volume ls` never returns
  cp "$ENV_FILE" "$WORK/good.env"
  fresh
  : >"$WORK/stall"
  env -i PATH="$WORK/bin" HOME="$WORK" TEJENTE_HOME="$HOME_DIR" TEJENTE_PUBLIC_URL="$URL" \
    TEJENTE_ADMIN_EMAIL=owner@example.com TEJENTE_ADMIN_PASSWORD="$PASSWORD" OPENROUTER_API_KEY="$KEY" \
    "$SHELL_UNDER_TEST" "$DEPLOY_DIR/tejente" install --unattended >>"$ALL_OUTPUT" 2>&1 &
  holder=$!
  wait_for "$WORK/holding"
  rm -f "${WORK:?}/stall"
  unattended TEJENTE_LOCK_SECONDS=2
  check "a second install does not write beside the first" "$STATUS:$(written)" "1:"
  contains "  saying why" "$OUT" "another"
  cp "$WORK/good.env" "$ENV_FILE"
  run TEJENTE_LOCK_SECONDS=2 -- config set TEJENTE_JOBS_INTERVAL 8
  check "a second writer gives up after a bounded time" "$STATUS" 1
  contains "  saying why" "$OUT" "another"
  # the writer and the program it was running, by their ids
  kill -9 "$holder" "$(cat "$WORK/holding" 2>/dev/null || echo "$holder")" 2>/dev/null || true
  wait "$holder" 2>/dev/null || true
  run TEJENTE_LOCK_SECONDS=2 -- config set TEJENTE_JOBS_INTERVAL 9
  check "a killed writer leaves no lock behind" "$STATUS" 0
  rm -f "${ENV_FILE:?}"
  unattended TEJENTE_LOCK_SECONDS=2
  check "  and a new install runs once the first is gone" "$STATUS:$(written)" "0:written"
done

echo "== the questions, on a terminal"
fresh
STATUS=0
# shellcheck disable=SC2016
TTY_PASSWORD='typed $ecret #1'
answers="$(printf '%s\t%s\n' \
  "Domain" tejente.example.com \
  "Administrator e-mail:" owner@example.com \
  "Administrator password" "$TTY_PASSWORD" \
  "again" "$TTY_PASSWORD" \
  "OpenRouter API key" sk-or-typed-s3cret \
  "Mail:" '')"
OUT="$(on_tty "$answers" env -i PATH="$WORK/bin" HOME="$WORK" TEJENTE_HOME="$HOME_DIR" \
  "$SHELL_UNDER_TEST" "$DEPLOY_DIR/tejente" install 2>&1)" || STATUS=$?
printf '%s\n' "$OUT" >>"$ALL_OUTPUT"
check "install asks and succeeds" "$STATUS" 0
[ "$STATUS" = 0 ] || echo "$OUT"
check "the typed password is in .env" "$(compose_value TEJENTE_ADMIN_PASSWORD 2>/dev/null)" "$TTY_PASSWORD"
check "the domain becomes https" "$(compose_value TEJENTE_PUBLIC_URL 2>/dev/null)" https://tejente.example.com
lacks "the password is typed without echo" "$OUT" "$TTY_PASSWORD"
lacks "and so is the key" "$OUT" sk-or-typed-s3cret
contains "the explanation comes before the question" "${OUT%%Administrator e-mail:*}" "not your everyday e-mail"
STATUS=0
OUT="$(on_tty "$(printf '%s\t%s\n' "New value" typed-on-tty-s3cret)" env -i PATH="$WORK/bin" HOME="$WORK" \
  TEJENTE_HOME="$HOME_DIR" "$SHELL_UNDER_TEST" "$DEPLOY_DIR/tejente" config set OPENROUTER_API_KEY 2>&1)" ||
  STATUS=$?
printf '%s\n' "$OUT" >>"$ALL_OUTPUT"
check "config set asks for a secret" "$STATUS" 0
check "and sets it" "$(compose_value OPENROUTER_API_KEY 2>/dev/null)" typed-on-tty-s3cret
lacks "without echo" "$OUT" typed-on-tty-s3cret
# on a loaded machine the answer may come before anything that follows the question
cp "$WORK/bin/stty" "$WORK/stty.shim"
# shellcheck disable=SC2016
printf '#!/bin/sh\n[ "$1" != -echo ] || sleep 1\nexec %s "$@"\n' "$(PATH=/usr/bin:/bin command -v stty)" >"$WORK/bin/stty"
OUT="$(on_tty "$(printf '%s\t%s\n' "New value" typed-early-s3cret)" env -i PATH="$WORK/bin" HOME="$WORK" \
  TEJENTE_HOME="$HOME_DIR" "$SHELL_UNDER_TEST" "$DEPLOY_DIR/tejente" config set OPENROUTER_API_KEY 2>&1)" || true
lacks "  also when the answer comes as soon as the question is seen" "$OUT" typed-early-s3cret
cp "$WORK/stty.shim" "$WORK/bin/stty"

fresh
STATUS=0
answers="$(printf '%s\t%s\n' \
  "Domain" localhost \
  "Administrator e-mail:" '' \
  "Administrator e-mail:" owner@example.com \
  "Administrator password" '' \
  "Administrator password" typed-password-2 \
  "again" typed-password-2 \
  "OpenRouter API key" sk-or-typed2 \
  "Mail:" resend \
  "Resend API key" re_typed \
  "Sender" '' \
  "Sender" red@example.com)"
OUT="$(on_tty "$answers" env -i PATH="$WORK/bin" HOME="$WORK" TEJENTE_HOME="$HOME_DIR" \
  "$SHELL_UNDER_TEST" "$DEPLOY_DIR/tejente" install 2>&1)" || STATUS=$?
check "an empty answer to a required question asks again" "$STATUS" 0
[ "$STATUS" = 0 ] || echo "$OUT"
check "  and the sender is kept" "$(compose_value TEJENTE_MAIL_FROM 2>/dev/null)" red@example.com
fresh
unattended TEJENTE_IMAGE="$(printf 'two\nlines')"
check "a value refused while writing fails the install" "$STATUS:$(written)" "1:"
check "  and leaves no half-written file" "$(find "$HOME_DIR" -name '.env*' | wc -l)" 0

fresh
unattended

# ── backup, restore, update and rollback (INS13-INS16) ──────────────────────────────────────────
STATE_FILES="dump_status tar_status check_status restore_status vault_status pull_status up_status db_status
  psql_status stall_restore app_state image sql
  restored_dump restored_vault.tar volumes"
reset_state() {
  local file
  for file in $STATE_FILES; do rm -rf "${WORK:?}/$file"; done
}
installed() {
  reset_state
  fresh
  unattended
  : >"$WORK/calls"
  rm -rf "${WORK:?}/vault"
  mkdir -p "$WORK/vault/net"
  echo sealed >"$WORK/vault/net/vault_abc.bin"
  printf 'tejente-prod_pgdata\ntejente-prod_vault\n' >"$WORK/volumes"
}
backups() { find "$HOME_DIR/backups" -type f 2>/dev/null | sort; }
the_backup() { backups | head -n 1; }
call_line() { grep -n -- "$1" "$WORK/calls" | head -n 1 | cut -d: -f1; }
app_state() { cat "$WORK/app_state" 2>/dev/null || echo running; }

echo "== backup"
installed
run -- backup
check "backup succeeds" "$STATUS" 0
[ "$STATUS" = 0 ] || echo "$OUT"
file="$(the_backup)"
check "one dated file" "$(backups | grep -cE '/tejente-backup-[0-9]{8}T[0-9]{6}Z\.tar$' || true)" 1
check "  readable only by its owner" "$(stat -c %a "$file")" 600
check "  in a private directory" "$(stat -c %a "$HOME_DIR/backups")" 700
check "  with its five members" "$(tar -tf "$file" | LC_ALL=C sort | tr '\n' ' ')" \
  "SHA256SUMS database.dump env manifest vault.tar "
mkdir -p "$WORK/opened" && tar -xf "$file" -C "$WORK/opened"
check "  .env as it is" "$(cmp -s "$WORK/opened/env" "$ENV_FILE" && echo same)" same
contains "  the version it was made with" "$(cat "$WORK/opened/manifest")" "version=v9.8.7"
contains "  the vault" "$(tar -tf "$WORK/opened/vault.tar")" "./net/vault_abc.bin"
check "  and checksums that hold" "$(cd "$WORK/opened" && sha256sum --check --quiet SHA256SUMS && echo good)" good
rm -rf "${WORK:?}/opened"
contains "it says the file has the keys" "$OUT" "keys"
contains "  and that a copy here dies with the server" "$OUT" "dies with"
lacks "it says nothing of a bucket" "$OUT" bucket
check "the application is stopped before the dump" \
  "$([ "$(call_line ' stop app')" -lt "$(call_line pg_dump)" ] && echo yes)" yes
contains "the copy is read back before it is good" "$(cat "$WORK/calls")" "--entrypoint pg_restore pgvector/pgvector:pg17 -f /dev/null"
check "and the application runs again" "$(app_state)" running
for name in POSTGRES_PASSWORD SECRET_KEY_BASE TEJENTE_VAULT_KEY; do
  lacks "backup does not print $name" "$OUT" "$(secret_of "$name")"
done

installed
mkdir -p "$WORK/elsewhere"
run -- backup "$WORK/elsewhere"
check "backup into a directory of one's choice" "$STATUS:$(find "$WORK/elsewhere" -name 'tejente-backup-*' | wc -l)" 0:1
rm -rf "${WORK:?}/elsewhere"

for failure in dump_status tar_status check_status; do
  installed
  echo 1 >"$WORK/$failure"
  run -- backup
  check "$failure: backup fails" "$STATUS" 1
  check "  leaving no file, whole or partial" "$(find "$HOME_DIR/backups" -mindepth 1 | wc -l)" 0
  check "  and the application running" "$(app_state)" running
done

installed
echo stopped >"$WORK/app_state"
run -- backup
check "backup of a stopped installation" "$STATUS" 0
check "  leaves the application stopped" "$(app_state)" stopped

# Ctrl-C reaches the whole process group, as here: the copy in progress dies and the command cleans up
installed
: >"$WORK/stall_dump"
rm -f "${WORK:?}/holding"
env -i PATH="$WORK/bin" HOME="$WORK" TEJENTE_HOME="$HOME_DIR" "$(command -v setsid)" "$SHELL_UNDER_TEST" \
  "$DEPLOY_DIR/tejente" backup >>"$ALL_OUTPUT" 2>&1 &
interrupted=$!
wait_for "$WORK/holding"
kill -TERM -- "-$interrupted" 2>/dev/null || true
STATUS=0
wait "$interrupted" || STATUS=$?
rm -f "${WORK:?}/stall_dump"
check "an interrupted backup fails" "$([ "$STATUS" != 0 ] && echo failed)" failed
check "  leaving no file behind" "$(find "$HOME_DIR/backups" -mindepth 1 | wc -l)" 0
check "  and the application running" "$(app_state)" running

installed
printf "TEJENTE_VAULT_BACKEND=s3\n" >>"$ENV_FILE"
run -- backup
contains "with S3 it says the bucket is not in the backup" "$OUT" "bucket is NOT in this backup"

echo "== restore"
installed
printf "TEJENTE_VAULT_BACKEND=s3\n" >>"$ENV_FILE"
run -- backup
cp "$ENV_FILE" "$WORK/backed.env"
cp "$(the_backup)" "$WORK/good.tar"
# a clean installation: its own secrets, and only the data of the first start
installed
own_password="$(secret_of POSTGRES_PASSWORD)"
cp "$ENV_FILE" "$WORK/own.env"
: >"$WORK/calls"
run -- restore "$WORK/good.tar"
check "without a terminal nor --yes it refuses" "$STATUS" 1
contains "  naming the flag" "$OUT" "--yes"
check "  and touches nothing" "$(cmp -s "$WORK/own.env" "$ENV_FILE" && echo same)$(grep -cE ' (stop|up)( |$)' "$WORK/calls" || true)" same0
run -- restore --yes "$WORK/good.tar"
check "restore with --yes succeeds" "$STATUS" 0
[ "$STATUS" = 0 ] || echo "$OUT"
check "  .env is that of the backup" "$(cmp -s "$WORK/backed.env" "$ENV_FILE" && echo same)" same
check "  readable only by its owner" "$(stat -c %a "$ENV_FILE")" 600
contains "  the database takes the password of the restored .env" "$(cat "$WORK/sql")" \
  "ALTER ROLE postgres PASSWORD '$(secret_of POSTGRES_PASSWORD)'"
check "  which is not the one the installation had" "$([ "$(secret_of POSTGRES_PASSWORD)" != "$own_password" ] && echo other)" other
contains "  the role of the application exists before the data" "$(cat "$WORK/sql")" "CREATE ROLE tejente_app"
contains "  and is granted" "$(cat "$WORK/sql")" "GRANT tejente_app TO postgres"
check "  the dump is loaded" "$(cat "$WORK/restored_dump")" "PGDMP of the stand-in"
contains "  and the vault" "$(tar -tf "$WORK/restored_vault.tar")" "./net/vault_abc.bin"
check "  the application stops first and starts at the end" \
  "$([ "$(call_line ' stop app')" -lt "$(call_line 'exec -T db pg_restore')" ] && app_state)" running
contains "  it says the bucket is not in the backup" "$OUT" "bucket is NOT in this backup"
lacks "  no password in the arguments of a program" "$(cat "$WORK/argv")" "$(secret_of POSTGRES_PASSWORD)"
lacks "  nor in the output" "$OUT" "$(secret_of POSTGRES_PASSWORD)"
check "  the .env it had is kept" "$(cmp -s "$WORK/own.env" "$ENV_FILE.before-restore" && echo same)" same
check "  readable only by its owner" "$(stat -c %a "$ENV_FILE.before-restore")" 600
run -- restore --yes "$WORK/good.tar"
check "  and a second run does not overwrite it with the backup's" \
  "$(cmp -s "$WORK/own.env" "$ENV_FILE.before-restore" && echo same)" same

installed
STATUS=0
OUT="$(on_tty "$(printf '%s\t%s\n' 'Type yes' no)" env -i PATH="$WORK/bin" HOME="$WORK" TEJENTE_HOME="$HOME_DIR" \
  "$SHELL_UNDER_TEST" "$DEPLOY_DIR/tejente" restore "$WORK/good.tar" 2>&1)" || STATUS=$?
check "on a terminal, another answer than yes changes nothing" "$STATUS:$(grep -c ' stop ' "$WORK/calls" || true)" 1:0
STATUS=0
OUT="$(on_tty "$(printf '%s\t%s\n' 'Type yes' yes)" env -i PATH="$WORK/bin" HOME="$WORK" TEJENTE_HOME="$HOME_DIR" \
  "$SHELL_UNDER_TEST" "$DEPLOY_DIR/tejente" restore "$WORK/good.tar" 2>&1)" || STATUS=$?
check "and yes restores" "$STATUS" 0
[ "$STATUS" = 0 ] || echo "$OUT"

# refused_file <name> <file> [message]: nothing is touched
refused_file() {
  installed
  cp "$ENV_FILE" "$WORK/own.env"
  run -- restore --yes "$2"
  check "refused: $1" "$STATUS" 1
  [ -z "${3:-}" ] || contains "  saying why" "$OUT" "$3"
  check "  before touching anything" \
    "$(cmp -s "$WORK/own.env" "$ENV_FILE" && echo same)$(grep -cE ' (stop|up|exec)( |$)' "$WORK/calls" || true)" same0
}
# rebuild <name>: packs $WORK/opened again, with checksums that hold
rebuild() {
  (cd "$WORK/opened" && sha256sum database.dump env manifest vault.tar >SHA256SUMS &&
    tar -cf "$WORK/$1" manifest env database.dump vault.tar SHA256SUMS)
}
opened() {
  rm -rf "${WORK:?}/opened"
  mkdir -p "$WORK/opened"
  tar -xf "$WORK/good.tar" -C "$WORK/opened"
}
refused_file "no such file" "$WORK/none.tar"
echo "not a tar" >"$WORK/bad.tar"
refused_file "not an archive" "$WORK/bad.tar"
head -c 3000 "$WORK/good.tar" >"$WORK/bad.tar"
refused_file "a truncated file" "$WORK/bad.tar"
opened
echo x >"$WORK/opened/extra"
(cd "$WORK/opened" && tar -cf "$WORK/bad.tar" manifest env database.dump vault.tar SHA256SUMS extra)
refused_file "a member that is not expected" "$WORK/bad.tar"
opened
(cd "$WORK/opened" && rm env && ln -s /etc/passwd env && tar -cf "$WORK/bad.tar" manifest env database.dump vault.tar SHA256SUMS)
refused_file "a link among the members" "$WORK/bad.tar"
opened
echo changed >>"$WORK/opened/database.dump"
(cd "$WORK/opened" && tar -cf "$WORK/bad.tar" manifest env database.dump vault.tar SHA256SUMS)
refused_file "a member that does not match its checksum" "$WORK/bad.tar"
opened
mkdir -p "$WORK/evil" && ln -sfn /etc "$WORK/evil/link"
tar -C "$WORK/evil" -cf "$WORK/opened/vault.tar" link
rebuild bad.tar
refused_file "a link inside the vault" "$WORK/bad.tar"
opened
echo x >"$WORK/outside"
tar -C "$WORK/evil" -P -cf "$WORK/opened/vault.tar" ../outside 2>/dev/null
rebuild bad.tar
refused_file "a path out of the vault" "$WORK/bad.tar"
opened
printf "A='unclosed\n" >>"$WORK/opened/env"
rebuild bad.tar
refused_file "an .env compose would not read the same" "$WORK/bad.tar"
opened
sed -i 's/^version=.*/version=v10.0.0/' "$WORK/opened/manifest"
rebuild bad.tar
refused_file "a backup of a newer version than the installation" "$WORK/bad.tar" "v10.0.0"
installed
echo 1 >"$WORK/check_status"
run -- restore --yes "$WORK/good.tar"
check "a dump that cannot be read is refused" "$STATUS:$(grep -c ' stop ' "$WORK/calls" || true)" 1:0

opened
# shellcheck disable=SC2016  # literal text of an .env, which must never run
printf '%s\n' 'EVIL=$(touch '"$WORK"'/evaluated)' >>"$WORK/opened/env"
rebuild hostile.tar
installed
run -- restore --yes "$WORK/hostile.tar"
check "the restored .env is never run as shell" "$STATUS:$([ -e "$WORK/evaluated" ] && echo evaluated)" 0:

for failure in restore_status vault_status up_status; do
  installed
  echo 1 >"$WORK/$failure"
  run -- restore --yes "$WORK/good.tar"
  check "$failure: restore fails" "$STATUS" 1
  [ "$failure" = up_status ] ||
    contains "  saying the data is partly replaced and what to do" "$OUT" "run the same restore again"
  [ "$failure" = up_status ] || check "  with the application left stopped" "$(app_state)" stopped
done

echo "== update"
"$DEPLOY_DIR/release_assets.sh" v9.9.0 "$WORK/next"
printf '\n# of v9.9.0\n' >>"$WORK/next/Caddyfile"
(cd "$WORK/next" && sha256sum Caddyfile docker-compose.yml env.example install.sh tejente >SHA256SUMS)
mkdir -p "$WORK/cmd"
installed_with_command() {
  installed
  cp "$DEPLOY_DIR/tejente" "$WORK/cmd/tejente"
  echo '# the installed one' >>"$WORK/cmd/tejente"
  chmod 755 "$WORK/cmd/tejente"
  : >"$WORK/calls"
}
upd() { run TEJENTE_BIN_DIR="$WORK/cmd" -- "$@"; }
same() { cmp -s "$1" "$2" && echo same || echo differs; }

installed_with_command
upd update --from "$WORK/next"
check "update succeeds" "$STATUS" 0
[ "$STATUS" = 0 ] || echo "$OUT"
for file in docker-compose.yml Caddyfile env.example; do
  check "  $file is of the new release" "$(same "$WORK/next/$file" "$HOME_DIR/$file")" same
done
check "  and the command" "$(same "$WORK/next/tejente" "$WORK/cmd/tejente")" same
check "  still executable" "$(stat -c %a "$WORK/cmd/tejente")" 755
check "  with a backup made first" "$(backups | wc -l)" 1
check "  before the services are recreated" \
  "$([ "$(call_line pg_dump)" -lt "$(call_line 'up --detach --wait')" ] && echo yes)" yes
contains "  the image is fetched" "$(cat "$WORK/calls")" "docker pull ghcr.io/tejente/tejente:v9.9.0"
check "  an unpinned .env stays unpinned" "$(grep -c "^TEJENTE_TAG=$" "$ENV_FILE")" 1
check "  the previous files are kept" "$(same "$WORK/release/docker-compose.yml" "$HOME_DIR/previous/docker-compose.yml")" same

# failed_update <name> <state file> <arguments>...: the previous version keeps running
failed_update() {
  local name="$1" file="$2"
  installed_with_command
  echo 1 >"$WORK/$file"
  shift 2
  upd "$@"
  check "$name: update fails" "$STATUS" 1
  check "  no file changed" "$(same "$WORK/release/docker-compose.yml" "$HOME_DIR/docker-compose.yml")" same
  check "  the application running" "$(app_state)" running
  check "  and no new version started" "$(grep -c 'force-recreate' "$WORK/calls" || true)" 0
}
failed_update "the backup fails" dump_status update --from "$WORK/next"
failed_update "the vault cannot be copied" tar_status update --from "$WORK/next"
failed_update "the image cannot be fetched" pull_status update --from "$WORK/next"

installed_with_command
upd update v9.7.0 --from "$WORK/next"
check "a version that is not that of the files is refused" "$STATUS" 1
"$DEPLOY_DIR/release_assets.sh" v9.8.0 "$WORK/older"
upd update --from "$WORK/older"
check "a downgrade is refused" "$STATUS:$(backups | wc -l)" 1:0
contains "  saying so" "$OUT" "older"
upd update --from "$WORK/release"
check "the version that runs is left alone" "$STATUS:$(backups | wc -l)" 0:0
cp -r "$WORK/next" "$WORK/tampered"
echo '# x' >>"$WORK/tampered/tejente"
upd update --from "$WORK/tampered"
check "a file that does not match its checksum changes nothing" "$STATUS:$(backups | wc -l)" 1:0
check "  the command included" "$(tail -n 1 "$WORK/cmd/tejente")" '# the installed one'
rm -rf "${WORK:?}/tampered" "${WORK:?}/older"

installed_with_command
sed -i "s/^TEJENTE_TAG=$/TEJENTE_TAG='v9.8.7'/" "$ENV_FILE"
upd update --from "$WORK/next"
check "update of a pinned version" "$STATUS" 0
check "  moves the pin" "$(grep '^TEJENTE_TAG=' "$ENV_FILE")" "TEJENTE_TAG='v9.9.0'"
upd rollback
check "  and rollback puts it back" "$STATUS:$(grep '^TEJENTE_TAG=' "$ENV_FILE")" "0:TEJENTE_TAG='v9.8.7'"

installed_with_command
echo 1 >"$WORK/up_status"
upd update --from "$WORK/next"
check "a new version that does not get healthy fails the update" "$STATUS" 1
contains "  saying how to go back" "$OUT" "tejente rollback"
lacks "  without claiming success" "$OUT" "Tejente is running"

echo "== rollback"
rm -f "${WORK:?}/up_status"
echo ghcr.io/tejente/tejente:v9.9.0 >"$WORK/image"
upd rollback v9.0.0
check "a version further back is not a rollback" "$STATUS" 1
contains "  it needs a restore" "$OUT" "tejente restore"
: >"$WORK/calls"
upd rollback
check "rollback succeeds" "$STATUS" 0
[ "$STATUS" = 0 ] || echo "$OUT"
check "  with the previous files" "$(same "$WORK/release/docker-compose.yml" "$HOME_DIR/docker-compose.yml")" same
check "  and Caddyfile" "$(same "$WORK/release/Caddyfile" "$HOME_DIR/Caddyfile")" same
contains "  recreating the services" "$(cat "$WORK/calls")" "--force-recreate"
lacks "  keeping the data" "$(cat "$WORK/calls")" "pg_restore"
upd rollback
check "a second rollback has nothing to go back to" "$STATUS" 1
contains "  it needs a restore" "$OUT" "tejente restore"

installed_with_command
upd update --from "$WORK/next"
echo 1 >"$WORK/up_status"
upd rollback
check "a rollback that does not get healthy fails" "$STATUS" 1
contains "  naming the backup to restore" "$OUT" "tejente-backup-"
reset_state

# ── the review's findings: the switch window, broken pipes, how far back, a restore half way ────
# injectable <tool>: the tool fails, or interrupts its caller, when its last argument is the one asked for:
# <tool>_fail (once), <tool>_broken (always) and <tool>_signal
injectable() {
  local real
  real="$(PATH=/usr/bin:/bin command -v "$1")"
  cat >"$WORK/bin/$1" <<SHIM
#!/bin/sh
printf '%s\n' "$1 \$*" >>"$WORK/argv"
eval "last=\\\${\$#}"
asked() { [ -f "${WORK:?}/$1_\$1" ] && [ "\$(/bin/cat "${WORK:?}/$1_\$1")" = "\$last" ]; }
! asked broken || exit 1
if asked later; then [ ! -f "${WORK:?}/$1_done" ] || exit 1; : >"${WORK:?}/$1_done"; fi
if asked fail; then /bin/mv "${WORK:?}/$1_fail" "${WORK:?}/$1_done"; exit 1; fi
if asked signal; then /bin/mv "${WORK:?}/$1_signal" "${WORK:?}/$1_done"; kill -TERM \$PPID; fi
exec "$real" "\$@"
SHIM
  chmod +x "$WORK/bin/$1"
}
injectable mv
injectable cp
INJECTED="mv_later mv_fail mv_broken mv_signal mv_done cp_fail cp_broken cp_signal cp_done slow_dump curl_status stall_up health reader_gone"
disarm() {
  local file
  for file in $INJECTED; do rm -f "${WORK:?}/$file"; done
}
clean_slate() {
  disarm
  installed_with_command
  cp "$ENV_FILE" "$WORK/own.env"
  cp "$WORK/cmd/tejente" "$WORK/own.command"
}
leftovers() {
  find "$HOME_DIR" "$WORK/cmd" -name '*.new' -o -name '*.old' -o -name '.update.*' -o -name '.restore.*' \
    -o -name '.tejente-backup.*' | wc -l | tr -d ' '
}
old_files() {
  local file
  for file in docker-compose.yml Caddyfile env.example; do
    cmp -s "$WORK/release/$file" "$HOME_DIR/$file" || { echo "$file changed"; return 0; }
  done
  cmp -s "$WORK/own.command" "$WORK/cmd/tejente" || { echo "command changed"; return 0; }
  cmp -s "$WORK/own.env" "$ENV_FILE" || { echo ".env changed"; return 0; }
  echo old
}
starts() { grep -c 'force-recreate' "$WORK/calls" || true; }

echo "== 1: a failure or a signal while the files are switched"
for injection in "cp_fail $WORK/cmd/tejente.new" "mv_fail $HOME_DIR/Caddyfile" "mv_fail $WORK/cmd/tejente" \
  "mv_signal $HOME_DIR/docker-compose.yml" "mv_signal $WORK/cmd/tejente"; do
  clean_slate
  sed -i "s/^TEJENTE_TAG=$/TEJENTE_TAG='v9.8.7'/" "$ENV_FILE"
  cp "$ENV_FILE" "$WORK/own.env"
  echo "${injection#* }" >"$WORK/${injection%% *}"
  upd update --from "$WORK/next"
  name="${injection%% *} ${injection##*/}"
  check "$name: the update fails" "$([ "$STATUS" != 0 ] && echo failed)" failed
  check "  with the previous files, command and tag" "$(old_files)" old
  check "  the previous version running" "$(app_state):$(starts)" running:0
  check "  and nothing left behind" "$(leftovers)" 0
  disarm
  upd update --from "$WORK/next"
  check "  and it can be repeated" "$STATUS:$(same "$WORK/next/Caddyfile" "$HOME_DIR/Caddyfile")" 0:same
done

# the compose is replaced, the next file fails, and putting the compose back fails too
clean_slate
echo "$HOME_DIR/docker-compose.yml" >"$WORK/mv_later"
echo "$HOME_DIR/Caddyfile" >"$WORK/mv_broken"
upd update --from "$WORK/next"
check "when the previous files cannot be put back either, it fails" "$STATUS" 1
contains "  saying that the application is stopped" "$OUT" "the application is stopped"
contains "  and the command that gets out" "$OUT" \
  "mv -f '$HOME_DIR/docker-compose.yml.old' '$HOME_DIR/docker-compose.yml'"
check "  with the file it needs still there" \
  "$(same "$WORK/release/docker-compose.yml" "$HOME_DIR/docker-compose.yml.old")" same
check "  and the application not started on mixed files" "$(app_state):$(starts)" stopped:0
disarm

for injection in "mv_fail $HOME_DIR/Caddyfile" "mv_signal $HOME_DIR/Caddyfile"; do
  clean_slate
  upd update --from "$WORK/next"
  echo "${injection#* }" >"$WORK/${injection%% *}"
  upd rollback
  check "rollback, ${injection%% *}: fails" "$([ "$STATUS" != 0 ] && echo failed)" failed
  check "  leaving the newer files" \
    "$(same "$WORK/next/docker-compose.yml" "$HOME_DIR/docker-compose.yml"):$(same "$WORK/next/Caddyfile" "$HOME_DIR/Caddyfile")" same:same
  check "  and nothing behind" "$(leftovers)" 0
  disarm
  upd rollback
  check "  and repeating it works" "$STATUS:$(same "$WORK/release/Caddyfile" "$HOME_DIR/Caddyfile")" 0:same
done

clean_slate
: >"$WORK/stall_up"
rm -f "${WORK:?}/holding"
env -i PATH="$WORK/bin" HOME="$WORK" TEJENTE_HOME="$HOME_DIR" TEJENTE_BIN_DIR="$WORK/cmd" "$(command -v setsid)" \
  "$SHELL_UNDER_TEST" "$DEPLOY_DIR/tejente" update --from "$WORK/next" >"$WORK/interrupted" 2>&1 </dev/null &
updater=$!
wait_for "$WORK/holding"
rm -f "${WORK:?}/stall_up"
kill -TERM -- "-$updater" 2>/dev/null || true
wait "$updater" 2>/dev/null || true
contains "a signal while the new version starts: says how to go on" "$(cat "$WORK/interrupted")" "sudo tejente start"
contains "  and how to go back" "$(cat "$WORK/interrupted")" "sudo tejente rollback"
check "  with the services told to start" "$(app_state)" running
check "  keeping the new files, with nothing left behind" \
  "$(same "$WORK/next/Caddyfile" "$HOME_DIR/Caddyfile"):$(leftovers)" same:0

clean_slate
upd update --from "$WORK/next"
cp "$HOME_DIR/previous/version" "$WORK/own.state"
"$DEPLOY_DIR/release_assets.sh" v9.9.1 "$WORK/fix"
echo "$HOME_DIR/previous.old" >"$WORK/cp_fail"
upd update --from "$WORK/fix"
check "what to go back to cannot be copied: the update fails" "$([ "$STATUS" != 0 ] && echo failed)" failed
check "  and it stays as it was" "$(same "$WORK/own.state" "$HOME_DIR/previous/version")" same
check "  with nothing left behind" "$(leftovers)" 0
disarm

echo "== 2: a reader that goes away"
clean_slate
: >"$WORK/slow_dump"
rm -f "${WORK:?}/reader_gone"
STATUS=0
env -i PATH="$WORK/bin" HOME="$WORK" TEJENTE_HOME="$HOME_DIR" TEJENTE_BIN_DIR="$WORK/cmd" \
  "$SHELL_UNDER_TEST" "$DEPLOY_DIR/tejente" update --from "$WORK/next" 2>&1 </dev/null | {
    head -n 2 >/dev/null
    exec <&-
    echo gone >"$WORK/reader_gone"
  } ||
  STATUS=${PIPESTATUS[0]}
check "update into head -n 2 does not succeed" "$([ "$STATUS" != 0 ] && echo failed)" failed
check "  the application runs" "$(app_state)" running
check "  and no temporary with a copy of .env stays" "$(leftovers)" 0
disarm

echo "== 3: how far back"
"$DEPLOY_DIR/release_assets.sh" v9.9.2 "$WORK/far"
clean_slate
upd update --from "$WORK/next"
contains "the update says where it went" "$(cat "$HOME_DIR/previous/version")" "to=v9.9.0"
sed -i "s/^TEJENTE_TAG=$/TEJENTE_TAG='v9.9.5'/" "$ENV_FILE"
cp "$HOME_DIR/docker-compose.yml" "$WORK/own.compose"
: >"$WORK/calls"
upd rollback
check "set to another version since: rollback is refused" "$STATUS:$(starts)" 1:0
contains "  it needs a restore" "$OUT" "tejente restore"
check "  and nothing changes" "$(same "$WORK/own.compose" "$HOME_DIR/docker-compose.yml")" same
sed -i "s/^TEJENTE_TAG=.*/TEJENTE_TAG=/" "$ENV_FILE"
echo ghcr.io/tejente/tejente:v9.9.5 >"$WORK/image"
upd rollback
check "running another version: rollback is refused" "$STATUS" 1

clean_slate
upd update --from "$WORK/far"
check "an update that skips releases goes on" "$STATUS" 0
contains "  warning before it starts" "${OUT%%Stopping the application*}" "skips releases"
lacks "  without offering a rollback" "$OUT" "tejente rollback' goes back"
saved="$(the_backup)"
: >"$WORK/calls"
cp "$HOME_DIR/docker-compose.yml" "$WORK/own.compose"
upd rollback
check "  and rollback changes nothing" "$STATUS:$(starts):$(same "$WORK/own.compose" "$HOME_DIR/docker-compose.yml")" 1:0:same
contains "  naming both versions" "$OUT" "from v9.8.7 to v9.9.2"
contains "  the backup" "$OUT" "$saved"
contains "  and how to restore it" "$OUT" "--version v9.8.7"
contains "  with this command" "$OUT" "sh ./tejente restore"
clean_slate
echo 1 >"$WORK/up_status"
upd update --from "$WORK/far"
lacks "a failed update that skipped releases offers no rollback" "$OUT" "sudo tejente rollback"
contains "  but the restore" "$OUT" "tejente restore"

echo "== 4: a second update after an unhealthy one"
"$DEPLOY_DIR/release_assets.sh" v9.9.1 "$WORK/fix"
clean_slate
echo 1 >"$WORK/up_status"
upd update --from "$WORK/next"
first_backup="$(the_backup)"
echo ghcr.io/tejente/tejente:v9.9.0 >"$WORK/image"
rm -f "${WORK:?}/up_status"
upd update --from "$WORK/fix"
check "the second update succeeds" "$STATUS" 0
kept="$(cat "$HOME_DIR/previous/version")"
contains "  keeping the version to go back to" "$kept" "version=v9.8.7"
contains "  and its backup" "$kept" "backup=$first_backup"
contains "  now towards the new target" "$kept" "to=v9.9.1"
check "  with its files" "$(same "$WORK/release/Caddyfile" "$HOME_DIR/previous/Caddyfile")" same
contains "  and the distance is measured from the kept one" "$OUT" "from v9.8.7 to v9.9.1 skips releases"

clean_slate
echo 1 >"$WORK/up_status"
upd update --from "$WORK/next"
rm -f "${WORK:?}/up_status"
echo ghcr.io/tejente/tejente:v9.9.0 >"$WORK/image"
contains "an unhealthy update is marked" "$(cat "$HOME_DIR/previous/version")" "pending=yes"
upd restart
contains "  and a restart that gets it healthy clears the mark" "$(cat "$HOME_DIR/previous/version")" "pending=no"
upd update --from "$WORK/fix"
contains "  so the next update keeps that one" "$(cat "$HOME_DIR/previous/version")" "version=v9.9.0"

echo "== 5: a restore checks and says what it left"
installed
echo 1 >"$WORK/config_status"
cp "$ENV_FILE" "$WORK/own.env"
run -- restore --yes "$WORK/good.tar"
check "an .env compose does not read is refused" "$STATUS" 1
check "  before anything is replaced" "$(same "$WORK/own.env" "$ENV_FILE"):$(grep -c ' stop ' "$WORK/calls" || true)" same:0
rm -f "${WORK:?}/config_status"
installed
echo 1 >"$WORK/up_status"
run -- restore --yes "$WORK/good.tar"
contains "when only the start fails, the data is said restored" "$OUT" "the data of the backup is restored"
lacks "  not that it must be restored again" "$OUT" "run the same restore again"
installed
echo 1 >"$WORK/restore_status"
run -- restore --yes "$WORK/good.tar"
contains "a database that does not load: what was replaced" "$OUT" "stored files are untouched"
contains "  and where the .env it had is" "$OUT" "$ENV_FILE.before-restore"

echo "== 6 and 7: what a restore that stops leaves"
installed
mkdir -p "$HOME_DIR/previous" && echo version=v9.0.0 >"$HOME_DIR/previous/version"
echo 1 >"$WORK/restore_status"
run -- restore --yes "$WORK/good.tar"
check "6: there is no rollback to the data that was replaced" "$([ -e "$HOME_DIR/previous" ] && echo there)" ""
installed
echo "an .env of before" >"$ENV_FILE.before-restore"
cp "$ENV_FILE" "$WORK/own.env"
run -- restore --yes "$WORK/good.tar"
check "7: an earlier .env.before-restore is not overwritten" "$(cat "$ENV_FILE.before-restore")" "an .env of before"
check "  and the one it had is kept beside it" "$(same "$WORK/own.env" "$ENV_FILE.before-restore.2")" same
check "  readable only by its owner" "$(stat -c %a "$ENV_FILE.before-restore.2")" 600

echo "== 8: an application in a crash loop"
installed
echo restarting >"$WORK/app_state"
run -- backup
check "backup stops an app that is restarting" "$STATUS:$(grep -c ' stop app' "$WORK/calls" || true)" 0:1
contains "  and starts it again" "$(cat "$WORK/calls")" "start app"

echo "== 9: one at a time"
installed
: >"$WORK/stall_dump"
rm -f "${WORK:?}/holding"
env -i PATH="$WORK/bin" HOME="$WORK" TEJENTE_HOME="$HOME_DIR" "$(command -v setsid)" "$SHELL_UNDER_TEST" \
  "$DEPLOY_DIR/tejente" backup >>"$ALL_OUTPUT" 2>&1 &
holder=$!
wait_for "$WORK/holding"
rm -f "${WORK:?}/stall_dump"
for arguments in start stop restart "config restart"; do
  : >"$WORK/calls"
  # shellcheck disable=SC2086
  run TEJENTE_LOCK_SECONDS=1 -- $arguments
  check "$arguments waits for a backup" "$STATUS:$(grep -cE ' (up|stop)( |$)' "$WORK/calls" || true)" 1:0
  contains "  saying what may hold it" "$OUT" "backup"
done
kill -TERM -- "-$holder" 2>/dev/null || true
wait "$holder" 2>/dev/null || true
run -- start
check "and start works once it ends" "$STATUS" 0

echo "== 10: checksums one by one"
opened
echo changed >>"$WORK/opened/database.dump"
sed -i 's/^[0-9a-f]*  database.dump$/nothash  database.dump/' "$WORK/opened/SHA256SUMS"
(cd "$WORK/opened" && tar -cf "$WORK/bad.tar" manifest env database.dump vault.tar SHA256SUMS)
refused_file "a checksum line sha256sum would skip" "$WORK/bad.tar"

echo "== 11: update from the releases of the repository"
cat >"$WORK/bin/curl" <<CURL
#!/bin/sh
printf '%s\n' "curl \$*" >>"$WORK/argv"
printf '%s\n' "curl \$*" >>"$WORK/calls"
[ ! -f "$WORK/curl_status" ] || exit 22
out="" url=""
while [ \$# -gt 0 ]; do
  case "\$1" in
    -o) out="\$2"; shift ;;
    https://*) url="\$1" ;;
  esac
  shift
done
case "\$url" in
  */releases/latest) printf '%s' "\${url%/latest}/tag/v9.9.0" ;;
  */releases/download/v9.9.0/*) /bin/cp "$WORK/published/\${url##*/}" "\$out" ;;
  *) exit 22 ;;
esac
CURL
chmod +x "$WORK/bin/curl"
published() { rm -rf "${WORK:?}/published"; cp -r "$WORK/next" "$WORK/published"; }
for arguments in update "update v9.9.0"; do
  clean_slate
  published
  # shellcheck disable=SC2086
  upd $arguments
  check "$arguments downloads and updates" "$STATUS:$(same "$WORK/next/Caddyfile" "$HOME_DIR/Caddyfile")" 0:same
  contains "  from the release" "$(cat "$WORK/calls")" "/releases/download/v9.9.0/tejente"
  contains "  over https only" "$(grep curl "$WORK/calls" | head -n 1)" "--proto =https"
done
clean_slate
published
echo '# x' >>"$WORK/published/Caddyfile"
upd update
check "a tampered download changes nothing" "$STATUS:$(old_files):$(backups | wc -l)" 1:old:0
clean_slate
published
: >"$WORK/curl_status"
upd update v9.9.0
check "a failed download changes nothing" "$STATUS:$(old_files):$(backups | wc -l)" 1:old:0
contains "  saying so" "$OUT" "cannot download"
echo "== 12: the second review"
# a signal while the application is started again at the end of a backup
installed
: >"$WORK/stall_up"
rm -f "${WORK:?}/holding"
env -i PATH="$WORK/bin" HOME="$WORK" TEJENTE_HOME="$HOME_DIR" "$(command -v setsid)" "$SHELL_UNDER_TEST" \
  "$DEPLOY_DIR/tejente" backup >"$WORK/interrupted" 2>&1 </dev/null &
backing=$!
wait_for "$WORK/holding"
rm -f "${WORK:?}/stall_up"
kill -TERM -- "-$backing" 2>/dev/null || true
wait "$backing" 2>/dev/null || true
check "a signal while a backup starts the application again: it runs" "$(app_state)" running
contains "  and it says it is starting it" "$(cat "$WORK/interrupted")" "Starting the application again"

# an update that got healthy only after the wait had ended
for health in healthy starting; do
  clean_slate
  echo 1 >"$WORK/up_status"
  upd update --from "$WORK/next"
  rm -f "${WORK:?}/up_status"
  echo ghcr.io/tejente/tejente:v9.9.0 >"$WORK/image"
  echo running >"$WORK/app_state"
  echo "$health" >"$WORK/health"
  upd update --from "$WORK/fix"
  kept=v9.9.0
  [ "$health" = healthy ] || kept=v9.8.7
  contains "the version is $health when the next update starts: it keeps $kept" \
    "$(cat "$HOME_DIR/previous/version")" "version=$kept"
  disarm
done

clean_slate
echo 1 >"$WORK/up_status"
upd update --from "$WORK/far"
contains "a skipped update that fails: first, what loses nothing" "$OUT" "nothing is lost"
lacks "  before the restore" "${OUT%%nothing is lost*}" "To go back to"
contains "  which says to copy the files out first" "$OUT" "$ENV_FILE"
contains "  and what to do with one server" "$OUT" "only one server"
disarm

installed
cp "$ENV_FILE" "$WORK/own.env"
echo "$ENV_FILE.new" >"$WORK/cp_signal"
run -- restore --yes "$WORK/good.tar"
check "a signal while restore writes the .env leaves no copy of it" \
  "$([ "$STATUS" != 0 ] && echo failed):$([ -e "$ENV_FILE.new" ] && echo there)" failed:
disarm
clean_slate
echo "$HOME_DIR/previous.new/env.example" >"$WORK/cp_signal"
upd update --from "$WORK/next"
check "a signal while the previous files are kept leaves nothing" \
  "$([ "$STATUS" != 0 ] && echo failed):$(leftovers)" failed:0
disarm

echo "== 13: two backups in the same second"
installed_with_command
cp "$WORK/bin/date" "$WORK/date.shim"
printf '#!/bin/sh\nexec %s -d @1767225600 "$@"\n' "$(PATH=/usr/bin:/bin command -v date)" >"$WORK/bin/date"
stamp="$HOME_DIR/backups/tejente-backup-20260101T000000Z"
run -- backup
check "the first has the usual name" "$STATUS:$([ -f "$stamp.tar" ] && echo there)" 0:there
first="$(cksum <"$stamp.tar")"
run -- backup
check "a second one in the same second succeeds, with a number" \
  "$STATUS:$([ -f "$stamp-2.tar" ] && echo there)" 0:there
contains "  and says its name" "$OUT" "$stamp-2.tar"
check "  without touching the first" "$(cksum <"$stamp.tar")" "$first"
check "  private as the others" "$(stat -c %a "$stamp-2.tar")" 600
run -- restore --yes "$stamp-2.tar"
check "  and it restores" "$STATUS" 0
upd update --from "$WORK/next"
check "an update in that second goes on" "$STATUS" 0
contains "  and records the name of its backup" "$(cat "$HOME_DIR/previous/version")" "backup=$stamp-3.tar"
cp "$WORK/date.shim" "$WORK/bin/date"

rm -f "${WORK:?}/bin/curl"
disarm
reset_state

run -- help
for word in backup restore update rollback; do contains "help names $word" "$OUT" "tejente $word"; done

echo "== nightly backups: the schedule (INS18)"
tool_path "$WORK/bin"
docker_stub "$WORK/bin" "$WORK"
backup_stubs "$WORK/bin" "$WORK" "$DEPLOY_DIR/tejente"
RECIPIENT=age1qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq
NOTICE=https://notice.example/ping/n0tice-s3cret
# shellcheck disable=SC2016  # a secret with what a shell would expand
SECRET1='sk1-$ecret #one'
ID1=AKIDONE7s3cret ID2=AKIDTWO7s3cret SECRET2='sk2/s3cret+two'
BACKUP_CONF="$HOME_DIR/backup.conf"
UNITS="$WORK/units"
NIGHTLY="$HOME_DIR/backups/nightly"
STATUS_FILE="$HOME_DIR/backup.status"
nightly_env() {
  printf 'TEJENTE_UNIT_DIR=%s\nTEJENTE_SYSTEMD_RUNTIME=%s\n' "$UNITS" "$WORK/systemd"
}
# run with the directories of systemd of the test
sched() {
  local vars=()
  mapfile -t vars < <(nightly_env)
  run "${vars[@]}" -- "$@"
}
sched_stdin() {
  local text="$1"
  shift
  STATUS=0
  # shellcheck disable=SC2046  # two assignments without spaces
  OUT="$(printf '%s\n' "$text" | env -i PATH="$WORK/bin" HOME="$WORK" TEJENTE_HOME="$HOME_DIR" $(nightly_env) \
    "$SHELL_UNDER_TEST" "$DEPLOY_DIR/tejente" "$@" 2>&1)" || STATUS=$?
  printf '%s\n' "$OUT" >>"$ALL_OUTPUT"
}
# one_destination [endpoint]
one_destination() {
  printf '%s\n' "BACKUP_AGE_RECIPIENT=$RECIPIENT" "BACKUP_NOTIFY_URL=$NOTICE" \
    "BACKUP_1_ENDPOINT=${1:-https://one.example}" "BACKUP_1_BUCKET=copies" "BACKUP_1_PREFIX=acme" \
    "BACKUP_1_ACCESS_KEY_ID=$ID1" "BACKUP_1_SECRET_ACCESS_KEY='$SECRET1'"
}
two_destinations() {
  one_destination
  printf '%s\n' "BACKUP_2_ENDPOINT=https://two.example" "BACKUP_2_REGION=eu-west-1" "BACKUP_2_BUCKET=other" \
    "BACKUP_2_ACCESS_KEY_ID=$ID2" "BACKUP_2_SECRET_ACCESS_KEY=$SECRET2"
}
set_schedule() { sched_stdin "$1" backup-schedule set --stdin; }
clean_nightly() {
  installed
  rm -rf "${UNITS:?}" "${WORK:?}/store" "${WORK:?}"/{down,badkey,writeonly,short}_* "${WORK:?}/age_status" \
    "${WORK:?}/notices" "${WORK:?}/notice_status" "${WORK:?}/download_status" "${WORK:?}/downloads" \
    "${WORK:?}/rclone_env" "${WORK:?}/machine" "${WORK:?}/systemctl_status" "${WORK:?}/app_state_at_notice" \
    "${WORK:?}/app_state_at_encryption"
  mkdir -p "$WORK/systemd"
  : >"$WORK/notices"
}
notices() { paste -sd' ' "$WORK/notices"; }
calendar() { sed -n 's/^OnCalendar=//p' "$UNITS/tejente-backup.timer" 2>/dev/null || true; }
status_of() { sed -n "s/^$1=//p" "$STATUS_FILE" 2>/dev/null || true; }
# the parts of an upload or of a backup that did not end
half_made() { find "$HOME_DIR/backups" -name '.*' 2>/dev/null | wc -l; }
uploaded() { find "$WORK/store/$1" -type f 2>/dev/null | wc -l; }
SECRETS_OF_SCHEDULE=("$ID1" "$SECRET1" "$ID2" "$SECRET2" n0tice-s3cret)

clean_nightly
set_schedule "$(one_destination)"
check "set from stdin" "$STATUS" 0
[ "$STATUS" = 0 ] || echo "$OUT"
check "  the configuration is readable only by its owner" "$(stat -c %a "$BACKUP_CONF" 2>/dev/null || true)" 600
check "  at 03 and some minutes" "$(calendar | grep -cE '^\*-\*-\* 03:[0-5][0-9]:00 UTC$' || true)" 1
contains "  the service runs backup-run" "$(cat "$UNITS/tejente-backup.service" 2>/dev/null || true)" " backup-run"
lacks "  the units hold no secret" "$(cat "$UNITS"/* 2>/dev/null || true)" s3cret
check "  the units can be read by systemd" "$(stat -c %a "$UNITS/tejente-backup.timer" 2>/dev/null || true)" 644
contains "  the timer is enabled" "$(cat "$WORK/calls")" "systemctl enable tejente-backup.timer"
contains "  and started" "$(cat "$WORK/calls")" "systemctl restart tejente-backup.timer"
contains "  the programs are downloaded from their releases" "$(cat "$WORK/downloads")" \
  "https://github.com/rclone/rclone/releases/download/v1.76.1/rclone-v1.76.1-linux-amd64.zip"
contains "  age too" "$(cat "$WORK/downloads")" \
  "https://github.com/FiloSottile/age/releases/download/v1.4.0/age-v1.4.0-linux-amd64.tar.gz"
for secret in "${SECRETS_OF_SCHEDULE[@]}"; do lacks "  set does not print a secret" "$OUT" "$secret"; done

sched backup-schedule show
check "show" "$STATUS" 0
contains "  the hour" "$OUT" "BACKUP_AT=03:"
contains "  the destination" "$OUT" "BACKUP_1_ENDPOINT=https://one.example"
contains "  hiding the secret" "$OUT" "BACKUP_1_SECRET_ACCESS_KEY=(set, hidden)"
contains "  the id" "$OUT" "BACKUP_1_ACCESS_KEY_ID=(set, hidden)"
contains "  and the address of the notice" "$OUT" "BACKUP_NOTIFY_URL=(set, hidden)"
for secret in "${SECRETS_OF_SCHEDULE[@]}"; do lacks "  show does not print it" "$OUT" "$secret"; done

minute="$(calendar)"
sched backup-schedule set --at 22:05
check "set --at changes the hour alone" "$STATUS:$(calendar)" "0:*-*-* 22:05:00 UTC"
contains "  keeping the destinations" "$(cat "$BACKUP_CONF")" "BACKUP_1_BUCKET='copies'"
check "  and it was another before" "$([ "$minute" != "$(calendar)" ] && echo other)" other
sched status
contains "status says when the nightly backups run" "$OUT" "22:05 UTC"

sched backup-schedule off
check "off" "$STATUS" 0
check "  removes the units and the configuration" \
  "$([ -e "$UNITS/tejente-backup.timer" ] || [ -e "$UNITS/tejente-backup.service" ] || [ -e "$BACKUP_CONF" ] || echo gone)" gone
contains "  and disables the timer" "$(cat "$WORK/calls")" "systemctl disable --now tejente-backup.timer"
sched backup-schedule show
contains "  show says there is none" "$OUT" "No nightly backups"
sched backup-run
check "  and backup-run refuses" "$STATUS" 1

echo "== refusals of the schedule"
# refused_schedule <name> <text> [expected words]
refused_schedule() {
  clean_nightly
  set_schedule "$2"
  check "refused: $1" "$STATUS:$([ -e "$BACKUP_CONF" ] || [ -e "$UNITS/tejente-backup.timer" ] || echo nothing)" 1:nothing
  [ -z "${3:-}" ] || contains "  saying why" "$OUT" "$3"
  lacks "  without the secret" "$OUT" s3cret
}
refused_schedule "no destination" "BACKUP_AGE_RECIPIENT=$RECIPIENT" BACKUP_1_BUCKET
refused_schedule "no public key" "$(one_destination | grep -v RECIPIENT)" BACKUP_AGE_RECIPIENT
refused_schedule "the private key instead of the public one" \
  "$(one_destination | sed "s/^BACKUP_AGE_RECIPIENT=.*/BACKUP_AGE_RECIPIENT=AGE-SECRET-KEY-1S3CRET/")" private
lacks "  and it is not repeated" "$OUT" AGE-SECRET-KEY-1S3CRET
refused_schedule "a key that age does not take" \
  "$(one_destination | sed "s/^BACKUP_AGE_RECIPIENT=.*/BACKUP_AGE_RECIPIENT=age1$(printf 'z%.0s' $(seq 58))/")" BACKUP_AGE_RECIPIENT
refused_schedule "an hour that is not one" "$(one_destination; echo BACKUP_AT=24)" BACKUP_AT
refused_schedule "an unknown name" "$(one_destination; echo BACKUP_1_BUKET=x)" BACKUP_1_BUKET
refused_schedule "a gap between destinations" "$(one_destination | sed 's/BACKUP_1_/BACKUP_2_/')" BACKUP_1_BUCKET
refused_schedule "an endpoint with a user" "$(one_destination https://u:s3cret@one.example)" BACKUP_1_ENDPOINT
refused_schedule "no secret key" "$(one_destination | grep -v SECRET_ACCESS)" BACKUP_1_SECRET_ACCESS_KEY
refused_schedule "a notice with a query" \
  "$(one_destination | sed 's|^BACKUP_NOTIFY_URL=.*|BACKUP_NOTIFY_URL=https://n.example/x?k=s3cret|')" BACKUP_NOTIFY_URL
refused_schedule "a line that opens a quote" "$(one_destination; echo "BACKUP_1_REGION='eu")"
clean_nightly
sched backup-schedule set --stdin extra-s3cret
check "refused: a value as an argument" "$STATUS" 1
lacks "  which is not repeated" "$OUT" extra-s3cret
sched backup-schedule set
check "refused: no terminal and no --stdin" "$STATUS" 1
contains "  naming --stdin" "$OUT" "--stdin"
clean_nightly
rmdir "$WORK/systemd"
set_schedule "$(one_destination)"
check "without systemd it refuses" "$STATUS:$([ -e "$BACKUP_CONF" ] || [ -e "$UNITS" ] || echo nothing)" 1:nothing
contains "  and says what to schedule by hand" "$OUT" "tejente backup "

echo "== the questions of the schedule, on a terminal"
clean_nightly
# as long as the post-quantum ones that age-keygen makes
LONG_RECIPIENT="age1pq1$(printf 'q%.0s' $(seq 1952))"
STATUS=0
answers="$(printf '%s\t%s\n' \
  "Hour" '' "Public key" "$LONG_RECIPIENT" \
  "S3 endpoint" https://one.example "Region" '' "Bucket" copies "Prefix" /acme/ \
  "Access key id" "$ID1" "Secret access key" "$SECRET1" "Another destination" y \
  "S3 endpoint" '' "Region" eu-west-1 "Bucket" other "Prefix" '' \
  "Access key id" "$ID2" "Secret access key" "$SECRET2" "Another destination" n \
  "Address to notify" "$NOTICE")"
# shellcheck disable=SC2046
OUT="$(on_tty "$answers" env -i PATH="$WORK/bin" HOME="$WORK" TEJENTE_HOME="$HOME_DIR" $(nightly_env) \
  "$SHELL_UNDER_TEST" "$DEPLOY_DIR/tejente" backup-schedule set 2>&1)" || STATUS=$?
printf '%s\n' "$OUT" >>"$ALL_OUTPUT"
check "set asks and succeeds" "$STATUS" 0
[ "$STATUS" = 0 ] || echo "$OUT"
contains "  the prefix without its slashes" "$(cat "$BACKUP_CONF" 2>/dev/null)" "BACKUP_1_PREFIX='acme'"
contains "  both destinations" "$(cat "$BACKUP_CONF" 2>/dev/null)" "BACKUP_2_BUCKET='other'"
contains "  the whole of a long public key" "$(cat "$BACKUP_CONF" 2>/dev/null)" "BACKUP_AGE_RECIPIENT='$LONG_RECIPIENT'"
for secret in "${SECRETS_OF_SCHEDULE[@]}"; do lacks "  typed without echo" "$OUT" "$secret"; done

echo "== backup-run (INS19)"
clean_nightly
set_schedule "$(two_destinations)"
: >"$WORK/calls"
sched backup-run
check "backup-run succeeds" "$STATUS" 0
[ "$STATUS" = 0 ] || echo "$OUT"
file="$(find "$NIGHTLY" -name 'tejente-backup-*.tar' 2>/dev/null)"
name="${file##*/}"
check "  one file in its own directory" "$(printf '%s' "$name" | grep -cE '^tejente-backup-[0-9]{8}T[0-9]{6}Z\.tar$' || true)" 1
check "  and none beside it" "$(find "$HOME_DIR/backups" -maxdepth 1 -type f | wc -l)" 0
check "  uploaded to the first destination" \
  "$([ -f "$WORK/store/one.example/copies/acme/$name.age" ] && echo there)" there
check "  and to the second, with no prefix" "$([ -f "$WORK/store/two.example/other/$name.age" ] && echo there)" there
contains "  encrypted to the public key" "$(cat "$WORK/calls")" "age -r $RECIPIENT"
contains "  what is uploaded is the encrypted file" \
  "$(head -n 1 "$WORK/store/one.example/copies/acme/$name.age" 2>/dev/null)" "age-encryption.org"
check "  the application is running while it is encrypted" "$(cat "$WORK/app_state_at_encryption" 2>/dev/null)" running
check "  no half made file is left" "$(half_made)" 0
check "  and the application runs" "$(app_state)" running
contains "  the credentials reach rclone by its environment" "$(cat "$WORK/rclone_env")" \
  "RCLONE_CONFIG_DEST_SECRET_ACCESS_KEY=$SECRET1"
contains "  the provider of another store" "$(cat "$WORK/rclone_env")" "RCLONE_CONFIG_DEST_PROVIDER=Other"
check "  the status" "$(status_of result):$(status_of destination_1_result):$(status_of destination_2_result)" ok:ok:ok
check "  with its version" "$(status_of version)" v9.8.7
check "  and the size of what was sent" "$(status_of size)" \
  "$(wc -c <"$WORK/store/one.example/copies/acme/$name.age" 2>/dev/null | tr -d ' ')"
check "  and date" "$(status_of date | grep -cE '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z$' || true)" 1
check "  readable only by its owner" "$(stat -c %a "$STATUS_FILE" 2>/dev/null || true)" 600
check "  one notice, of success" "$(notices)" "$NOTICE"
for secret in "${SECRETS_OF_SCHEDULE[@]}"; do
  lacks "  no secret in the output" "$OUT" "$secret"
  lacks "  nor in backup.status" "$(cat "$STATUS_FILE" 2>/dev/null)" "$secret"
done
sched status
contains "status shows the last one" "$OUT" "ok"

echo 1 >"$WORK/notice_status"
: >"$WORK/notices"
sched backup-run
check "a notice that fails does not change the result" "$STATUS:$(status_of result)" 0:ok
contains "  but it is said" "$OUT" "notice"
rm -f "${WORK:?}/notice_status"

# failed_run <name>: after arming the failure
failed_run() {
  : >"$WORK/notices"
  rm -rf "${WORK:?}/store"
  sched backup-run
  check "$1: the run fails" "$STATUS" 1
  check "  the status says so" "$(status_of result)" failed
  check "  the notice is of failure" "$(notices)" "$NOTICE/fail"
  check "  the application runs again" "$(app_state)" running
  check "  nothing half made is left" "$(half_made)" 0
  for secret in "${SECRETS_OF_SCHEDULE[@]}"; do
    lacks "  no secret in the output" "$OUT" "$secret"
    lacks "  nor in backup.status" "$(cat "$STATUS_FILE" 2>/dev/null)" "$secret"
  done
}

touch "$WORK/down_one.example"
failed_run "one destination down"
check "  the other has its file" "$(uploaded two.example)" 1
check "  by destination" "$(status_of destination_1_result):$(status_of destination_2_result)" failed:ok
contains "  with the reason" "$(status_of destination_1_reason)" "connection refused"
check "  and keeps when one went well" "$(status_of last_ok | grep -c T || true)" 1
touch "$WORK/down_two.example"
failed_run "the store down"
check "  by destination" "$(status_of destination_1_result):$(status_of destination_2_result)" failed:failed
rm -f "${WORK:?}"/down_*

touch "$WORK/badkey_one.example"
failed_run "a wrong credential"
contains "  with the reason" "$(status_of destination_1_reason)" SignatureDoesNotMatch
rm -f "${WORK:?}"/badkey_*

touch "$WORK/short_one.example"
failed_run "a store that received something else"
check "  that destination" "$(status_of destination_1_result)" failed
rm -f "${WORK:?}"/short_*

echo 1 >"$WORK/age_status"
failed_run "no room to encrypt"
check "  nothing was uploaded" "$(uploaded one.example)" 0
contains "  where it stopped" "$(status_of failed_at)" encryption
rm -f "${WORK:?}/age_status"

for failure in dump_status tar_status; do
  echo 1 >"$WORK/$failure"
  count="$(find "$NIGHTLY" -type f | wc -l)"
  failed_run "no room for the backup ($failure)"
  check "  no file more" "$(find "$NIGHTLY" -type f | wc -l)" "$count"
  contains "  where it stopped" "$(status_of failed_at)" backup
  rm -f "${WORK:?}/$failure"
done

touch "$WORK/writeonly_one.example"
: >"$WORK/notices"
sched backup-run
check "a credential that only writes: the run is good" "$STATUS" 0
check "  and it is said that nothing was checked" "$(status_of destination_1_result)" ok-unchecked
rm -f "${WORK:?}"/writeonly_*

# a signal, as systemd stopping the service
: >"$WORK/notices"
: >"$WORK/stall_dump"
rm -f "${WORK:?}/holding"
# shellcheck disable=SC2046
env -i PATH="$WORK/bin" HOME="$WORK" TEJENTE_HOME="$HOME_DIR" $(nightly_env) "$(command -v setsid)" \
  "$SHELL_UNDER_TEST" "$DEPLOY_DIR/tejente" backup-run >>"$ALL_OUTPUT" 2>&1 &
interrupted=$!
wait_for "$WORK/holding"
sched backup-run
check "a second run at once is refused" "$STATUS:$(notices)" "1:"
kill -TERM -- "-$interrupted" 2>/dev/null || true
STATUS=0
wait "$interrupted" || STATUS=$?
rm -f "${WORK:?}/stall_dump"
check "an interrupted run fails" "$([ "$STATUS" != 0 ] && echo failed)" failed
check "  with its notice, the application running and nothing half made" \
  "$(notices):$(app_state):$(half_made)" "$NOTICE/fail:running:0"

echo "== when another command holds the lock"
: >"$WORK/notices"
exec 7>>"$HOME_DIR/.lock"
flock 7
sched_env=()
mapfile -t sched_env < <(nightly_env)
run "${sched_env[@]}" TEJENTE_BACKUP_LOCK_SECONDS=1 -- backup-run
check "after the wait it fails" "$STATUS:$(status_of result)" 1:failed
check "  with the notice" "$(notices)" "$NOTICE/fail"
: >"$WORK/notices"
rm -f "${WORK:?}/waited"
( sched_env+=(TEJENTE_BACKUP_LOCK_SECONDS=60); run "${sched_env[@]}" -- backup-run
  printf '%s:%s\n' "$STATUS" "$OUT" >"$WORK/waited" ) &
waiting=$!
sleep 2
check "while an update runs it waits" "$([ -e "$WORK/waited" ] || echo waiting)" waiting
flock -u 7
exec 7>&-
wait "$waiting"
check "  and runs when it ends" "$(head -n 1 "$WORK/waited" | cut -d: -f1)" 0

echo "== only the nightly files are removed (INS20)"
clean_nightly
set_schedule "$(one_destination)"
mkdir -p "$NIGHTLY"
touch "$HOME_DIR/backups/tejente-backup-20200101T000000Z.tar" "$HOME_DIR/backups/tejente-backup-20200102T000000Z.tar" \
  "$HOME_DIR/backups/tejente-backup-20200103T000000Z.tar" "$HOME_DIR/backups/tejente-backup-20200104T000000Z.tar"
others="tejente-backup-20200101T000000Z.tar.keep tejente-backup-old.tar notes.tar tejente-backup-20200101T000000Z-x.tar"
for other in $others; do touch "$NIGHTLY/$other"; done
ln -s "$HOME_DIR/backups/tejente-backup-20200101T000000Z.tar" "$NIGHTLY/tejente-backup-20190101T000000Z.tar"
kept() { find "$NIGHTLY" -type f -name 'tejente-backup-????????T??????Z*.tar' ! -name '*-x.tar' -printf '%f\n' | LC_ALL=C sort; }
for number in 1 2 3 4; do
  touch "$NIGHTLY/tejente-backup-2021010${number}T000000Z.tar"
done
touch "$NIGHTLY/tejente-backup-20210104T000000Z-2.tar" "$NIGHTLY/tejente-backup-20210104T000000Z-10.tar"
sched backup-run
check "the run succeeds" "$STATUS" 0
check "  3 nightly files are left" "$(kept | wc -l)" 3
check "  the newest ones, the one just made among them" "$(kept | head -n 2 | tr '\n' ' ')" \
  "tejente-backup-20210104T000000Z-10.tar tejente-backup-20210104T000000Z-2.tar "
check "  those made by hand and by update are intact" "$(find "$HOME_DIR/backups" -maxdepth 1 -type f | wc -l)" 4
for other in $others; do check "  $other is not touched" "$([ -e "$NIGHTLY/$other" ] && echo there)" there; done
check "  nor a link" "$([ -L "$NIGHTLY/tejente-backup-20190101T000000Z.tar" ] && echo there)" there
for number in 1 2 3; do sched backup-run; done
check "after a fourth run of its own, 3 files" "$STATUS:$(kept | wc -l)" 0:3

echo "== a run that leaves the application down is not a good one (INS19)"
clean_nightly
set_schedule "$(one_destination)"
: >"$WORK/notices"
echo 1 >"$WORK/up_status"
sched backup-run
check "the application does not come back: the run fails" "$STATUS" 1
check "  the status says where" "$(status_of result):$(status_of failed_at)" failed:restart
check "  the notice is of failure" "$(notices)" "$NOTICE/fail"
check "  the backup is sent all the same" "$(uploaded one.example)" 1
check "  and it is not the last good one" "$(status_of last_ok)" ""
contains "  saying what to do" "$OUT" "sudo tejente start"
rm -f "${WORK:?}/up_status"
: >"$WORK/notices"
sched backup-run
check "the next run starts it again" "$STATUS:$(app_state):$(notices)" "0:running:$NOTICE"
contains "  and says so" "$OUT" "left stopped by a backup"
installed
echo 1 >"$WORK/up_status"
run -- backup
check "backup by hand still ends well, with its warning" "$STATUS" 0
contains "  the warning" "$OUT" "did not come back"

echo "== a restore that stopped half way (INS19)"
UNFINISHED="$HOME_DIR/restore.unfinished"
# seeded_nightly: a schedule and three nightly files that must survive
seeded_nightly() {
  clean_nightly
  rm -f "${WORK:?}"/{db_status,psql_status,stall_restore}
  set_schedule "$(one_destination)"
  mkdir -p "$NIGHTLY"
  for number in 1 2 3; do echo good >"$NIGHTLY/tejente-backup-2020010${number}T000000Z.tar"; done
}
nightly_list() { find "$NIGHTLY" -mindepth 1 -printf '%f\n' | LC_ALL=C sort | tr '\n' ' '; }
# after_stopped_restore <stage>: what the commands do then, and that repeating the restore clears it
after_stopped_restore() {
  check "$1: it is written down" "$(stat -c %a "$UNFINISHED" 2>/dev/null || true)" 600
  lacks "  with no secret" "$(cat "$UNFINISHED" 2>/dev/null || true)" "$(secret_of POSTGRES_PASSWORD)"
  before="$(nightly_list)"
  : >"$WORK/calls"
  : >"$WORK/notices"
  sched backup-run
  check "  backup-run fails" "$STATUS:$(status_of result):$(status_of failed_at)" 1:failed:restore
  check "  with its notice" "$(notices)" "$NOTICE/fail"
  check "  stopping and copying nothing" "$(grep -cE ' stop |pg_dump| up ' "$WORK/calls" || true)" 0
  check "  making and removing no file" "$(nightly_list)" "$before"
  contains "  saying what to do" "$OUT" "tejente restore"
  cp "$DEPLOY_DIR/tejente" "$WORK/cmd/tejente"
  : >"$WORK/calls"
  upd update --from "$WORK/next"
  check "  update refuses, with nothing changed" \
    "$STATUS:$(grep -cE ' stop |pg_dump|pull' "$WORK/calls" || true):$(same "$WORK/release/Caddyfile" "$HOME_DIR/Caddyfile")" 1:0:same
  contains "  saying why" "$OUT" "restore"
  rm -rf "${WORK:?}/by_hand" "${WORK:?}"/{db_status,psql_status,restore_status,vault_status,stall_restore}
  run -- backup "$WORK/by_hand"
  check "  backup by hand is made" "$STATUS" 0
  contains "  with a warning" "$OUT" "restore did not end"
  rm -rf "${WORK:?}/by_hand"
  run -- restore --yes "$WORK/good.tar"
  check "  repeating the restore works" "$STATUS" 0
  check "  and clears it" "$([ -e "$UNFINISHED" ] || echo gone)" gone
  sched backup-run
  check "  and the nights are good again" "$STATUS:$(status_of result)" 0:ok
}
for stage in database:db_status prepare:psql_status load:restore_status files:vault_status; do
  seeded_nightly
  echo 1 >"$WORK/${stage#*:}"
  run -- restore --yes "$WORK/good.tar"
  check "restore stopped at ${stage%:*}" "$STATUS" 1
  after_stopped_restore "${stage%:*}"
done
seeded_nightly
: >"$WORK/stall_restore"
rm -f "${WORK:?}/holding"
env -i PATH="$WORK/bin" HOME="$WORK" TEJENTE_HOME="$HOME_DIR" "$(command -v setsid)" "$SHELL_UNDER_TEST" \
  "$DEPLOY_DIR/tejente" restore --yes "$WORK/good.tar" >>"$ALL_OUTPUT" 2>&1 &
killed=$!
wait_for "$WORK/holding"
kill -KILL -- "-$killed" 2>/dev/null || true
wait "$killed" 2>/dev/null || true
rm -f "${WORK:?}/stall_restore"
after_stopped_restore "killed while the database loads"
seeded_nightly
echo 1 >"$WORK/up_status"
run -- restore --yes "$WORK/good.tar"
check "when only the start fails, nothing is left written" "$([ -e "$UNFINISHED" ] || echo gone)" gone
seeded_nightly
echo 1 >"$WORK/check_status"
run -- restore --yes "$WORK/good.tar"
check "nor when the file is refused" "$([ -e "$UNFINISHED" ] || echo gone)" gone
rm -f "${WORK:?}/check_status"

echo "== a run that was killed (INS19)"
STOPPED_MARK="$HOME_DIR/backup.stopped"
# killed_run: SIGKILL while the database is copied
killed_run() {
  : >"$WORK/stall_dump"
  rm -f "${WORK:?}/holding"
  # shellcheck disable=SC2046
  env -i PATH="$WORK/bin" HOME="$WORK" TEJENTE_HOME="$HOME_DIR" $(nightly_env) "$(command -v setsid)" \
    "$SHELL_UNDER_TEST" "$DEPLOY_DIR/tejente" backup-run >>"$ALL_OUTPUT" 2>&1 &
  killed=$!
  wait_for "$WORK/holding"
  kill -KILL -- "-$killed" 2>/dev/null || true
  wait "$killed" 2>/dev/null || true
  rm -f "${WORK:?}/stall_dump"
}
clean_nightly
set_schedule "$(one_destination)"
killed_run
check "the application is left stopped" "$(app_state):$(half_made)" stopped:1
mkdir -p "$WORK/elsewhere"
echo keep >"$WORK/elsewhere/keep"
ln -s "$WORK/elsewhere" "$NIGHTLY/.tejente-backup.link01"
echo keep >"$NIGHTLY/.tejente-backup.file01"
: >"$WORK/notices"
sched backup-run
check "the next run starts it again" "$STATUS:$(app_state):$(notices)" "0:running:$NOTICE"
contains "  and says so" "$OUT" "left stopped by a backup"
check "  what the killed one left is removed" \
  "$(find "$NIGHTLY" -maxdepth 1 -type d -name '.tejente-backup.*' | wc -l)" 0
check "  but no link, what it leads to, nor a file" \
  "$([ -L "$NIGHTLY/.tejente-backup.link01" ] && cat "$WORK/elsewhere/keep" "$NIGHTLY/.tejente-backup.file01" | tr '\n' ' ')" "keep keep "
check "  and nothing says it is still stopped" "$([ -e "$STOPPED_MARK" ] || echo gone)" gone
run -- stop
: >"$WORK/calls"
sched backup-run
check "an application the user stopped stays stopped" "$STATUS:$(app_state)" 0:stopped
check "  and is not started" "$(grep -cE ' (up|start) (.* )?app$' "$WORK/calls" || true)" 0
run -- start
killed_run
run -- stop
sched backup-run
check "  also when stopped after a killed run" "$STATUS:$(app_state)" 0:stopped

echo "== the settings a killed command left (INS18)"
clean_nightly
set_schedule "$(one_destination)"
# left <directory of the home>: what a killed `set` leaves, and what only looks like it
left() {
  echo s >"$BACKUP_CONF.tmp-Ab3dE9"
  echo s >"$BACKUP_CONF.new"
  echo mine >"$BACKUP_CONF.backup"
  ln -sfn "$HOME_DIR/.env" "$BACKUP_CONF.tmp-link01"
}
left_now() { find "$HOME_DIR" -maxdepth 1 -name 'backup.conf*' -printf '%f\n' | LC_ALL=C sort | tr '\n' ' '; }
left
set_schedule "$(one_destination)"
check "set removes them" "$STATUS:$(left_now)" "0:backup.conf backup.conf.backup backup.conf.tmp-link01 "
left
sched backup-schedule off
check "off removes them" "$STATUS:$(left_now)" "0:backup.conf.backup backup.conf.tmp-link01 "
check "  and nothing through a link" "$([ -f "$ENV_FILE" ] && echo there)" there

echo "== the service, the nightly directory and small things (INS18-INS20)"
clean_nightly
set_schedule "$(one_destination)"
stop_after="$(sed -n 's/^TimeoutStopSec=//p' "$UNITS/tejente-backup.service")"
check "systemd waits longer than starting the application and the notice take" \
  "$([ "${stop_after:-0}" -ge 750 ] && echo yes)" yes
mkdir -p "$WORK/other_disk" "$HOME_DIR/backups"
ln -s "$WORK/other_disk" "$NIGHTLY"
: >"$WORK/calls"
: >"$WORK/notices"
sched backup-run
check "a nightly directory that is a link is refused" "$STATUS:$(status_of result):$(notices)" "1:failed:$NOTICE/fail"
check "  with nothing written there, nor the application stopped" \
  "$(find "$WORK/other_disk" -mindepth 1 | wc -l):$(grep -c ' stop ' "$WORK/calls" || true)" 0:0
rm -f "${NIGHTLY:?}"
sched backup-run
sched backup-schedule off
sched status
contains "status after off says there is no schedule" "$OUT" "Nightly backups: not scheduled"
contains "  and that the last run is of before" "$OUT" "Last nightly backup, before they were removed"
refused_schedule "a bucket that is a dot" "$(one_destination | sed 's/^BACKUP_1_BUCKET=.*/BACKUP_1_BUCKET=./')" BACKUP_1_BUCKET
refused_schedule "a bucket that is two dots" "$(one_destination | sed 's/^BACKUP_1_BUCKET=.*/BACKUP_1_BUCKET=../')" BACKUP_1_BUCKET

echo "== the programs (INS21)"
clean_nightly
echo aarch64 >"$WORK/machine"
set_schedule "$(one_destination)"
contains "arm64 takes its own archives" "$(cat "$WORK/downloads" 2>/dev/null)" "rclone-v1.76.1-linux-arm64.zip"
check "  and works" "$STATUS" 0
clean_nightly
mv "$WORK/bin/unzip" "$WORK/unzip.shim"
set_schedule "$(one_destination)"
check "without unzip, python3 unpacks" "$STATUS:$([ -x "$HOME_DIR/bin/rclone" ] && echo there)" 0:there
mv "$WORK/unzip.shim" "$WORK/bin/unzip"
clean_nightly
echo riscv64 >"$WORK/machine"
set_schedule "$(one_destination)"
check "another architecture is refused" "$STATUS" 1
rm -f "${WORK:?}/machine"
clean_nightly
cp "$WORK/fixtures/rclone-v1.76.1-linux-amd64.zip" "$WORK/rclone.zip"
echo tampered >>"$WORK/fixtures/rclone-v1.76.1-linux-amd64.zip"
set_schedule "$(one_destination)"
check "an archive that does not match its checksum is refused" \
  "$STATUS:$([ -e "$HOME_DIR/bin/rclone" ] || [ -e "$BACKUP_CONF" ] || echo nothing)" 1:nothing
contains "  saying so" "$OUT" "checksum"
cp "$WORK/rclone.zip" "$WORK/fixtures/rclone-v1.76.1-linux-amd64.zip"
set_schedule "$(one_destination)"
check "the right one is taken" "$STATUS" 0
# a program changed on the disk: were it run, it would leave its mark
printf '#!/bin/sh\ntouch %s\n' "$WORK/tampered" >"$HOME_DIR/bin/rclone"
: >"$WORK/notices"
touch "$WORK/download_status"
echo 7 >"$WORK/download_status"
sched backup-run
check "a program that does not match its checksum is not run" \
  "$STATUS:$([ -e "$WORK/tampered" ] || echo not-run)" 1:not-run
check "  and the run fails with its notice" "$(notices)" "$NOTICE/fail"
rm -f "${WORK:?}/download_status"
sched backup-run
check "  it is downloaded again, and checked" "$STATUS:$([ -e "$WORK/tampered" ] || echo not-run)" 0:not-run
contains "  saying so" "$OUT" "checksum"

echo "== nothing secret reached the arguments of a program"
argv="$(cat "$WORK/argv" 2>/dev/null || true)"
output="$(cat "$ALL_OUTPUT")"
for secret in "${SECRETS_OF_SCHEDULE[@]}"; do
  lacks "not in any argument" "$argv" "$secret"
  lacks "not in any output" "$output" "$secret"
done
contains "  the recordings are those of these runs" "$argv" "rclone "

run -- help
for word in backup-schedule backup-run; do contains "help names $word" "$OUT" "tejente $word"; done

rm -f "${WORK:?}/bin/curl" "${WORK:?}/bin/systemctl" "${WORK:?}/bin/uname"
tool_path "$WORK/bin"
reset_state

echo "== the server with systemd starts only in GitHub Actions"
# a PATH with stand-ins that record and nothing that reaches Docker: even with no refusal, nothing would start
mkdir "$WORK/no-docker"
for tool in head od tr mktemp rm sed seq sleep; do ln -s "$(PATH=/usr/bin:/bin command -v "$tool")" "$WORK/no-docker/$tool"; done
for tool in docker curl; do
  printf '#!/bin/sh\necho "%s $*" >>"%s"\n' "$tool" "$WORK/server_calls" >"$WORK/no-docker/$tool"
  chmod +x "$WORK/no-docker/$tool"
done
# outside_ci <label> [assignment of GITHUB_ACTIONS]: env -i, so that the one of the runner does not arrive
outside_ci() {
  local label="$1"
  shift
  : >"$WORK/server_calls"
  STATUS=0
  # shellcheck disable=SC2016  # expanded by that shell
  OUT="$(env -i PATH="$WORK/no-docker" HOME="$WORK" "$@" SERVER_SYSTEMD=yes E2E_IMAGE=any:image "$BASH" -c \
    'set -euo pipefail; DEPLOY_DIR="$1"; . "$DEPLOY_DIR/e2e_server.sh"; e2e_start refused' _ "$DEPLOY_DIR" 2>&1)" ||
    STATUS=$?
  check "$label: refused before any image, network or container" "$STATUS:$(wc -l <"$WORK/server_calls")" 1:0
  contains "  saying why" "$OUT" "only in GitHub Actions"
}
outside_ci "on a person's computer"
outside_ci "with GITHUB_ACTIONS=false" GITHUB_ACTIONS=false
outside_ci "with CI=true alone" CI=true

echo "== no secret in output or process arguments"
argv="$(cat "$WORK/argv" 2>/dev/null || true)"
output="$(cat "$ALL_OUTPUT")"
for secret in "$PASSWORD" "$KEY" "$NEW" re_secret123 re_later123 re_other456 sk-or-typed-s3cret "$TTY_PASSWORD" \
  typed-on-tty-s3cret "${FIRST_SECRETS[@]}" "$(secret_of POSTGRES_PASSWORD)" "$(secret_of TEJENTE_VAULT_KEY)"; do
  if [ -z "$secret" ]; then echo "FAIL a secret to look for is empty"; failed=1; continue; fi
  lacks "not in any output: $(printf %q "$secret" | head -c 24)" "$output" "$secret"
  lacks "not in any argument: $(printf %q "$secret" | head -c 24)" "$argv" "$secret"
done

exit "$failed"
