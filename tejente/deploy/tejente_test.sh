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

fresh() {
  rm -rf "${WORK:?}/opt"
  rm -f "${WORK:?}"/{calls,volumes,config_status,config_output,up_status,rpc_output}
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
KEY='sk-or-$abc #def'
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
NEW='n3w $key #1 it'\''s \d ${X}'
run_stdin "$NEW" config set OPENROUTER_API_KEY --stdin
check "from stdin it is set" "$STATUS" 0
check "and arrives as typed" "$(compose_value OPENROUTER_API_KEY)" "$NEW"
check "the other lines are kept" "$(grep -v '^OPENROUTER_API_KEY=' "$ENV_FILE")" \
  "$(grep -v '^OPENROUTER_API_KEY=' "$WORK/first.env")"
check ".env stays private" "$(stat -c %a "$ENV_FILE")" 600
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

  # a writer that stays inside the lock: its `mv` of the new file never returns
  printf '#!/bin/sh\necho "$$" >"%s"\nexec "%s" 60\n' "$WORK/holding" "$(command -v sleep)" >"$WORK/bin/mv"
  rm -f "${WORK:?}/holding"
  env -i PATH="$WORK/bin" HOME="$WORK" TEJENTE_HOME="$HOME_DIR" \
    "$SHELL_UNDER_TEST" "$DEPLOY_DIR/tejente" config set TEJENTE_JOBS_INTERVAL 7 >>"$ALL_OUTPUT" 2>&1 &
  holder=$!
  for _ in $(seq 100); do [ -s "$WORK/holding" ] && break; sleep 0.1; done
  tool_path "$WORK/bin"
  [ "$flavour" = flock ] || rm -f "${WORK:?}/bin/flock"
  run TEJENTE_LOCK_SECONDS=2 -- config set TEJENTE_JOBS_INTERVAL 8
  check "a second writer gives up after a bounded time" "$STATUS" 1
  contains "  saying why" "$OUT" "another"
  # the writer and the program it was running, by their ids
  kill -9 "$holder" "$(cat "$WORK/holding" 2>/dev/null || echo "$holder")" 2>/dev/null || true
  wait "$holder" 2>/dev/null || true
  run TEJENTE_LOCK_SECONDS=2 -- config set TEJENTE_JOBS_INTERVAL 9
  check "a killed writer leaves no lock behind" "$STATUS" 0

  # the same for two installers: the first stays where it generates the secrets
  fresh
  printf '#!/bin/sh\necho "$$" >"%s"\nexec "%s" 60\n' "$WORK/holding" "$(command -v sleep)" >"$WORK/bin/od"
  rm -f "${WORK:?}/holding"
  env -i PATH="$WORK/bin" HOME="$WORK" TEJENTE_HOME="$HOME_DIR" TEJENTE_PUBLIC_URL="$URL" \
    TEJENTE_ADMIN_EMAIL=owner@example.com TEJENTE_ADMIN_PASSWORD="$PASSWORD" OPENROUTER_API_KEY="$KEY" \
    "$SHELL_UNDER_TEST" "$DEPLOY_DIR/tejente" install --unattended >>"$ALL_OUTPUT" 2>&1 &
  holder=$!
  for _ in $(seq 100); do [ -s "$WORK/holding" ] && break; sleep 0.1; done
  tool_path "$WORK/bin"
  [ "$flavour" = flock ] || rm -f "${WORK:?}/bin/flock"
  unattended TEJENTE_LOCK_SECONDS=2
  check "a second install does not write beside the first" "$STATUS:$(written)" "1:"
  contains "  saying why" "$OUT" "another"
  kill -9 "$holder" "$(cat "$WORK/holding" 2>/dev/null || echo "$holder")" 2>/dev/null || true
  wait "$holder" 2>/dev/null || true
  unattended TEJENTE_LOCK_SECONDS=2
  check "  and installs once the first is gone" "$STATUS:$(written)" "0:written"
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
  "Resend API key" '')"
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
