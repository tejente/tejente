#!/usr/bin/env bash
# Writes the files a GitHub Release publishes to install Tejente (INS6), from the ones of this directory.
#
#   deploy/release_assets.sh <vX.Y.Z> <output directory>
#
# docker-compose.yml is pinned to the release: it runs that version unless `.env` sets TEJENTE_TAG. The template
# is named `env.example` because GitHub renames an asset whose name starts with a period, and SHA256SUMS has to
# verify with the names people download.
#
# `tejente-fleet` is published too (FL1): a package with the command, its modules and the files of this release,
# and install-fleet.sh, which installs it. Building the same release again gives the same package.
set -euo pipefail

VERSION="${1:?usage: release_assets.sh <vX.Y.Z> <output directory>}"
OUT="${2:?usage: release_assets.sh <vX.Y.Z> <output directory>}"
DEPLOY_DIR="$(cd "$(dirname "$0")" && pwd)"
# the line of the compose that names the image: the repository asks for the tag, a release carries it
# shellcheck disable=SC2016  # the text of the compose, not an expansion
REQUIRED_TAG='${TEJENTE_TAG:?set it in .env}'
# the line of the installer that a release fills with its own tag, so that it installs that release
UNPINNED='TEJENTE_RELEASE=""'

fail() { echo "release_assets: $*" >&2; exit 1; }

[[ "$VERSION" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "'$VERSION' is not a release tag (vX.Y.Z)"
matches="$(grep -cF "$REQUIRED_TAG" "$DEPLOY_DIR/docker-compose.yml" || true)"
[ "$matches" = 1 ] || fail "expected one '$REQUIRED_TAG' in docker-compose.yml, found $matches"
matches="$(grep -cxF "$UNPINNED" "$DEPLOY_DIR/install.sh" || true)"
[ "$matches" = 1 ] || fail "expected one '$UNPINNED' line in install.sh, found $matches"
matches="$(grep -cxF "$UNPINNED" "$DEPLOY_DIR/install-fleet.sh" || true)"
[ "$matches" = 1 ] || fail "expected one '$UNPINNED' line in install-fleet.sh, found $matches"
matches="$(grep -cx 'VERSION=dev' "$DEPLOY_DIR/fleet/tejente-fleet" || true)"
[ "$matches" = 1 ] || fail "expected one 'VERSION=dev' line in fleet/tejente-fleet, found $matches"

# the template of this directory is renamed; tejente/.env.example, the one of the application, keeps its name
RENAME='s#\(^\|[^/]\)\.env\.example#\1env.example#g'

mkdir -p "$OUT"
compose="$(<"$DEPLOY_DIR/docker-compose.yml")"
printf '%s\n' "${compose/"$REQUIRED_TAG"/"\${TEJENTE_TAG:-$VERSION}"}" | sed "$RENAME" \
  >"$OUT/docker-compose.yml"
sed "$RENAME" "$DEPLOY_DIR/.env.example" >"$OUT/env.example"
cp "$DEPLOY_DIR/Caddyfile" "$OUT/Caddyfile"
cp "$DEPLOY_DIR/tejente" "$OUT/tejente"
sed "s/^$UNPINNED\$/TEJENTE_RELEASE=\"$VERSION\"/" "$DEPLOY_DIR/install.sh" >"$OUT/install.sh"
sed "s/^$UNPINNED\$/TEJENTE_RELEASE=\"$VERSION\"/" "$DEPLOY_DIR/install-fleet.sh" >"$OUT/install-fleet.sh"

# the package of tejente-fleet. What it installs on a server goes in release/, with its own checksums, which say
# that those files arrived whole
package="tejente-fleet-$VERSION"
stage="$(mktemp -d)"
trap 'rm -rf "${stage:?}"' EXIT
mkdir -p "$stage/$package/release"
sed "s/^VERSION=dev\$/VERSION=$VERSION/" "$DEPLOY_DIR/fleet/tejente-fleet" >"$stage/$package/tejente-fleet"
for module in server dns; do
  mkdir -p "$stage/$package/digitalocean/$module"
  cp "$DEPLOY_DIR/fleet/digitalocean/$module/main.tf" "$DEPLOY_DIR/fleet/digitalocean/$module/.terraform.lock.hcl" \
    "$stage/$package/digitalocean/$module/"
done
for file in Caddyfile docker-compose.yml env.example install.sh tejente; do
  cp "$OUT/$file" "$stage/$package/release/$file"
done
(cd "$stage/$package/release" && sha256sum Caddyfile docker-compose.yml env.example install.sh tejente >SHA256SUMS)
# nothing of the machine that builds it: not its users, dates, permissions nor order of the files
find "$stage/$package" -type d -exec chmod 755 {} +
find "$stage/$package" -type f -exec chmod 644 {} +
chmod 755 "$stage/$package/tejente-fleet"
tar --sort=name --format=ustar --mtime='2000-01-01 00:00:00Z' --owner=0 --group=0 --numeric-owner \
  -C "$stage" -cf - "$package" | gzip -n -9 >"$OUT/$package.tar.gz"

(cd "$OUT" && sha256sum Caddyfile docker-compose.yml env.example install-fleet.sh install.sh tejente \
  "$package.tar.gz" >SHA256SUMS)
