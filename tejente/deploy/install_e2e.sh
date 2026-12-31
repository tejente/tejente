#!/usr/bin/env bash
# The real installation, unattended, on a clean server: a Debian container with its own init, where install.sh
# installs Docker from the repository of Docker and the `tejente` command starts and operates Tejente.
#
#   deploy/install_e2e.sh
#
# E2E_IMAGE=<reference already present> installs that image instead of building one; it is not removed.
#
# The "server" is a privileged container with a Docker of its own (the socket of this machine is not given to
# it), and it takes the image under test from a registry that lives only for this run, on a network of its own.
# It publishes no port of this machine, apart from the registry on 127.0.0.1 at a free one, and removes only what
# it created, also when it fails. Needs Docker, curl and access to download.docker.com and Docker Hub.
set -euo pipefail

DEPLOY_DIR="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source-path=SCRIPTDIR source=e2e_server.sh
. "$DEPLOY_DIR/e2e_server.sh"
e2e_start tejente-e2e

step "The files of a release"
"$DEPLOY_DIR/release_assets.sh" v0.0.0 "$WORK/release"
publish "$IMAGE" tejente:e2e
clean_server --volume "$WORK/release:/release:ro"

# `$`, a quote and ` #`: compose would alter them unless .env is written right. The sign-in proves they arrived.
PASSWORD="e2e \$pass 'word' #$(head -c 8 /dev/urandom | od -An -tx1 | tr -d ' \n')"
KEY="sk-or-e2e-$(head -c 8 /dev/urandom | od -An -tx1 | tr -d ' \n')"
ADMIN=e2e-admin@example.com
installation() {
  docker exec -e TEJENTE_PUBLIC_URL=http://localhost -e TEJENTE_ADMIN_EMAIL="$ADMIN" \
    -e TEJENTE_ADMIN_PASSWORD="$PASSWORD" -e OPENROUTER_API_KEY="$KEY" \
    -e TEJENTE_IMAGE=registry:5000/tejente -e TEJENTE_TAG=e2e "$RUN-server" \
    sh -c 'cat /release/install.sh | sh -s -- --unattended --from /release'
}

step "Unattended install, as curl | sh runs it"
installation 2>&1 | tee "$WORK/install.log" || fail "the installation failed"

healthy
[ "$(server stat -c %a /opt/tejente/.env)" = 600 ] || fail ".env can be read by others"
ok ".env is readable only by its owner"

# the sign-in form with its CSRF token, then a page only the instance administrator sees
sign_in() {
  docker exec -e ADMIN="$ADMIN" -e PASSWORD="$PASSWORD" "$RUN-server" sh -euc '
    jar="$(mktemp)"
    token="$(curl -fsS -c "$jar" -b "$jar" http://localhost/log-in |
      sed -n "s/.*name=\"_csrf_token\"[^>]*value=\"\([^\"]*\)\".*/\1/p" | head -n 1)"
    printf "%s" "$PASSWORD" >"$jar.password"
    curl -sS -o /dev/null -c "$jar" -b "$jar" --data-urlencode "_csrf_token=$token" \
      --data-urlencode "user[email]=$ADMIN" --data-urlencode "user[password]@$jar.password" http://localhost/log-in
    curl -sS -o /dev/null -w "%{http_code}" -b "$jar" http://localhost/admin/networks
    rm -f "$jar" "$jar.password"'
}
[ "$(sign_in)" = 200 ] || fail "cannot sign in as the administrator with the password given"
ok "signed in as the administrator"

step "A second run keeps .env byte for byte"
before="$(server sha256sum /opt/tejente/.env)"
installation >"$WORK/second.log" 2>&1 || { cat "$WORK/second.log"; fail "the second run failed"; }
[ "$(server sha256sum /opt/tejente/.env)" = "$before" ] || fail ".env changed"
healthy

step "tejente admin"
server tejente admin "$ADMIN" | tee "$WORK/admin.log"
grep -q "is now an administrator" "$WORK/admin.log" || fail "the administrator was not granted"
if server tejente admin nobody@example.com >"$WORK/nobody.log" 2>&1; then fail "an unknown address was accepted"; fi
grep -q "No account with that e-mail" "$WORK/nobody.log" || { cat "$WORK/nobody.log"; fail "without the reason"; }
ok "promotes an account that exists, and no other"

step "tejente config"
# no space: no key of OpenRouter has one, and it is refused
if printf 'sk-or with a space' | docker exec -i "$RUN-server" tejente config set OPENROUTER_API_KEY --stdin \
  >"$WORK/space.log" 2>&1; then fail "a key with a space was accepted"; fi
grep -q "it has a space" "$WORK/space.log" || { cat "$WORK/space.log"; fail "without the reason"; }
ok "a key with a space is refused"
NEW="sk-or-new-\$x'y'#$(head -c 8 /dev/urandom | od -An -tx1 | tr -d ' \n')"
printf '%s' "$NEW" | docker exec -i "$RUN-server" tejente config set OPENROUTER_API_KEY --stdin >"$WORK/set.log"
server tejente config validate >>"$WORK/set.log"
server tejente restart >>"$WORK/set.log" 2>&1 || { cat "$WORK/set.log"; fail "restart"; }
healthy
# shellcheck disable=SC2016  # expanded inside the container of the application
inside="$(server sh -c 'docker compose -p tejente-prod exec -T app sh -c "printf %s \"\$OPENROUTER_API_KEY\""')"
[ "$inside" = "$NEW" ] || fail "the application did not get the new key as typed"
ok "the value arrived in the application as typed"
server tejente config show | tee "$WORK/show.log"
if server tejente config set TEJENTE_VAULT_KEY x >"$WORK/refused.log" 2>&1; then fail "the vault key was changed"; fi
ok "a protected variable is refused"
server tejente status | tee "$WORK/status.log"
server tejente logs >"$WORK/app.log" 2>&1
server tejente stop >"$WORK/stop.log" 2>&1
server tejente start >"$WORK/start.log" 2>&1 || { cat "$WORK/start.log"; fail "start"; }
healthy
[ "$(sign_in)" = 200 ] || fail "the data was not kept"

step "No command printed a secret"
# shellcheck disable=SC2016
secrets="$(server sh -c 'for n in POSTGRES_PASSWORD SECRET_KEY_BASE TEJENTE_VAULT_KEY; do
  sed -n "s/^$n='\''\(.*\)'\''\$/\1/p" /opt/tejente/.env; done')"
[ "$(grep -c . <<<"$secrets")" = 3 ] || fail "could not read the generated secrets"
while IFS= read -r secret; do
  if grep -qF -- "$secret" "$WORK"/*.log; then fail "a generated secret is in the output of a command"; fi
done <<<"$secrets"
for secret in "$PASSWORD" "$KEY" "$NEW"; do
  if grep -qF -- "$secret" "$WORK"/*.log; then fail "a typed secret is in the output"; fi
done
ok "neither in the output of the commands nor in the last lines of the application log"

step "All checks passed"
