#!/bin/bash
# Publishes a Kindle build as the update every installed copy will be offered
# (lib/eink/kindle_update.dart): signs it with the release key and puts it,
# and a new latest.json, in the KINDLE_RELEASES KV namespace that
# /kindle/* serves (deploy/cloudflare/src/kindle/releases.ts).
#
#   kindle/publish.sh build/kindle/openscroll_<version>_b<build>_kindlehf.kpkg
#
# Needs: the release key (KINDLE_RELEASE_KEY, default
# ~/.config/openscroll/kindle-release.pem, never in the repository), openssl,
# and wrangler signed in to the account (run from deploy/cloudflare).
#
# The package goes up first and latest.json last, so no Kindle is ever
# pointed at a package that is not there yet.
set -euo pipefail

PKG=$(realpath "${1:?usage: publish.sh <package.kpkg>}")
KEY=${KINDLE_RELEASE_KEY:-$HOME/.config/openscroll/kindle-release.pem}
NAMESPACE=9cd960a558af4ffebc27e4df9698d712 # KINDLE_RELEASES in deploy/cloudflare/wrangler.jsonc
HERE=$(cd "$(dirname "$0")" && pwd)
CF=$HERE/../../deploy/cloudflare

[[ -f $PKG ]] || { echo "no package at $PKG" >&2; exit 1; }
[[ -f $KEY ]] || { echo "no release key at $KEY" >&2; exit 1; }

info=$(tar -xzOf "$PKG" ./app/data/build.json 2>/dev/null || tar -xzOf "$PKG" app/data/build.json)
build=$(python3 -I -c 'import json,sys; print(int(json.loads(sys.argv[1])["build"]))' "$info")
version=$(python3 -I -c 'import json,sys; print(json.loads(sys.argv[1])["version"])' "$info")
commit=$(python3 -I -c 'import json,sys; print(json.loads(sys.argv[1]).get("commit",""))' "$info")
[[ $commit != *-dirty ]] || { echo "build $build was made from uncommitted changes ($commit); commit and rebuild" >&2; exit 1; }

name=openscroll_${version}_b${build}_kindlehf.kpkg
size=$(stat -c %s "$PKG")
# KV takes values up to 25 MiB.
((size < 25 * 1024 * 1024)) || { echo "package is $size bytes: over KV's 25 MiB" >&2; exit 1; }
sha=$(sha256sum "$PKG" | cut -d' ' -f1)
# The statement the app verifies (KindleUpdate.statement): build and checksum.
signature=$(printf 'openscroll-kindle\n%s\n%s\n' "$build" "$sha" | openssl dgst -sha256 -sign "$KEY" | base64 -w0)

manifest=$(python3 -I -c '
import json, sys, datetime
b, v, c, n, s, h, g = sys.argv[1:]
print(json.dumps({"build": int(b), "version": v, "commit": c, "file": n, "size": int(s), "sha256": h,
                  "signature": g, "published": datetime.datetime.now(datetime.timezone.utc).isoformat(timespec="seconds")}, indent=2))
' "$build" "$version" "$commit" "$name" "$size" "$sha" "$signature")

echo "publishing build $build ($version, $commit), $size bytes, sha256 $sha"
cd "$CF"
pnpm exec wrangler kv key put --remote --namespace-id="$NAMESPACE" "pkg:$name" --path "$PKG"
tmp=$(mktemp)
trap 'rm -f "$tmp"' EXIT
printf '%s\n' "$manifest" >"$tmp"
pnpm exec wrangler kv key put --remote --namespace-id="$NAMESPACE" latest.json --path "$tmp"
echo "done: https://openscroll.ink/kindle/latest.json now offers build $build"
