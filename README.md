# OpenScroll

An offline-first reader for the ArtScroll digital library, for **iOS,
Android, macOS, Windows, Linux, the web and Kindle** from one Flutter
codebase.

OpenScroll talks to the ArtScroll content API, caches what it fetches, and
renders the publisher's XML as a reading surface: Hebrew, English, side by
side, interlinear, or Tzuras HaDaf over the Vilna page, with the footnotes
beside the text they annotate. A downloaded volume reads, searches and
follows its citations with no network.

- **Reads** in five view modes, with Print and Modern typography.
- **Learn mode** glosses every word of the page and takes each gloss away once
  you know the word ([docs/learn-flutter.md](docs/learn-flutter.md)).
- **Read-along** follows the reader's voice through a Mishnah, on device.
- **Today** tracks Daf Yomi, Amud Yomi, Mishnah Yomi, Rambam and more, and
  opens the volume that holds today's reading.
- **Search** over everything downloaded, with transliteration folding.

## Layout

```
app/              the Flutter app (see app/README.md)
  kindle/         the Kindle port
deploy/cloudflare the web build's host: Pages, the API proxy Worker, Learn mode
docs/             design notes
brand-kit/        logo, icons and motion
```

## Quick start

```sh
cd app
flutter pub get
flutter run
flutter test
```

Flutter 3.50 or later. The web build needs the proxy in
[deploy/cloudflare](deploy/cloudflare/README.md), because ArtScroll sends no
CORS headers.

## Content and access

OpenScroll is a client. This repository contains no ArtScroll text: everything
the app shows is fetched at runtime from the publisher's API, and a device can
fetch only what the linked ArtScroll account has bought. Each install
registers its own device id. That id signs every request and decrypts every
response, so it is a credential: never share it or commit it.

OpenScroll is an independent project, not affiliated with or endorsed by
ArtScroll / Mesorah Publications.
