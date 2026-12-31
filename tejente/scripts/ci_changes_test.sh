#!/usr/bin/env bash
# Tests of scripts/ci_changes.sh on a throwaway repository. The `changes` job of CI runs them first.
#   scripts/ci_changes_test.sh
set -euo pipefail
SCRIPT="$(cd "$(dirname "$0")" && pwd)/ci_changes.sh"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
cd "$WORK"
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com
failed=0

commit() { git add -A && git commit -qm "$1"; }
# the merge commit GitHub checks out for a pull request: first parent the base, second the branch
merge() { git checkout -q --detach base && git merge -q --no-ff -m merge "$1"; }
value() { "$SCRIPT" "$1" | sed -n "s/^$2=//p"; }
check() {
  if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected '$3', got '$2'"; failed=1; fi
}

git init -q -b base
mkdir -p tejente/apps tejente/deploy/fleet tejente/docs docs/sprints .github/workflows
echo code >tejente/apps/a.ex
echo script >tejente/deploy/fleet/tejente-fleet
echo guide >tejente/docs/FLEET.md
echo jobs >.github/workflows/elixir-ci.yml
echo plan >docs/sprints/one.md
commit base

git checkout -q -b code base && echo changed >tejente/apps/a.ex && commit code
merge code
check "a change under tejente/ is tested" "$(value dev changed)" true
code_key="$(value dev key)"
check "  and does not ask for the tests of tejente-fleet" "$(value dev fleet)" false

git checkout -q code && git mv docs/sprints/one.md docs/sprints/two.md && commit finish
merge code
check "the commit that finishes a sprint keeps the key" "$(value dev key)" "$code_key"

git checkout -q -b docs base && echo more >docs/sprints/one.md && commit docs
merge docs
check "a change outside tejente/ is not tested" "$(value dev changed)" false
check "a pull request to main is always tested" "$(value main changed)" true
check "  with the tests of tejente-fleet" "$(value main fleet)" true

for file in deploy/fleet/tejente-fleet deploy/new docs/FLEET.md; do
  git checkout -q -b "fleet-${file##*/}" base && echo changed >"tejente/$file" && commit "$file"
  merge "fleet-${file##*/}"
  check "a change of tejente/$file asks for the tests of tejente-fleet" "$(value dev fleet)" true
done

git checkout -q -b workflow base && echo more >.github/workflows/elixir-ci.yml && commit workflow
merge workflow
check "a change of the workflow is tested" "$(value dev changed)" true
check "  with the tests of tejente-fleet" "$(value dev fleet)" true

git checkout -q base && echo new >tejente/apps/b.ex && commit "base moves"
merge code
check "new code in the base changes the key" "$([ "$(value dev key)" != "$code_key" ] && echo yes)" yes

git checkout -q base
check "a commit that is not a merge is tested" "$(value dev changed)" true
check "  with the tests of tejente-fleet" "$(value dev fleet)" true

git checkout -q -b first base && git rm -q -r tejente/deploy tejente/docs && commit "a base without them"
git checkout -q -b adds first && mkdir -p tejente/deploy && echo new >tejente/deploy/x && commit adds
git checkout -q --detach first && git merge -q --no-ff -m merge adds
check "a base without what they test asks for them" "$(value dev fleet)" true

exit "$failed"
