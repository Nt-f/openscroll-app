#!/bin/sh
# Installs an update the app downloaded and verified (lib/eink/
# kindle_update.dart), then starts OpenScroll again. launch.sh runs this
# from a copy in /tmp when data/update/ready names a package: the install
# replaces launch.sh and this file, which a shell must not be reading from.
#
#   data/update/ready         "<build> <package file>", written by the app
#   data/update/just-updated  "<new build> <old build>": launch.sh rolls back
#                             if the new build fails at its first start
#   app.prev/                 the build before, kept for that rollback
TARGET=${OPENSCROLL_TARGET:-/mnt/us/openscroll}
DATA="$TARGET/data"
U="$DATA/update"
LOG="$DATA/openscroll.log"
log() { echo "--- $(date '+%F %T') update: $*" >>"$LOG"; }

build_of() { grep -o '"build": *[0-9]*' "$1" 2>/dev/null | grep -o '[0-9]*$'; }

relaunch() { exec /bin/sh "$TARGET/launch.sh" "$@"; }

read -r BUILD FILE <"$U/ready"
# Consumed before anything else: a package that fails to install is tried
# once, not at every start.
rm -f "$U/ready"
PKG="$U/$FILE"
STAGE="$U/staged"
CURRENT=$(build_of "$TARGET/app/data/build.json")

case $FILE in
    openscroll_*_kindlehf.kpkg) ;;
    *) log "refusing package name '$FILE'"; relaunch "$@" ;;
esac
if [ ! -f "$PKG" ]; then
    log "package $FILE is missing"
    relaunch "$@"
fi

rm -rf "$STAGE"
mkdir -p "$STAGE"
if ! tar -xzf "$PKG" -C "$STAGE" 2>>"$LOG"; then
    log "could not unpack $FILE"
    rm -rf "$STAGE" "$PKG"
    relaunch "$@"
fi

# The package must be the build the app verified, and newer than this one:
# the signature the app checked names the build, and so does the package.
STAGED=$(build_of "$STAGE/app/data/build.json")
if [ -z "$STAGED" ] || [ "$STAGED" != "$BUILD" ] || [ -z "$CURRENT" ] || [ "$STAGED" -le "$CURRENT" ] || [ ! -f "$STAGE/install.sh" ]; then
    log "package $FILE is build '${STAGED:-?}', expected $BUILD newer than ${CURRENT:-?}; not installed"
    rm -rf "$STAGE" "$PKG"
    relaunch "$@"
fi

log "installing build $BUILD over $CURRENT"
rm -rf "$TARGET/app.prev"
mv "$TARGET/app" "$TARGET/app.prev"
if (cd "$STAGE" && /bin/sh ./install.sh upgrade) >>"$LOG" 2>&1 && [ -x "$TARGET/app/openscroll" ]; then
    echo "$BUILD $CURRENT" >"$U/just-updated"
    log "build $BUILD installed"
else
    log "install failed; keeping build $CURRENT"
    rm -rf "$TARGET/app"
    mv "$TARGET/app.prev" "$TARGET/app"
    echo "$BUILD" >>"$U/bad-builds"
fi
rm -rf "$STAGE" "$PKG"
relaunch "$@"
