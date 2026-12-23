#!/bin/bash
# Packs the built Linux app as one file, an AppImage: it runs on any desktop
# with GTK, with nothing to install, and an update is one file in its place
# (lib/state/app_update.dart).
#
#   flutter build linux --release … && linux/appimage.sh build/linux/OpenScroll-x86_64.AppImage
#
# The tool and the runtime it puts at the file's head are pinned by checksum.
set -euo pipefail

OUT=$(realpath -m "${1:?usage: appimage.sh <out.AppImage>}")
APP=$(cd "$(dirname "$0")/.." && pwd)
BUNDLE=$APP/build/linux/x64/release/bundle
[[ -x $BUNDLE/openscroll ]] || { echo "no Linux build at $BUNDLE" >&2; exit 1; }

work=$(mktemp -d)
trap 'rm -rf "${work:?}"' EXIT

fetch() { # url sha256 file
  curl -fsSL --retry 3 -o "$3" "$1"
  echo "$2  $3" | sha256sum -c --quiet
}
fetch https://github.com/AppImage/appimagetool/releases/download/1.9.1/appimagetool-x86_64.AppImage \
  ed4ce84f0d9caff66f50bcca6ff6f35aae54ce8135408b3fa33abfc3cb384eb0 "$work/appimagetool"
fetch https://github.com/AppImage/type2-runtime/releases/download/20251108/runtime-x86_64 \
  2fca8b443c92510f1483a883f60061ad09b46b978b2631c807cd873a47ec260d "$work/runtime"
chmod +x "$work/appimagetool"

dir=$work/OpenScroll.AppDir
mkdir -p "$dir/usr/lib/openscroll"
cp -a "$BUNDLE/." "$dir/usr/lib/openscroll/"
cp "$APP/../brand-kit/png/app-icon-dark-512.png" "$dir/ink.openscroll.png"
ln -s ink.openscroll.png "$dir/.DirIcon"
cat >"$dir/ink.openscroll.desktop" <<'DESKTOP'
[Desktop Entry]
Type=Application
Name=OpenScroll
Comment=An offline-first reader for the ArtScroll digital library
Exec=openscroll
Icon=ink.openscroll
Categories=Education;Literature;
StartupWMClass=ink.openscroll
DESKTOP
cat >"$dir/AppRun" <<'RUN'
#!/bin/sh
exec "$(dirname "$(readlink -f "$0")")/usr/lib/openscroll/openscroll" "$@"
RUN
chmod +x "$dir/AppRun"

mkdir -p "$(dirname "$OUT")"
# Unpacked rather than mounted, as a CI machine has no FUSE.
ARCH=x86_64 APPIMAGE_EXTRACT_AND_RUN=1 "$work/appimagetool" --no-appstream --runtime-file "$work/runtime" "$dir" "$OUT"
ls -l "$OUT"
