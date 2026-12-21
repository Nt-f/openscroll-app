# OpenScroll on Kindle

Runs the Flutter app on jailbroken Kindles (built for the Paperwhite 6,
armhf, firmware 5.16.3+) through a small custom embedder,
`embedder/embedder.c`:

- Flutter's **software renderer**: no GPU needed.
- **Dirty-rectangle diffing:** each frame is compared with the screen, and
  only the changed rectangle is pushed.
- **Frame cap:** the engine's vsync is driven by the embedder and capped at
  8 fps, or 16 fps while the app reports typing or dragging. The panel can't
  show more, and every extra frame costs CPU.
- **Two backends:**

  | | `x11` (default) | `fb` (experimental) |
  |---|---|---|
  | Framework | runs; the app is a window | stopped (`stop lab126_gui`) |
  | Panel refresh | by the framework, plus FBInk full flashes | FBInk, waveform chosen per update |
  | Touch | X pointer events | evdev (grabbed) |

- **Waveforms in `fb` mode:**
  - GL16 for small updates.
  - REAGL for large ones, such as page turns.
  - DU while typing or dragging, with a GL16 clean-up of the whole screen
    afterwards.
  - A flashing GC16 full refresh whenever the app asks, and after every 16
    large updates (`OPENSCROLL_FLASH_EVERY`).
- **App control channel** `openscroll/eink` (JSON method codec):
  - `refresh {"full":true}`: full flash after the next frame, or after 400 ms
    if none comes.
  - `mode {"fast":bool}`: fast waveform and the higher frame cap while true.
- The app reads `OPENSCROLL_EINK=1` from the environment and switches to its
  e-ink look. The launcher sets it.

Every shipped binary targets the Kindle's own glibc 2.20 (`build.sh` prints
what each one needs), so nothing is statically linked or bundled.

## Build

```sh
FLUTTER=~/flutter-3.50/bin/flutter kindle/build.sh kindle    # -> build/kindle/openscroll-kindle.zip
FLUTTER=~/flutter-3.50/bin/flutter kindle/build.sh desktop   # x64 preview of the same embedder
```

It needs the [koxtoolchain](https://github.com/koreader/koxtoolchain)
`kindlehf` toolchain (`KINDLE_TC`, default
`~/x-tools/arm-kindlehf-linux-gnueabihf`).

Artifacts, all pinned:

- **Dart AOT:** `flutter assemble` compiles the release kernel, including the
  plugin registrant. Then flutter-pi's x64→armv7 `gen_snapshot` produces
  `lib/libapp.so`.
- **Engine:** flutter-pi's armv7 release engine
  ([ardera/flutter-ci](https://github.com/ardera/flutter-ci)), at the SDK's
  engine revision. Checksums are in `flutter-ci.sha256`; unlisted archives are
  refused.
- **PDFium:** `libpdfium.so` for linux-arm, at the release and sha256 that
  `pdfium_dart` pins.
- **FBInk:** [FBInk](https://github.com/NiLuJe/FBInk) v1.25.0 (GPL-3.0), built
  from source as its own `lib/libfbink.so.1` and `dlopen()`ed at runtime. Its
  license and source pointer ship in `licenses/`.

## Install

1. Unzip `openscroll-kindle.zip` into the Kindle's USB root, so that it lands
   in `extensions/openscroll`.
2. Open KUAL → OpenScroll. The menu has:
   - **Launch OpenScroll:** X mode.
   - **Launch without Kindle UI (experimental):** fb mode. Exit from the app,
     or hold the top-right corner for 4 seconds.
   - **Smoke test:** launches, saves `smoke-*.ppm` screenshots, then quits.

Data and logs go to `/mnt/us/openscroll/`. The log ends with a stats line:
frames rendered vs pushed, megapixels pushed, and the time spent diffing and
presenting.

## Updates

The Kindle build updates itself the way the web build does: an update is
found and downloaded in the background, offered with a banner ("A new
version is ready · Later · Restart"), and only applied when the reader taps
Restart. Settings → E-ink shows the build and has Check for updates.

- **App** (`lib/eink/kindle_update.dart`): checks
  `https://openscroll.ink/kindle/latest.json` (or the `pages.dev` address)
  30 s after start, then every 6 hours and on resume. The manifest's
  signature must be the release key's over
  `openscroll-kindle\n<build>\n<sha256>\n`. The package must hash to that,
  and the build must be newer than this one and not listed in
  `data/update/bad-builds`. A verified package is left in `data/update/`
  with a `ready` note. Restart exits with code 75.
- **Launcher** (`kpm/launch.sh`, `kpm/apply-update.sh`): code 75 starts
  OpenScroll again. On the way in, a waiting package is unpacked and checked
  (its `app/data/build.json` must be the signed build, newer than the
  installed one), and installed with its own `install.sh`. The previous
  build is kept in `app.prev/`. If the new build exits with an error within
  a minute of its first start, the previous one is put back and the new
  build number goes into `bad-builds`.
- **Server** (`deploy/cloudflare/src/kindle/releases.ts`): `/kindle/*` is
  served from the `KINDLE_RELEASES` KV namespace, so web deploys never touch
  it.

To release:

```sh
FLUTTER=~/flutter-3.50/bin/flutter kindle/build.sh kindle   # -> build/kindle/openscroll_<ver>_b<build>_kindlehf.kpkg
kindle/publish.sh build/kindle/openscroll_<ver>_b<build>_kindlehf.kpkg
```

- **Build number:** `build.sh` stamps the build number (the commit count)
  into the package.
- **Publishing:** `publish.sh` refuses a build made from uncommitted
  changes. It signs with `~/.config/openscroll/kindle-release.pem` (never in
  the repository; keep a backup: without it no installed Kindle can be
  updated again), uploads the package, then `latest.json`.
- **First install:** a Kindle running a build from before updates existed
  must be given an update-capable build by hand once.

## Desktop preview and scripted tests

```sh
OPENSCROLL_EINK=1 OPENSCROLL_GRAY=1 OPENSCROLL_INPUT=mouse build/kindle-desktop/openscroll
OPENSCROLL_SCRIPT="7000 tap 316 800; 12000 shot /tmp/a.ppm; 12500 quit" build/kindle-desktop/openscroll
```

Script steps are `<ms> tap X Y | drag X0 Y0 X1 Y1 | shot PATH | quit`, in
physical pixels.

## Not verified yet (needs a device)

- **X mode:** the X visual depth (8-bit gray and 24-bit are handled), how touch
  arrives, the window title the Kindle WM wants, and whether 2× is the right
  scale.
- **fb mode:** whether `stop lab126_gui` still exists on 5.16+ firmware. The
  launcher falls back to X if it doesn't.
- **Touch orientation:** FBInk v1.25.0 has no touch quirks, so axes are swapped
  only when the panel's aspect ratio disagrees with the screen's. If touches
  land in the wrong place, override with `OPENSCROLL_TOUCH=swap,mirrorx,mirrory`
  (any subset, or `none`). The log prints the touch ranges and mapping.
- **Waveforms:** whether REAGL and DU behave on the PW6's MediaTek controller.
- **Unanswered plugins:** `url_launcher` and `share_plus` get no answer
  (MissingPluginException).
