#!/bin/sh
# Removes what the package installed; keeps the user's data/.
TARGET=/mnt/us/openscroll
rm -f /mnt/us/documents/OpenScroll.sh
rm -rf /mnt/us/documents/OpenScroll.sh.sdr
rm -rf "$TARGET/app" "$TARGET/licenses" "$TARGET/launch.sh"
rmdir "$TARGET" 2>/dev/null ||
    echo "Kept user data in $TARGET/data (delete it by hand to remove every trace)."
