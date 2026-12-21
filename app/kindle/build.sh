#!/usr/bin/env bash
# Builds OpenScroll for jailbroken Kindles (armhf, e.g. Paperwhite 6) or a
# desktop X11 preview of the same embedder.
#
#   kindle/build.sh kindle    -> build/kindle/openscroll_<version>_kindlehf.kpkg (KPM)
#   kindle/build.sh desktop   -> build/kindle-desktop/openscroll (x64, JIT/debug)
#
# Environment:
#   FLUTTER            flutter executable (default: flutter on PATH)
#   KINDLE_TC          kindlehf cross toolchain prefix dir
#                      (default: ~/x-tools/arm-kindlehf-linux-gnueabihf, from koxtoolchain)
#   KINDLE_CACHE       download cache (default: ~/.cache/openscroll-kindle)
#
# Artifacts (all pinned to the engine revision of the Flutter SDK in use):
#   - flutter_embedder.h, x64 debug engine: Google's official embedder zip.
#   - armv7 release engine + x64->armv7 gen_snapshot: flutter-pi's CI builds
#     (github.com/ardera/flutter-ci), tagged engine/<revision>.
#   - libpdfium.so for linux-arm: bblanchon/pdfium-binaries, the release and
#     sha256 that pdfium_dart itself pins.
set -euo pipefail

MODE=${1:-kindle}
HERE=$(cd "$(dirname "$0")" && pwd)
APP=$(cd "$HERE/.." && pwd)
FLUTTER=${FLUTTER:-flutter}
FLUTTER_ROOT=$(cd "$(dirname "$(command -v "$FLUTTER")")/.." && pwd)
CACHE=${KINDLE_CACHE:-$HOME/.cache/openscroll-kindle}
TC=${KINDLE_TC:-$HOME/x-tools/arm-kindlehf-linux-gnueabihf}
ENGINE=$(cat "$FLUTTER_ROOT/bin/internal/engine.version")

# Native-asset hooks (pdfium_dart) break when ccache shims shadow the compiler.
PATH=$(echo "$PATH" | tr ':' '\n' | grep -v ccache | paste -sd:)

log() { printf '\033[1m==> %s\033[0m\n' "$*"; }

fetch() { # url dest
  [[ -s $2 ]] && return
  mkdir -p "$(dirname "$2")"
  curl -fsSL --retry 3 -o "$2.part" "$1"
  mv "$2.part" "$2"
}

# --- downloads ------------------------------------------------------------

E=$CACHE/$ENGINE
fetch_official_embedder() {
  local d=$E/embedder-x64
  [[ -f $d/flutter_embedder.h ]] && return
  log "official linux-x64 embedder ($ENGINE)"
  fetch "https://storage.googleapis.com/flutter_infra_release/flutter/$ENGINE/linux-x64/linux-x64-embedder.zip" "$d/embedder.zip"
  (cd "$d" && unzip -oq embedder.zip)
}

fetch_flutter_ci() { # asset-basename
  local d=$E/$1
  [[ -d $d ]] && return
  log "flutter-ci $1"
  fetch "https://github.com/ardera/flutter-ci/releases/download/engine%2F$ENGINE/$1.tar.xz" "$E/$1.tar.xz"
  # Third-party binaries: only extract what flutter-ci.sha256 vouches for.
  local want got
  want=$(awk -v k="$ENGINE/$1.tar.xz" '$2 == k {print $1}' "$HERE/flutter-ci.sha256")
  got=$(sha256sum "$E/$1.tar.xz" | cut -d' ' -f1)
  if [[ -z $want && ${KINDLE_TRUST_NEW:-} == 1 ]]; then
    echo "   unpinned, add to kindle/flutter-ci.sha256: $got  $ENGINE/$1.tar.xz"
  elif [[ $want != "$got" ]]; then
    echo "flutter-ci $1: sha256 ${want:+mismatch}${want:-not pinned for engine $ENGINE} (got $got)" >&2
    rm -f "$E/$1.tar.xz"
    exit 1
  fi
  mkdir -p "$d.part" && tar -xJf "$E/$1.tar.xz" -C "$d.part" && mv "$d.part" "$d"
}

fetch_pdfium_arm() {
  local pd integ release sha
  pd=$(awk '/^  pdfium_dart:/{f=1} f&&/version:/{gsub(/"/,"",$2); print $2; exit}' "$APP/pubspec.lock")
  integ=$HOME/.pub-cache/hosted/pub.dev/pdfium_dart-$pd/lib/src/pdfium_archive_integrity.dart
  release=$(grep -o "pdfiumRelease = '[^']*'" "$integ" | cut -d"'" -f2)
  sha=$(grep -A1 "'pdfium-linux-arm.tgz'" "$integ" | tail -1 | grep -o '[0-9a-f]\{64\}')
  local d=$CACHE/pdfium-$release-linux-arm
  if [[ ! -f $d/lib/libpdfium.so ]]; then
    log "pdfium $release linux-arm"
    fetch "https://github.com/bblanchon/pdfium-binaries/releases/download/$release/pdfium-linux-arm.tgz" "$d/pdfium.tgz"
    echo "$sha  $d/pdfium.tgz" | sha256sum -c --quiet
    tar -xzf "$d/pdfium.tgz" -C "$d"
  fi
  PDFIUM_ARM=$d/lib/libpdfium.so
}

# FBInk (GPL-3.0, github.com/NiLuJe/FBInk): drives the e-ink panel. Built
# from source at a pinned tag as its own shared library, which the embedder
# dlopen()s; only its header is used at compile time.
FBINK_TAG=v1.25.0
FBINK_COMMIT=f562bc1
fetch_fbink_source() {
  FBINK_SRC=$CACHE/FBInk-$FBINK_TAG
  if [[ ! -f $FBINK_SRC/fbink.h ]]; then
    log "FBInk $FBINK_TAG source"
    rm -rf "$FBINK_SRC"
    git clone -q --depth 1 --branch "$FBINK_TAG" --recurse-submodules \
      --shallow-submodules https://github.com/NiLuJe/FBInk.git "$FBINK_SRC"
  fi
  [[ $(git -C "$FBINK_SRC" rev-parse --short=7 HEAD) == "$FBINK_COMMIT" ]] ||
    { echo "FBInk checkout is not $FBINK_TAG ($FBINK_COMMIT)" >&2; exit 1; }
}

build_fbink_kindle() {
  fetch_fbink_source
  FBINK_SO=$FBINK_SRC/Release/libfbink.so.1.0.0
  [[ -f $FBINK_SO ]] && return
  log "build FBInk (armhf)"
  # Serial: the parallel build races on its bundled dependencies.
  (cd "$FBINK_SRC" && PATH=$TC/bin:$PATH make sharedlib SHARED=1 KINDLE=1 \
    MINIMAL=1 IMAGE=1 CROSS_TC=arm-kindlehf-linux-gnueabihf >/dev/null)
  [[ -f $FBINK_SO ]] || { echo "FBInk build failed" >&2; exit 1; }
}

# --- builds ---------------------------------------------------------------

common_bundle() { # out-dir
  mkdir -p "$1/lib" "$1/data"
  cp "$FLUTTER_ROOT/bin/cache/artifacts/engine/linux-x64/icudtl.dat" "$1/data/"
}

build_desktop() {
  fetch_official_embedder
  fetch_fbink_source
  local out=$APP/build/kindle-desktop
  log "flutter build bundle (debug)"
  (cd "$APP" && "$FLUTTER" build bundle --debug >/dev/null)
  common_bundle "$out"
  rm -rf "$out/data/flutter_assets"
  cp -r "$APP/build/flutter_assets" "$out/data/"
  cp "$E/embedder-x64/libflutter_engine.so" "$out/lib/"
  # x64 pdfium from the native-assets build above, if present.
  local pdf
  pdf=$(find "$APP/build" "$APP/.dart_tool" -path '*linux*' -name libpdfium.so 2>/dev/null | head -1 || true)
  [[ -n $pdf ]] && cp "$pdf" "$out/lib/"
  log "compile embedder (x64)"
  cc -O2 -Wall -Wextra -std=gnu11 -I"$E/embedder-x64" -I"$FBINK_SRC" \
    -o "$out/openscroll" "$HERE/embedder/embedder.c" \
    -L"$out/lib" -lflutter_engine -Wl,-rpath,'$ORIGIN/lib' -ldl -lpthread
  log "done: OPENSCROLL_INPUT=mouse $out/openscroll  (OPENSCROLL_GRAY=1 for e-ink look)"
}

build_kindle() {
  fetch_official_embedder
  fetch_flutter_ci engine-armv7-generic-release
  fetch_flutter_ci gen-snapshot-Linux-X64-armv7-generic-release
  fetch_pdfium_arm
  build_fbink_kindle

  # KPM package staging dir: manifest, scripts, app/ (installed to
  # /mnt/us/openscroll/app), licenses/.
  local out=$APP/build/kindle/pkg
  local bundle=$out/app
  rm -rf "$APP/build/kindle"
  mkdir -p "$bundle"

  # Kernel compile with the Linux plugin registrant, exactly as `flutter build
  # linux --release` does it, then AOT for armv7 with flutter-ci's gen_snapshot.
  log "flutter assemble (release kernel)"
  local asm=$APP/build/kindle-assemble
  rm -rf "$asm" && mkdir -p "$asm"
  (cd "$APP" && "$FLUTTER" assemble --no-version-check --output="$asm" \
    -dTargetPlatform=linux-x64 -dBuildMode=release -dTargetFile=lib/main.dart \
    -dTreeShakeIcons=true release_bundle_linux-x64_assets >/dev/null)
  # The release kernel lives in the build dir that carries this target's stamp
  # (debug builds leave a much larger, JIT-only app.dill next to it).
  local stamp dill
  stamp=$(ls -t "$APP"/.dart_tool/flutter_build/*/release_bundle_linux-x64_assets.stamp | head -1)
  dill=$(dirname "$stamp")/app.dill
  [[ -s $dill ]] || { echo "no release app.dill from flutter assemble" >&2; exit 1; }

  log "gen_snapshot armv7"
  mkdir -p "$bundle/lib"
  "$E/gen-snapshot-Linux-X64-armv7-generic-release/gen_snapshot" \
    --deterministic --snapshot_kind=app-aot-elf \
    --elf="$bundle/lib/libapp.so" --strip "$dill"
  [[ -s $bundle/lib/libapp.so ]] || { echo "gen_snapshot produced nothing" >&2; exit 1; }

  common_bundle "$bundle"
  cp -r "$asm/flutter_assets" "$bundle/data/"
  # The Kindle's glibc 2.20 mis-relocates this LLD layout; see the script.
  python3 -I "$HERE/fix_rel_layout.py" \
    "$E/engine-armv7-generic-release/libflutter_engine.so" "$bundle/lib/libflutter_engine.so"
  python3 -I "$HERE/fix_rel_layout.py" "$PDFIUM_ARM" "$bundle/lib/libpdfium.so"
  "$TC/bin/arm-kindlehf-linux-gnueabihf-strip" -o "$bundle/lib/libfbink.so.1" "$FBINK_SO"
  mkdir -p "$out/licenses"
  cp "$FBINK_SRC/LICENSE" "$out/licenses/FBInk-LICENSE"
  echo "FBInk $FBINK_TAG, source: https://github.com/NiLuJe/FBInk/tree/$FBINK_TAG" \
    >"$out/licenses/FBInk-SOURCE"

  # Current HTTPS roots; launch.sh bind-mounts them over the firmware bundle.
  local ca
  for ca in /etc/pki/tls/certs/ca-bundle.crt /etc/ssl/certs/ca-certificates.crt; do
    [[ -f $ca ]] && { cp "$ca" "$bundle/data/cacert.pem"; break; }
  done

  log "compile embedder (armhf)"
  local cc=$TC/bin/arm-kindlehf-linux-gnueabihf-gcc
  # X11 headers are architecture-neutral; libX11 itself is dlopen()ed.
  local xinc=$APP/build/kindle-xinc
  mkdir -p "$xinc" && ln -sfn /usr/include/X11 "$xinc/X11"
  "$cc" -O2 -march=armv7-a -mfpu=neon -mfloat-abi=hard -Wall -Wextra -std=gnu11 \
    -I"$E/embedder-x64" -I"$FBINK_SRC" -isystem "$xinc" \
    -o "$bundle/openscroll" "$HERE/embedder/embedder.c" \
    -L"$bundle/lib" -lflutter_engine -Wl,-rpath,'$ORIGIN/lib' -ldl -lpthread
  "$TC/bin/arm-kindlehf-linux-gnueabihf-strip" "$bundle/openscroll"
  "$cc" -O2 -shared -fPIC -Wl,-soname,libgio-2.0.so.0 \
    -o "$bundle/lib/libgio-2.0.so.0" "$HERE/embedder/gio_stub.c"

  # Everything must run on the PW6's glibc 2.20.
  local f max
  for f in "$bundle/openscroll" "$bundle"/lib/*.so*; do
    max=$("$TC/bin/arm-kindlehf-linux-gnueabihf-objdump" -T "$f" 2>/dev/null |
      grep -o 'GLIBC_[0-9.]*' | sort -uV | tail -1 || true)
    printf '   %-22s needs %s\n' "$(basename "$f")" "${max:-nothing}"
  done

  cp -r "$HERE/kpm/." "$out/"
  chmod +x "$out/"*.sh "$out/scriptlets/"*.sh "$bundle/openscroll"
  local ver pkg build commit
  ver=$(python3 -I -c 'import json,sys; print(".".join(map(str, json.load(open(sys.argv[1]))["version"])))' "$out/manifest.json")
  # The build number orders releases for the updater (lib/eink/
  # kindle_update.dart): the commit count, so it only ever grows. A tree
  # with uncommitted changes is built, but marked, and publish.sh refuses it.
  build=$(git -C "$APP" rev-list --count HEAD)
  commit=$(git -C "$APP" rev-parse --short HEAD)
  [[ -z $(git -C "$APP" status --porcelain) ]] || commit="$commit-dirty"
  printf '{"build": %s, "version": "%s", "commit": "%s"}\n' "$build" "$ver" "$commit" >"$bundle/data/build.json"
  pkg=$APP/build/kindle/openscroll_${ver}_b${build}_kindlehf.kpkg
  # A .kpkg is a gzipped tar of the package directory, manifest at the root.
  (cd "$out" && tar -czf "$pkg" --owner=0 --group=0 *)
  log "done: $pkg  (on the Kindle: kpm install /mnt/us/$(basename "$pkg"))"
}

case $MODE in
  kindle) build_kindle ;;
  desktop) build_desktop ;;
  *) echo "usage: $0 [kindle|desktop]" >&2; exit 2 ;;
esac
