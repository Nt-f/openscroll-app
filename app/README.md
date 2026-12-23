# OpenScroll for Flutter

A rewrite of the OpenScroll reader in Flutter, for **Android, iOS, macOS,
Windows, Linux and the web** from one codebase. It keeps the web app's
behaviour — the same API client, offline cache, renderer rules, search,
references and daily learning — and rebuilds the reading surface natively.

```sh
cd app
flutter pub get
flutter run                     # on whatever device is attached
flutter test                    # unit tests: protocol, renderer, search, learning
```

Flutter 3.50 (Dart 3.14) or later. The app uses `package:material_ui`, the
unbundled Material library.

## What is better than the web app

| | Web app (SvelteKit) | Flutter app |
| --- | --- | --- |
| Platforms | Browser / PWA, needs the Go proxy | Native on six platforms; the web build still works behind the proxy |
| Long volumes | Sections rendered to HTML strings, placeholders of *guessed* height, scroll-anchoring heuristics, a 20 s "arrival" overlay | Every section becomes typed blocks in one virtualised list; landing on an element is an index lookup, exact on the first frame |
| Rendering | DOMParser queue on the main thread | Parsing and layout-model building on a background isolate (`compute`) |
| Side-by-side view | Declared, but rendered nothing | Hebrew and English paired statement by statement — two columns when wide, stacked on a phone |
| Word spacing | Newlines inside phrases deleted, welding words (`Turand`) | Whitespace kept as a word boundary; footnote markers trim their own leading space |
| Selection | Highlight could sit under the translation card | Painted, padded highlight; the tapped phrase scrolls clear of the card |
| Reader mode | Pointer-gesture state machine | Card buttons plus keyboard: ← → / Space to step, Esc to leave, Ctrl/⌘+F to search |
| Notes | Dock that follows markers | Side panel on wide screens, sheet on phones, auto-scrolled to the tapped note |
| Daily learning | Chips | A "Today" page with every programme, done ticks and streaks; finishing a reading is detected and celebrated |
| Book matching for hebcal | `Shabbat` ≠ `Shabbos` | Ashkenazi/Sephardi spellings folded (`Ketubot` → `Kesubos`, `Berakhot` → `Berachos`) |
| Bookmarks | Label only | Notes on bookmarks, swipe to delete; every place is a deep link (`/read/SKU?file=…&at=…`) |
| Per-shelf view mode | One global mode | Remembered per shelf |
| Fonts | Georgia + web font | Bundled Literata and Frank Ruhl Libre (static instances), identical on every platform |

## Layout

```
lib/
  core/          stateless logic
    api.dart          signing (HMAC-SHA256), RSA device id, AES-CBC payloads, gzip
    transport*.dart   native: direct to ArtScroll with a cookie jar; web: via the proxy
    storage.dart      offline store (Hive: IndexedDB on web, files natively), zlib, TTL
    catalog.dart      shelves (categories.js) and books.json
    toc.dart          contents folding, cells, Hebrew numerals, title rules
    references.dart   <extref> → Reference
    search_engine.dart  passages, transliteration folding, concept lexicon, BM25
    daily_learning.dart hebcal tables, Oraysa, reading → volume/section
  render/
    model.dart        Block / Run / Note / SectionDoc — the layout model
    xml_renderer.dart XML → blocks (the port of XML.svelte's serialiser)
    html_renderer.dart XHTML → blocks
    tzuras_hadaf.dart Vilna page coordinate maps
  state/         ChangeNotifiers: settings, session, library, downloads, search, reader
  ui/            pages, the reader, its panels, theme
assets/data/     books.json (the catalog) and learning.json.gzip (tool/build-learning.mjs)
tool/            generators, a render inspector and the end-to-end check
```

The reader (`state/reader.dart`) holds a window of a volume's sections as a
flat list of rows — a header per section, then its blocks — and grows it as
the reader scrolls. Rows inserted above the reader are applied only when
scrolling is idle and re-anchor the list, so nothing moves under the eye.

## Building

| Target | Command | Notes |
| --- | --- | --- |
| Android | `flutter build apk` / `appbundle` | |
| iOS | `flutter build ipa` | Signing as usual |
| macOS | `flutter build macos` | Network client entitlement is set |
| Windows | `flutter build windows` | |
| Linux | `flutter build linux` | Needs `libgtk-3-dev`, `ninja-build`, `clang` |
| Web | `flutter build web --no-web-resources-cdn` | Serve behind the proxy, see below |

`.github/workflows/flutter.yml` runs the tests and builds all six targets.

PDF pages (appendices, the Vilna page in Tzuras HaDaf) render through
[pdfrx](https://pub.dev/packages/pdfrx), which bundles PDFium on every
platform.

### The web build and the proxy

ArtScroll sends no CORS headers, so the browser build talks to it through a
proxy: deploy it to **Cloudflare Pages**, where a Pages Function plays that
part — see [`../deploy/cloudflare/README.md`](../deploy/cloudflare/README.md):

```sh
flutter build web --release --no-web-resources-cdn
cd ../deploy/cloudflare && pnpm install && pnpm run deploy
```

The proxy also answers `/api/batch`, several signed API calls in one round
trip, which the web build uses for downloads.

Served either way the API is same-origin and nothing needs configuring. A proxy
on another origin can be set in **Settings → Proxy**. `--no-web-resources-cdn`
bundles CanvasKit, so an installed web app opens offline.

Native builds need no proxy: there is no browser, so no CORS, and the store's
session cookies are kept by the app's own cookie jar.

## Data

- **Offline store.** Every file is stored zlib-compressed with its fetch time;
  older than 30 days it is refreshed when online and served stale when not. A
  permission error drops the entry. Volumes are marked downloaded only once
  every file their contents name is present.
- **Presence index.** Beside the files, a `content_index` box holds each
  file's size, fetch time and last-read time, and `content_meta` each
  volume's file list (`toc:SKU`), so the Offline page can say how much of
  every volume is here without reading a byte of it. Files are *downloaded*
  (their volume is marked `dl:SKU`) or *kept from reading* (opened pages,
  and the daily-learning prefetch). A volume whose every file arrived by
  reading is marked downloaded too. With a reading limit set, the
  kept-from-reading files read longest ago are evicted; a downloaded
  volume's files, contents and search indexes never are. With "Keep pages
  I read" off, newly opened pages are held in memory for the session (up to
  64 MB) and not written; downloads and the prefetch still write.
- **Search indexes** are derived from downloaded files and stored back under
  `gen:search:SKU`, versioned by `indexVersion`.
- **Settings, recents, bookmarks, places, learning ticks** live in
  `shared_preferences`.

## Tests

`flutter test` covers:

- the protocol, against vectors produced by the web client's own code
  (`tool/protocol-vectors.mjs`): form encoding, request signature, payload
  decryption, RSA, the cookie jar;
- the renderer on real sample files, in every view mode;
- search folding and ranking, contents folding, Hebrew numerals, title rules;
- Oraysa against the original TypeScript schedule, and hebcal book matching.

`tool/e2e/mock_e2e.mjs` drives the release web build in headless Chromium
against a mock API that speaks the real protocol (and checks every request's
signature), serving sample XML from a folder you give it (not in this repository:
it is the publisher's text), and saves
screenshots of each screen.

## Working on the renderer

A local corpus of real files (fetched with your own account, never
committed) goes in `../corpus/<shelf-id>/` (one folder per shelf
id from `lib/core/catalog.dart`; companion PDFs and `tal-bav-vil-*.xml` sit
next to the daf they belong to). Two tools turn it into something to work
against:

```sh
# Every tag the renderer has no rule for, and per-file render timings
dart run tool/corpus_report.dart ../corpus --out /tmp/corpus-report.md
# (for honest timings, AOT: dart compile exe tool/corpus_report.dart -o /tmp/report)

# Screenshots of every file, in every view mode, phone and desktop, Print and Modern
flutter build web --no-web-resources-cdn
node tool/e2e/corpus_shots.mjs --web build/web --corpus ../corpus --out /tmp/shots \
    --looks print,modern [--shelf siddur] [--match 099b] [--modes both] [--scroll 0,1500]
```

`renderedTags` / `passThroughTags` in `lib/render/xml_renderer.dart` are what
the report checks against: a tag outside both sets either needs a rule or
belongs in the pass-through list.

Settings → Reading style switches between **Print** (the printed edition's
typography) and **Modern** (set for screens); `ReadingStyle.modern` in
`lib/ui/reader/block_view.dart` is where the two diverge.

## Regenerating data

```sh
# Daily-learning tables
cd tool && npm i @hebcal/core@6 @hebcal/learning@6 && node build-learning.mjs
```

The learning table covers 2025–2045; regenerate it with a later range before
then.

## E-ink (Kindle)

`OPENSCROLL_EINK=1` in the environment (the Kindle launcher sets it), or
Settings → E-ink mode on other platforms (applies at the next start), turns
on `lib/eink/`:

- **Look:** `buildEinkTheme()` — white paper, black ink, `#333` for
  secondary text, 1.5–2 px black rules instead of tinted fills, no shadows,
  ripples, scrims or transitions. `MediaQuery.disableAnimations` is set for
  the whole app; `Eink.still(context)` / `Eink.duration(...)` cover the
  app's own animations. Spinners become a still hourglass (`Busy`,
  `BusyBar`), the splash is drawn finished, fireworks and confetti are off,
  and the text cursor does not blink (`EditableText.debugDeterministicCursor`).
- **Scrolling:** `EinkScrollBehavior` — no glow, no scrollbar, no fling.
  The reader turns pages instead of scrolling: a swipe, a tap in the top
  (32 px) or bottom (44 px) strip, the wheel or Page Up/Down jumps one
  screen less about two lines.
- **Keyboard:** `EinkKeyboard` is the app's `TextInputControl`; the panel
  (English, Hebrew SI-1452, symbols) is drawn over every route by
  `EinkKeyboardHost` and reported to the page as `viewInsets.bottom`.
- **Embedder channel** `openscroll/eink` (JSON): `refresh {full: true}` after
  each route change and every N page turns (Settings → E-ink → Full
  refresh), `mode {fast: bool}` while typing or dragging.

## Releases for Windows, macOS, Linux and Android

A tag `v1.2.3` builds all four and publishes them as a GitHub release with
`latest.json` (`.github/workflows/flutter.yml`). The site's download buttons
link to the newest release's files by name, and installed copies update
themselves from it (`lib/state/app_update.dart`): only builds made with
`--dart-define=OPENSCROLL_CHANNEL=direct`, never a store's.

| | Packed by | Replaces itself by |
| --- | --- | --- |
| Windows | `windows/installer.iss` (Inno Setup, for one user) | running the new setup silently |
| macOS | `macos/release.sh` (Developer ID, notarized, not sandboxed) | swapping the bundle once it has closed |
| Linux | `linux/appimage.sh` | replacing the AppImage |
| Android | two APKs, with `src/direct`'s manifest | Android's own installer |

The secrets are listed at the head of the workflow. An installed copy accepts
nothing signed by another key, so the release key and the keystore must be
backed up.
