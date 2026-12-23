#!/usr/bin/env bash
# Tests of deploy/previous_release.sh with a stand-in for `gh`. Needs `jq`; nothing goes to the network.
#   deploy/previous_release_test.sh
set -euo pipefail
DEPLOY_DIR="$(cd "$(dirname "$0")" && pwd)"
SCRIPT="$DEPLOY_DIR/previous_release.sh"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
failed=0

# `gh api` prints $WORK/releases.json; `gh release download <tag> ... --dir <dir>` copies $WORK/assets/<tag>/
mkdir "$WORK/bin"
cat >"$WORK/bin/gh" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
case "$1 $2" in
  "api --paginate") [ -f "$STUB/releases.json" ] || { echo "HTTP 500" >&2; exit 1; }; cat "$STUB/releases.json" ;;
  "release download")
    tag="$3"
    while [ "$1" != --dir ]; do shift; done
    cp "$STUB/assets/$tag/"* "$2/" ;;
  *) echo "unexpected: gh $*" >&2; exit 2 ;;
esac
STUB
chmod +x "$WORK/bin/gh"
export PATH="$WORK/bin:$PATH" STUB="$WORK" GITHUB_REPOSITORY=example/repo

check() {
  if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected '$3', got '$2'"; failed=1; fi
}
# prints the tag found, "none", or "error"
run() {
  local found
  rm -rf "$WORK/out"
  if ! found="$("$SCRIPT" "$WORK/out" "$@" 2>/dev/null)"; then echo error; return; fi
  echo "${found:-none}"
}
# release <tag> [flag] [asset name...]
release() {
  local tag="$1" flag="$2"
  shift 2
  jq -n --arg tag "$tag" --arg flag "$flag" \
    '{tag_name: $tag, draft: ($flag == "draft"), prerelease: ($flag == "pre"), assets: [$ARGS.positional[] | {name: .}]}' \
    --args "$@"
}
list() { jq -s . >"$WORK/releases.json"; }
assets() {
  local dir="$WORK/assets/$1"
  mkdir -p "$dir"
  for file in Caddyfile docker-compose.yml env.example; do echo "$1 $file" >"$dir/$file"; done
  (cd "$dir" && sha256sum Caddyfile docker-compose.yml env.example >SHA256SUMS)
}
# a release with the installer and the command, which the upgrade test does not download
full_assets() {
  assets "$1"
  (cd "$WORK/assets/$1" && printf '%064d  install.sh\n%064d  tejente\n' 0 0 >>SHA256SUMS)
}
ALL=(Caddyfile docker-compose.yml env.example SHA256SUMS)
for tag in v0.6.0 v0.9.0 v0.10.0; do assets "$tag"; done

check "a failing API is an error, not an absence" "$(run)" error

echo '[]' >"$WORK/releases.json"
check "no release at all" "$(run)" none

release v0.5.0 '' | list
check "a release without assets is none" "$(run v0.6.0)" none

{ release v0.10.0 '' "${ALL[@]}"; release v0.9.0 '' "${ALL[@]}"; release v0.6.0 '' "${ALL[@]}"; } | list
check "a manual run starts from the newest, by version and not by text" "$(run)" v0.10.0
check "a release starts from the newest below it" "$(run v0.10.0)" v0.9.0
check "the version being released need not be in the list" "$(run v0.11.0)" v0.10.0
check "the first release with files has no previous one" "$(run v0.6.0)" none
check "the files are downloaded" "$(run v0.10.0 >/dev/null; cat "$WORK/out/env.example")" "v0.9.0 env.example"

{ release v0.10.0 draft "${ALL[@]}"; release v0.9.0 pre "${ALL[@]}"; release v0.6.0 '' "${ALL[@]}"; } | list
check "drafts and prereleases do not count" "$(run)" v0.6.0

# two pages, as --paginate prints them
{ release v0.6.0 '' "${ALL[@]}" | jq -s .; release v0.9.0 '' "${ALL[@]}" | jq -s .; } >"$WORK/releases.json"
check "every page is read" "$(run)" v0.9.0

echo '{"message": "Bad credentials"}' >"$WORK/releases.json"
check "an answer that is not a list is an error" "$(run)" error
echo 'not json' >"$WORK/releases.json"
check "an unreadable answer is an error" "$(run)" error

release v0.9.0 '' "${ALL[@]}" | list
echo changed >>"$WORK/assets/v0.9.0/Caddyfile"
check "a file that does not verify is an error" "$(run)" error
rm "$WORK/assets/v0.9.0/Caddyfile"
check "a missing file is an error" "$(run)" error
rm -rf "$WORK/assets/v0.9.0"
check "a failing download is an error" "$(run)" error

release v0.10.0 '' "${ALL[@]}" install.sh tejente | list
full_assets v0.10.0
# the stub downloads the whole directory, and `gh` only what was asked for: neither of the two is there
check "a release that also lists the installer and the command" "$(run)" v0.10.0

exit "$failed"
