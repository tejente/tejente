#!/usr/bin/env bash
# What a pull request changes of what CI tests: `tejente/` and the workflow itself (ADR-100).
#
#   scripts/ci_changes.sh <base branch>      on the merge commit of the pull request, with its parents
#
# Prints, for $GITHUB_OUTPUT:
#   key=<tree of tejente/>-<blob of the workflow>   the same content always gives the same key
#   changed=false                                   both are the ones of the base: nothing to test
# In doubt it says `changed=true`: a pull request to `main`, or a commit that is not a merge.
set -euo pipefail
BASE="${1:?usage: ci_changes.sh <base branch>}"
WORKFLOW=.github/workflows/elixir-ci.yml

key() {
  local tree blob
  tree="$(git rev-parse --verify "$1:tejente")" && blob="$(git rev-parse --verify "$1:$WORKFLOW")" && echo "$tree-$blob"
}

head="$(key HEAD)"
changed=true
if [ "$BASE" != main ] && git rev-parse --quiet --verify 'HEAD^2' >/dev/null; then
  if base="$(key 'HEAD^1' 2>/dev/null)" && [ "$base" = "$head" ]; then changed=false; fi
fi

echo "key=$head"
echo "changed=$changed"
