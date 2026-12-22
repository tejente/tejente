#!/usr/bin/env bash
# Tests of deploy/check_image.sh with a stand-in for `docker`.
#   deploy/check_image_test.sh
set -euo pipefail
SCRIPT="$(cd "$(dirname "$0")" && pwd)/check_image.sh"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
failed=0

# `docker run` prints $FILES, `docker image inspect` prints $VARIABLES; "broken" makes either fail
mkdir "$WORK/bin"
cat >"$WORK/bin/docker" <<'STUB'
#!/usr/bin/env bash
case "$1" in
  run) out="$FILES" ;;
  image) out="$VARIABLES" ;;
  *) exit 2 ;;
esac
[ "$out" != broken ] || exit 1
printf '%s\n' "$out"
STUB
chmod +x "$WORK/bin/docker"
export PATH="$WORK/bin:$PATH"

# check <name> <files> <variables> <passes|fails>
check() {
  local got=fails
  if FILES="$2" VARIABLES="$3" "$SCRIPT" image >/dev/null 2>&1; then got=passes; fi
  if [ "$got" = "$4" ]; then echo "ok   $1"; else echo "FAIL $1: expected '$4', got '$got'"; failed=1; fi
}
files=$'/app:\n.\n..\nbin\nlib'
variables=$'PATH=/usr/bin\nLANG=C.UTF-8'

check "a clean image" "$files" "$variables" passes
check "a .env file" "$files"$'\n.env' "$variables" fails
check "a secret variable" "$files" "$variables"$'\nSECRET_KEY_BASE=abc' fails
check "a database url" "$files" "$variables"$'\nDATABASE_URL=ecto://x' fails
check "a value that only looks like a secret name" "$files" "$variables"$'\nNOTE=no-password-here' passes
check "an image that cannot be listed" broken "$variables" fails
check "an image that cannot be inspected" "$files" broken fails
check "an empty listing" "" "$variables" fails
check "no variables read" "$files" "" fails

exit "$failed"
