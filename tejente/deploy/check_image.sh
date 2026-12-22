#!/usr/bin/env bash
# The image carries no secret nor .env (IMG2): variables are given at runtime (ADR-051).
#
#   deploy/check_image.sh <image already present>
#
# Every command is checked by itself: an image that cannot be listed or inspected is not a clean one.
set -euo pipefail

IMAGE="${1:?usage: check_image.sh <image>}"

fail() { echo "::error::$*" >&2; exit 1; }

files="$(docker run --rm --entrypoint sh "$IMAGE" -c 'ls -a /app /data/vault')" || fail "cannot list the files of the image"
grep -qx bin <<<"$files" || fail "the listing of the image has no /app/bin"
if grep -q '\.env' <<<"$files"; then fail "the image contains a .env file"; fi

variables="$(docker image inspect "$IMAGE" --format '{{range .Config.Env}}{{println .}}{{end}}')" ||
  fail "cannot inspect the image"
grep -q '^PATH=' <<<"$variables" || fail "the variables of the image were not read"
# only the names: a value must not reach the log
names="$(cut -d= -f1 <<<"$variables")"
if grep -Ei 'SECRET|PASSWORD|DATABASE_URL|OPENROUTER|VAULT_KEY|RESEND' <<<"$names"; then
  fail "the image bakes a secret variable"
fi
echo "ok   no .env file and no secret variable in $IMAGE"
