# Deep links, shortcuts and intents

One parser decides what a link may open: `app/lib/core/app_links.dart`
(tests: `app/test/app_links_test.dart`). A link only ever shows a page; what
it does not recognise is ignored, since any app or web page can send one.

**Give people the full URL.** It opens the app where it is installed and the
web reader where it is not.

| Link | Opens |
|---|---|
| `https://openscroll.ink/app/#/today` | Today |
| `https://openscroll.ink/app/#/continue` | The place last read |
| `https://openscroll.ink/app/#/daf/berachos/2a` | A daf, in the edition the reader uses (`daf?tractate=Bava%20Kamma&daf=27b` too) |
| `https://openscroll.ink/app/#/search?q=<words>` | The library, searched |
| `https://openscroll.ink/app/#/library[/<shelf>[/<book>]]` | The library, a shelf, a book |
| `https://openscroll.ink/app/#/read/<sku>?file=<file>&at=<ids>&cat=<shelf>` | A volume; a page of it; a passage on the page |
| `https://openscroll.ink/app/#/learn?cal=<programme>&day=<yyyy-mm-dd>` | A day's learning in a programme; today's without `day` |
| `https://openscroll.ink/app/#/saved`, `downloads`, `chazarah`, `stats`, `print`, `settings` | That page |

`openscroll://<the same>` (`openscroll://daf/berachos/2a`) is what the app's
own widgets and shortcuts use. It does nothing where the app is not installed.

## Where the platforms take them up

| | iPhone, iPad | Android |
|---|---|---|
| Links | `SceneDelegate.swift`, `LinkInbox.swift` | `MainActivity.kt`, `AndroidManifest.xml` |
| Actions for Siri, Shortcuts, Spotlight / assistants | `AppIntents.swift` | `LearningFunctions.kt` (AppFunctions, Android 16+), `res/xml/shortcuts.xml` |
| Widgets | `OpenScrollWidgets/` (iOS 17+) | `TodayWidget.kt` |
| The day's learning, and ticks | `Shared/LearningStore.swift` | `Learning.kt` |

The app sends the day's learning out as one JSON payload
(`core/widget_payload.dart`). A tick made outside it is written to a list the
app takes in when it next runs (`TodayWidget.takeTicks`); each side only ever
writes its own key, so neither can lose the other's.

## Proving the domain

- **Apple:** `/.well-known/apple-app-site-association`, in
  `deploy/cloudflare/static/landing`. The app has `applinks:openscroll.ink`.
- **Android:** `/.well-known/assetlinks.json`, still to be added: it needs the
  SHA-256 of the key Google Play signs with (Play Console, App integrity).
  Until then `https` links open the browser; `openscroll://` works.
