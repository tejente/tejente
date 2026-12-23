#!/usr/bin/env bash
# Tests of deploy/release_assets.sh. Needs Docker Compose to read the generated file; it starts nothing.
#   deploy/release_assets_test.sh
set -euo pipefail
DEPLOY_DIR="$(cd "$(dirname "$0")" && pwd)"
SCRIPT="$DEPLOY_DIR/release_assets.sh"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
failed=0

check() {
  if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected '$3', got '$2'"; failed=1; fi
}
status() { if "$@" >/dev/null 2>&1; then echo passes; else echo fails; fi; }
# the image of the application that compose would run with the downloaded files, with this TEJENTE_TAG
image() {
  local dir="$WORK/install"
  rm -rf "$dir" && cp -r "$WORK/out" "$dir"
  sed -e "s/^TEJENTE_TAG=.*/TEJENTE_TAG=$1/" \
    -e 's|^TEJENTE_PUBLIC_URL=.*|TEJENTE_PUBLIC_URL=http://localhost|' \
    -e 's/^\(POSTGRES_PASSWORD\|SECRET_KEY_BASE\|TEJENTE_VAULT_KEY\|OPENROUTER_API_KEY\)=.*/\1=x/' \
    "$dir/env.example" >"$dir/.env"
  env -i PATH="$PATH" HOME="$HOME" docker compose --project-directory "$dir" -f "$dir/docker-compose.yml" \
    config --images | grep tejente
}

check "the assets are written" "$(status "$SCRIPT" v9.8.7 "$WORK/out")" passes
check "exactly these files" "$(find "$WORK/out" -mindepth 1 -printf '%f\n' | LC_ALL=C sort | paste -sd' ')" \
  "Caddyfile SHA256SUMS docker-compose.yml env.example install.sh tejente"
check "the checksums verify with the downloaded names" \
  "$(cd "$WORK/out" && status sha256sum --check --strict SHA256SUMS)" passes
check "the checksums cover every file" \
  "$(awk '{print $2}' "$WORK/out/SHA256SUMS" | LC_ALL=C sort | paste -sd' ')" \
  "Caddyfile docker-compose.yml env.example install.sh tejente"
check "the installer of a release is pinned to it" \
  "$(grep -c '^TEJENTE_RELEASE="v9.8.7"$' "$WORK/out/install.sh")" 1
check "and is otherwise the one of the repository" \
  "$(diff "$DEPLOY_DIR/install.sh" "$WORK/out/install.sh" | grep -c '^>')" 1
check "the command is the one of the repository" "$(status cmp "$DEPLOY_DIR/tejente" "$WORK/out/tejente")" passes
check "without TEJENTE_TAG the release is the one of the files" "$(image '')" "ghcr.io/tejente/tejente:v9.8.7"
check "TEJENTE_TAG still chooses another one" "$(image v1.0.0)" "ghcr.io/tejente/tejente:v1.0.0"
check "the Caddyfile is the one of the repository" \
  "$(status cmp "$DEPLOY_DIR/Caddyfile" "$WORK/out/Caddyfile")" passes
check "the copy instructions name the downloaded template" \
  "$(grep -c 'cp env\.example \.env' "$WORK/out/env.example")" 1
check "the template of the application keeps its path in the repository" \
  "$(grep -c 'tejente/\.env\.example' "$WORK/out/env.example")" 1
check "no other line of a downloaded file mentions .env.example" \
  "$(grep -h '\.env\.example' "$WORK"/out/* | grep -v 'tejente/\.env\.example' || true)" ""
check "the compose of the repository still asks for the tag" \
  "$(grep -c 'TEJENTE_TAG:?' "$DEPLOY_DIR/docker-compose.yml")" 1
printf 'x' >>"$WORK/out/Caddyfile"
check "a changed file does not verify" "$(cd "$WORK/out" && status sha256sum --check SHA256SUMS)" fails
for bad in "" 9.8.7 v9.8 latest 'v9.8.7}' v9.8.7-rc.1; do
  check "'$bad' is refused as a version" "$(status "$SCRIPT" "$bad" "$WORK/bad")" fails
done

# a copy of the directory whose compose lost the line that is pinned
mkdir "$WORK/broken" && cp "$SCRIPT" "$DEPLOY_DIR/Caddyfile" "$DEPLOY_DIR/.env.example" "$DEPLOY_DIR/install.sh" "$DEPLOY_DIR/tejente" \
  "$WORK/broken/"
sed 's/TEJENTE_TAG:?/OTHER_TAG:?/' "$DEPLOY_DIR/docker-compose.yml" >"$WORK/broken/docker-compose.yml"
check "a compose with nothing to pin is refused" \
  "$(status "$WORK/broken/release_assets.sh" v9.8.7 "$WORK/bad")" fails
cp "$DEPLOY_DIR/docker-compose.yml" "$WORK/broken/"
sed 's/^TEJENTE_RELEASE=""$/OTHER=""/' "$DEPLOY_DIR/install.sh" >"$WORK/broken/install.sh"
check "an installer with nothing to pin is refused" \
  "$(status "$WORK/broken/release_assets.sh" v9.8.7 "$WORK/bad")" fails

exit "$failed"
