#!/bin/sh
# Runs from the unpacked package directory when the package is installed.
# KPM >= 0.3.0 passes "upgrade" as $1 when this replaces an existing version.
set -e

TARGET=${OPENSCROLL_TARGET:-/mnt/us/openscroll}
SCRIPTLET=${OPENSCROLL_SCRIPTLET:-/mnt/us/documents/OpenScroll.sh}

echo "Installing OpenScroll to $TARGET ${1:+($1)}"
mkdir -p "$TARGET/data"

# The CA bundle launch.sh binds over the firmware's comes from app/: take
# any such mount down before app/ is replaced, or it would point at a deleted
# file and leave the Kindle with no CA bundle at all.
CA=/etc/ssl/certs/ca-certificates.crt
CA_REAL=$CA
if [ -L "$CA" ]; then
    t=$(readlink "$CA")
    case $t in
        /*) CA_REAL=$t ;;
        *) CA_REAL=$(dirname "$CA")/$t ;;
    esac
fi
for p in "$CA_REAL" "$CA"; do
    n=0
    while grep -q " $p " /proc/mounts 2>/dev/null && [ $n -lt 5 ]; do
        umount "$p" 2>/dev/null || umount -l "$p" 2>/dev/null
        n=$((n + 1))
    done
done

# app/ and licenses/ belong to the package: replaced wholesale so an upgrade
# never leaves stale libraries behind. data/ (settings, downloads, the
# ArtScroll registration) is never touched by an install or upgrade.
rm -rf "$TARGET/app" "$TARGET/licenses"
cp -rf ./app ./licenses "$TARGET/"
cp -f ./launch.sh "$TARGET/launch.sh"
cp -f ./apply-update.sh "$TARGET/apply-update.sh"
chmod 755 "$TARGET/launch.sh" "$TARGET/apply-update.sh" "$TARGET/app/openscroll" 2>/dev/null || true

# Delete-then-copy with a beat in between, so the library indexer sees a new
# document and picks up the current name and icon.
if [ -f "$SCRIPTLET" ]; then
    rm -f "$SCRIPTLET"
    sleep 1
fi
cp -f ./scriptlets/OpenScroll.sh "$SCRIPTLET"
echo "Done. Open \"OpenScroll\" from the Kindle library."
