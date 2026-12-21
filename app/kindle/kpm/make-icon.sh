#!/bin/sh
# Builds icon.jpg (the Kindle library "cover" for the OpenScroll entry) from
# logo.svg, and re-embeds it as the data: URI in scriptlets/OpenScroll.sh,
# which is the copy the device actually reads. Needs ImageMagick 7.
set -e
cd "$(dirname "$0")"
FONT=../../assets/fonts/Literata-Bold.ttf

# 256x384 (book-cover aspect), grayscale: the panel is 16-level gray anyway.
magick -size 256x384 xc:white \
  \( -density 600 -background none logo.svg -trim +repage -resize 168x168 -density 72 \) \
  -gravity north -geometry +0+64 -composite \
  -density 72 -font "$FONT" -pointsize 36 -fill black -gravity north -annotate +0+272 'OpenScroll' \
  -colorspace Gray -strip -quality 90 icon.jpg

b64=$(base64 -w0 icon.jpg)
tmp=$(mktemp)
sed "s|^# Icon: .*|# Icon: data:image/jpeg;base64,$b64|" scriptlets/OpenScroll.sh >"$tmp"
cat "$tmp" >scriptlets/OpenScroll.sh
rm -f "$tmp"
echo "icon.jpg rebuilt and embedded"
