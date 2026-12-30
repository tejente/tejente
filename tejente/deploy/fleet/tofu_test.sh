#!/usr/bin/env bash
# The modules of deploy/fleet/digitalocean/ with the real OpenTofu:
#   deploy/fleet/tofu_test.sh
#
# 1. `tofu fmt` and `tofu test`, with a simulated provider.
# 2. `tejente-fleet create` and `destroy` with the real OpenTofu and the real provider of DigitalOcean, against
#    fake_digitalocean.py on 127.0.0.1 and the servers of server_stubs.sh (the part `real` of fleet_test.sh).
#
# Nothing here can reach DigitalOcean: the token is false, the address of the API is the one of the stand-in, and
# every run of OpenTofu has a proxy that answers nothing, but for 127.0.0.1.
#
# Downloads, checked against the checksums of tejente-fleet and of the lock files, unless they are given:
# OpenTofu and age from their releases (FLEET_TEST_ARCHIVES=<directory that holds the archives>), and the
# provider from registry.opentofu.org (FLEET_TEST_PROVIDERS=<directory of `tofu providers mirror`>). With both,
# nothing is downloaded. Needs python3, git, jq, ssh-keygen.
set -euo pipefail
FLEET_DIR="$(cd "$(dirname "$0")" && pwd)"
SCRIPT="$FLEET_DIR/tejente-fleet"
[ "$(uname -s)" = Linux ] || { echo "these tests run on Linux"; exit 1; }
case "$(uname -m)" in x86_64 | amd64) ARCH=amd64 ;; *) ARCH=arm64 ;; esac
UPPER="$(printf '%s' "$ARCH" | tr '[:lower:]' '[:upper:]')"

OWN="$(mktemp -d)"
trap 'rm -rf "${OWN:?}"' EXIT
pin_of() { sed -n "s/^$1=//p" "$SCRIPT"; }

# archive <name> <url> <checksum>: into $OWN/archives, from FLEET_TEST_ARCHIVES when it is there
archive() {
  mkdir -p "$OWN/archives"
  if [ -f "${FLEET_TEST_ARCHIVES:-/nonexistent}/$1" ]; then
    cp "$FLEET_TEST_ARCHIVES/$1" "$OWN/archives/"
  else
    echo "downloading $1 from its release"
    curl --proto '=https' --proto-redir '=https' --tlsv1.2 -fsSL --max-time 600 -o "$OWN/archives/$1" "$2"
  fi
  [ "$(sha256sum <"$OWN/archives/$1" | cut -d' ' -f1)" = "$3" ] || { echo "FAIL $1 does not match its checksum"; exit 1; }
}
tofu_version="$(pin_of TOFU_VERSION)"
tofu_archive="tofu_${tofu_version#v}_linux_$ARCH.tar.gz"
archive "$tofu_archive" "https://github.com/opentofu/opentofu/releases/download/$tofu_version/$tofu_archive" \
  "$(pin_of "TOFU_LINUX_${UPPER}_SHA256")"
age_version="$(pin_of AGE_VERSION)"
age_archive="age-$age_version-linux-$ARCH.tar.gz"
archive "$age_archive" "https://github.com/FiloSottile/age/releases/download/$age_version/$age_archive" \
  "$(pin_of "AGE_LINUX_${UPPER}_SHA256")"
mkdir "$OWN/bin" "$OWN/home" "$OWN/tmp"
tar -xzf "$OWN/archives/$tofu_archive" -C "$OWN/bin" tofu
TOFU="$OWN/bin/tofu"
: >"$OWN/tofurc"

# every run of OpenTofu here: its own home, nothing of the user, and no way out
NO_WAY_OUT=(HTTPS_PROXY=http://127.0.0.1:1 HTTP_PROXY=http://127.0.0.1:1 https_proxy=http://127.0.0.1:1
  http_proxy=http://127.0.0.1:1 NO_PROXY=127.0.0.1 no_proxy=127.0.0.1)
own_env() { env -i PATH=/usr/bin:/bin HOME="$OWN/home" TMPDIR="$OWN/tmp" TF_CLI_CONFIG_FILE="$OWN/tofurc" TF_IN_AUTOMATION=1 "$@"; }

MIRROR="${FLEET_TEST_PROVIDERS:-}"
if [ -z "$MIRROR" ]; then
  MIRROR="$OWN/providers"
  echo "downloading the provider of DigitalOcean from registry.opentofu.org"
  mkdir "$OWN/mirror_of"
  cp "$FLEET_DIR/digitalocean/server/main.tf" "$FLEET_DIR/digitalocean/server/.terraform.lock.hcl" "$OWN/mirror_of/"
  (cd "$OWN/mirror_of" && own_env timeout 900 "$TOFU" providers mirror -platform="linux_$ARCH" "$MIRROR")
fi
# where OpenTofu looks for providers before it asks the registry
mkdir -p "$OWN/home/.terraform.d"
cp -R "$MIRROR" "$OWN/home/.terraform.d/plugins"

status=0
if "$TOFU" fmt -check -recursive "$FLEET_DIR/digitalocean"; then echo "ok   tofu fmt"; else echo "FAIL tofu fmt"; status=1; fi
if cmp -s "$FLEET_DIR/digitalocean/server/.terraform.lock.hcl" "$FLEET_DIR/digitalocean/dns/.terraform.lock.hcl"; then
  echo "ok   both modules lock the same provider"
else
  echo "FAIL the lock files differ"
  status=1
fi

ENCRYPTION='key_provider "pbkdf2" "test" {
passphrase = "a passphrase of the tests, of no value"
}
method "aes_gcm" "test" {
keys = key_provider.pbkdf2.test
}
state {
method = method.aes_gcm.test
}
plan {
method = method.aes_gcm.test
}'
for module in server dns; do
  echo "== tofu test of $module"
  cp -R "$FLEET_DIR/digitalocean/$module" "$OWN/$module"
  (
    cd "$OWN/$module"
    own_env "${NO_WAY_OUT[@]}" TF_ENCRYPTION="$ENCRYPTION" "$TOFU" init -input=false -no-color -backend=false \
      -lockfile=readonly >"$OWN/$module.init" || { cat "$OWN/$module.init"; exit 1; }
    own_env "${NO_WAY_OUT[@]}" TF_ENCRYPTION="$ENCRYPTION" timeout 600 "$TOFU" test -no-color
  ) || { echo "FAIL tofu test of $module"; status=1; }
done

echo "== create and destroy with the real OpenTofu and provider, against the stand-in"
SHELL_UNDER_TEST=dash PART=real FLEET_TEST_ARCHIVES="$OWN/archives" FLEET_TEST_TOFU="$TOFU" \
  FLEET_TEST_PROVIDERS="$MIRROR" timeout 900 bash "$FLEET_DIR/fleet_test.sh" >"$OWN/real.log" 2>&1 || status=1
grep -v '^ok ' "$OWN/real.log" || true
echo "== $(grep -c '^ok ' "$OWN/real.log" || true) ok, $(grep -c '^FAIL ' "$OWN/real.log" || true) FAIL"
exit "$status"
