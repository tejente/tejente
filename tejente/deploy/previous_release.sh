#!/usr/bin/env bash
# Finds the release the upgrade test starts from (INS7): the newest one below the version being built that has
# the install files, downloads them into the directory and verifies them.
#
#   deploy/previous_release.sh <directory> [<vX.Y.Z being released>]
#
# Prints its tag, or nothing when no release has the files. A release without SHA256SUMS does not have them.
# It downloads the three files the upgrade test uses; a release also lists the installer and the command.
# Any failure to ask, download or verify is an error, never "there is none". Needs `gh` (with GH_TOKEN), `jq`
# and GITHUB_REPOSITORY.
set -euo pipefail

DIR="${1:?usage: previous_release.sh <directory> [<version being released>]}"
CURRENT="${2:-}"
REPO="${GITHUB_REPOSITORY:?set GITHUB_REPOSITORY}"
FILES=(Caddyfile docker-compose.yml env.example)

fail() { echo "previous_release: $*" >&2; exit 1; }

# one command per assignment: a failure inside a pipeline would read as an empty list
releases="$(gh api --paginate "repos/$REPO/releases?per_page=100")" || fail "cannot list the releases of $REPO"
tags="$(jq -r '.[]
  | select((.draft | not) and (.prerelease | not))
  | select(any(.assets[]; .name == "SHA256SUMS"))
  | .tag_name | select(test("^v[0-9]+\\.[0-9]+\\.[0-9]+$"))' <<<"$releases")" || fail "unreadable list of releases"

if [ -n "$CURRENT" ] && [ -n "$tags" ]; then
  # what sorts before the current version, which may or may not have its files already
  tags="$(printf '%s\n' "$tags" "$CURRENT" | sort -uV | awk -v current="$CURRENT" '$0 == current { exit } { print }')"
fi
[ -n "$tags" ] || exit 0
tag="$(sort -V <<<"$tags" | tail -n 1)"

mkdir -p "$DIR"
patterns=()
for file in "${FILES[@]}" SHA256SUMS; do patterns+=(--pattern "$file"); done
gh release download "$tag" --repo "$REPO" --dir "$DIR" --clobber "${patterns[@]}" >&2 || fail "cannot download $tag"
for file in "${FILES[@]}"; do
  [ -f "$DIR/$file" ] || fail "$tag has SHA256SUMS but not $file"
  grep -qE "^[0-9a-f]{64}  $file\$" "$DIR/SHA256SUMS" || fail "SHA256SUMS of $tag does not cover $file"
done
(cd "$DIR" && sha256sum --check --strict --ignore-missing SHA256SUMS >&2) || fail "the files of $tag do not verify"
echo "$tag"
