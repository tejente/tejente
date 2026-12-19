#!/usr/bin/env bash
# Proves that forbidden dependencies break compilation (architecture test).
#
# Each fixture <project>/boundary_violations/*.ex starts with two header lines:
#   # target: apps/<app>/lib/.../file.ex     where the fixture is placed
#   # expect: <extended regex>               must match the compiler output
# For each fixture, on a copy of the project with a pristine _build, the
# fixture is placed and `mix compile --warnings-as-errors` MUST fail with a
# message matching `expect`.
set -uo pipefail

PROJECT="$(cd "${1:-$(pwd)}" && pwd)"
FIXTURES="$PROJECT/boundary_violations"
[ -d "$FIXTURES" ] || { echo "no boundary_violations/ in $PROJECT"; exit 1; }

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
# anchored excludes: sparse git deps keep their own .git
rsync -a --exclude /.git --exclude /_build --exclude /boundary_violations "$PROJECT/" "$WORK/"
cd "$WORK" || exit 1
export MIX_ENV=dev
mix compile --force >/dev/null 2>&1 || { echo "baseline compile failed"; exit 1; }
# a failed compile leaves stale boundary state behind: restore this snapshot every time
cp -R _build _build.pristine

failed=0
for fixture in "$FIXTURES"/*.ex; do
  name="$(basename "$fixture")"
  target="$(sed -n 's/^# target: //p' "$fixture" | head -1)"
  expect="$(sed -n 's/^# expect: //p' "$fixture" | head -1)"
  if [ -z "$target" ] || [ -z "$expect" ]; then
    echo "FAIL $name: needs '# target:' and '# expect:' headers"; failed=1; continue
  fi

  rsync -a --delete _build.pristine/ _build/
  mkdir -p "$(dirname "$target")"
  cp "$fixture" "$target"
  out="$(mix compile --warnings-as-errors 2>&1)"; status=$?
  rm -f "$target"

  if [ $status -eq 0 ]; then
    echo "FAIL $name: compiled, the violation was NOT detected"; failed=1
  elif echo "$out" | grep -Eq "$expect"; then
    echo "ok   $name: $(echo "$out" | grep -Em1 "$expect" | sed 's/^ *//')"
  else
    echo "FAIL $name: failed for another reason:"; echo "$out" | grep -iE "warning|error" | head -3; failed=1
  fi
done
exit $failed
