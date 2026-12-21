# Learn mode (Flutter app + Cloudflare)

A view mode beside Hebrew, English, Side by side, Interlinear and Tzuras
HaDaf. It draws the Hebrew page with a short English gloss under **every
word**, and takes each gloss away once the reader has learned that word.

This is a rewrite of an earlier web app's Learn mode. Its lessons are kept,
and listed under [Lessons kept](#lessons-kept).

## What the reader sees

- **The Hebrew page, word over gloss.** Choose *Learn* in the display sheet.
  Tap a bare word once for a **hint**, again for its **translation**, and a
  third time to cover it again. Asking for the translation sets the word
  back; a hint does not. Tap a glossed word, or long-press any word, for the
  phrase's translation card, as in every other view.
- **On the Tzuras HaDaf page.** Turn on *Glosses on the page* in the display
  sheet (or in Settings). Tiny glosses are drawn in the leading above each
  printed Gemara word that the reader has not learned yet. They fade in with
  zoom: at a size where they would be noise over the letters, they are not
  drawn.
- **Word review** (Settings → Learn, or the display sheet). The words the
  reader asks about most, or that stay weakest, as flashcards. Each card
  shows the word in the line it was met in, then its meaning, then *knew it*
  or *didn't know*. The answer feeds the same counts and schedules that
  reading does.
- **Calibration.** Ten words from each frequency band, commonest first; the
  reader taps the ones they know. It can be redone any time.

## Architecture

```
app (any platform)                       Cloudflare Pages Functions
──────────────────                       ──────────────────────────
tokenise the phrase (core/learn_text)
POST /learn/segments ───────────────────▶ validate: caps, Hebrew-only tokens
  {segments:[{id, tokens, english}]}      key = sha256(prompt v, model, tokens, English)
                                          KV hit? ──▶ answer (one KV read)
                                          miss: per-IP limit ──▶ Workers AI,
                                            6 phrases a call, 4 calls at once
                                          sanitise ──▶ KV (only if complete):
                                            [[{i, lemma, gloss, hint}…]…]
merge BY INDEX onto own tokens ◀────────── {segments:[{id, words}|{id, error}]}
keep in Hive (ContentStore 'gen:learn:…')

count, schedule, decide (core/learn_model)
POST /learn/progress ───────────────────▶ x-artscroll-device: token
  {epoch, since, entries, calib}          store page for that token ─▶ "User ID: N"
                                          anon = HMAC(LEARN_ID_SECRET, N)
                                          D1 upsert: counters MAX, schedule latest-write
merge the same way ◀────────────────────── rows changed since the cursor
```

| | |
| --- | --- |
| `app/lib/core/learn_text.dart` | Tokeniser, counting forms, the merge by index, digest, the stable hash |
| `app/lib/core/learn_model.dart` | Entries and their merge, both mechanics, bands, floors, calibration. Pure, with an injected clock |
| `app/lib/core/learn_client.dart` | HTTP to `/learn/*`: splitting to the server's caps, errors that say what is wrong |
| `app/lib/state/learn.dart` | `LearnStore` (progress in Hive, per-sitting decisions, reveals, examples, sync), `LearnAnalyses` (memo, device cache, backoff), `LearnSyncDriver` |
| `app/lib/ui/reader/learn_view.dart` | The paragraph drawn word over gloss, the glosses on the Vilna page, the "unavailable" notice |
| `app/lib/ui/learn_pages.dart`, `learn_settings.dart` | Calibration, the review deck, the display-sheet panel, Settings → Learn |
| `app/l10n/learn_strings.dart` | The mode's strings in English, Hebrew and Yiddish |
| `app/tool/build_learn_bands.dart` | Builds `assets/data/learn_bands.json` from a local corpus |
| `deploy/cloudflare/src/learn/*` | `analyse.ts` (contract, prompt, parse, sanitise), `segments.ts` (cache), `progress.ts` (sync), `account.ts`, `ratelimit.ts` |
| `deploy/cloudflare/functions/learn/*` | The two routes |
| `deploy/cloudflare/scripts/bench-learn.ts` | The model benchmark |

### Why the glosses are a pass over the page

The render runs on a background isolate and runs again on every change of
view. The analysis is a network round trip, memoised separately and kept on
the device. So `ViewMode.learn` renders the ordinary Hebrew page. `BlockView`
then hands each Hebrew paragraph (`learnable`) to `LearnParagraph`, which
draws it from the render's own runs and matches the words to the analysis
when it arrives (`alignTokens`). Every word cell reserves its gloss line from
the first frame, so a page does not move when its analysis lands or a word
is learned.

Footnote markers are left out of Learn paragraphs: their digits would be
tokenised and glossed. The notes panel still lists the notes.

### Counting

A word's **form** is its bare letters: points, accents and punctuation
removed, and final letters folded. Each occurrence (file, phrase, index)
counts once while the app runs. A paragraph laid out again as the list
scrolls does not count again, and neither does reopening the same daf five
times in an evening. Coming back after the app restarts does count.

Whether an occurrence is glossed is decided **once per sitting** when the
reader reaches it, and then held. If every word on the page were re-judged
as the reader crossed a threshold, glosses would vanish under their eyes. A
change of dial clears these decisions, so the dial takes effect at once.

### The two mechanics (Settings → Learn → How words are learned)

**By readings** (the web app's model):

```
strength = net(form) + lemmaWeight × max(0, net(lemma) − net(form)) + band start
net(x)   = readings − 2 × asks
```

A word becomes eligible once `strength ≥ hideAfter`. Of the eligible words, a
share of `hideRate × (1 + over)` goes, and which words go first is fixed by
a hash of the word. Asking costs two readings, so one slip is repaired by
two clean readings.

**Spaced repetition**, per lemma (or form, when the model gave no lemma):

- **Learning.** While a word is being learned it keeps its gloss. Once its
  strength reaches `hideAfter`, it is scheduled for 1 day.
- **Success.** Reading it hidden and not asking, once it is due, multiplies
  the interval by 2.5. This happens once per review: thirty sightings on one
  page are one review.
- **Decay.** A word unseen for one interval past its due date gets its gloss
  back. The next reading is a refresher: the interval halves, and the gloss
  is hidden again.
- **Asking** resets the interval to 0, so the word is being learned again.
- **A flashcard answered "knew it"** counts as a review even when the word is
  not due.
- **A word shown with its gloss for any other reason** says nothing about the
  schedule. That covers a bare particle with no gloss to hide, and a word the
  reader opened (already booked as asked).

On the Vilna page, a word read bare counts at any zoom. A word whose gloss
is drawn counts only when the gloss is large enough to read. Otherwise it
was not read with that gloss's help.

### Bands, calibration and floors

`learn_bands.json` maps the 6,000 commonest bare-letter forms to bands 1–4
(150 / 450 / 1,400 / 4,000 forms); everything else is band 5. Together they
cover 79.8% of the 23.5M tokens counted. The bands come from surface forms,
because lemmas would need the model over the whole corpus. A model lemma is
looked up in the same table, and a word takes the better of its form's band
and its lemma's (`bandOf`). The tool imports the app's own `wordForm`, so
the two cannot drift.

**Only derived counts ship.** The file holds a sorted list of bare-letter
forms per band, with no text, no word order, and nothing from which a line
could be rebuilt. A test asserts that the file holds nothing but letters.
Rebuild it with:

```sh
cd app && dart run tool/build_learn_bands.dart ~/artscroll-corpus/files
```

Calibration records, per band, the share of the sample the reader knew.
That share × `hideAfter` is the band's **starting strength**. A band known at
80% or more gets a **floor**: its words are unglossed from the start and do
not come back by decay. The floor gives way for a word the reader asks about
twice.

### Sync

Sync is local first. The device holds all of its progress and works offline.
It syncs on linking, on resume, and a minute after a change, and only when
the reader has sync on and an ArtScroll account is linked.

- **Identity.** The client sends its ArtScroll session token, the same
  `x-artscroll-device` value the store pages take. The Worker fetches the
  store's account page with it and reads `User ID: N`. ArtScroll user ids
  are small sequential numbers, so a client claiming one could not be
  trusted. The row key is `HMAC-SHA256(LEARN_ID_SECRET, "artscroll:" + N)`.
  For six hours, `HMAC(token)` → anon is cached in KV.
- **What is never stored:** the user id, the email, the token, the device
  id.
- **Merge.** `seen` and `asked` only grow, and merge by MAX. Strength is
  derived from them, so a penalty for asking cannot be undone by another
  device's larger count. `interval` and `due` merge by latest write. The same
  merge is SQL in `progress.ts` and Dart in `LearnEntry.merge`. The Worker
  tests run that SQL on real SQLite.
- **Starting over** is an epoch. A device that resets bumps it, and the
  server drops the old rows. A device still on an older epoch is told to drop
  its own. The epoch counts only for the account the device last synced as
  (an opaque tag the server returns). "Start over" on a device that never
  synced, or that synced as someone else, cannot wipe an account. A device
  that has not yet synced as anyone has its token checked afresh, not from
  the cache, so a relinked device is not mistaken for its previous account.
- **The review deck** holds words that are still a struggle: most asked
  first, then weakest. A word asked once and then read cleanly leaves the
  deck.
- **What syncs:** counted keys (vocabulary) and numbers, plus the calibration
  document. Context snippets and glosses stay on the device.

### Privacy, as the app states it (Settings → Learn)

- Analysis: a page's Hebrew words and their English translation go to the
  server. The English is the publisher's text in transit only: the server
  keys its cache on it and stores none of it. The KV cache holds
  `{i, lemma, gloss, hint}` and nothing else, and a gloss or hint that
  contains a phrase's whole translation is dropped. A test asserts that KV
  never holds a token or the English.
- Sync: numbers per word under an anonymous code. The device's ArtScroll
  session token goes to the server to prove the account. It is used for one
  request to ArtScroll and never stored; only an HMAC of it is cached for
  six hours. The server never stores the account number, email or device id.

## Choosing the model

**Default: `@cf/google/gemma-4-26b-a4b-it`. It is provisional until
benchmarked on Workers AI.** It was chosen on the evidence available: in the
SvelteKit benchmark the Gemma 4 models placed every token of every segment,
quickly, and size bought nothing. This is the Gemma 4 that Workers AI
serves. The other candidates are in the script.

Run the benchmark against your account. It needs an API token with
*Workers AI: Read*.

```sh
cd deploy/cloudflare
CF_ACCOUNT_ID=… CF_API_TOKEN=… pnpm run bench:learn
# narrower, repeated, at several chunk sizes, with JSON mode:
CF_ACCOUNT_ID=… CF_API_TOKEN=… pnpm run bench:learn -- \
  --models @cf/google/gemma-4-26b-a4b-it,@cf/qwen/qwen3-30b-a3b-fp8 \
  --chunks 4,6,8 --repeats 2 --options '{"response_format":{"type":"json_object"}}'
```

It imports the Worker's own prompt, chunking and parser, so it cannot drift
from what the Worker sends. It calls the REST API, while the Worker calls
the AI binding: same model and prompt, different envelope, and `answerOf()`
reads both.

| Column | Meaning |
| --- | --- |
| `cover` | Tokens with exactly one in-range entry, over tokens sent. **The one that matters**: whatever the merge cannot place is silently unglossed |
| `dup` / `stray` | Indices answered twice, and entries out of range |
| `drop` | Tokens in segments the model ignored |
| `gloss` | Content tokens that came back with English |
| `s/seg` | Seconds per phrase: what the reader waits |

Pick the fastest model with `cover` at 100%. Then set it in `wrangler.jsonc`
→ `vars.LEARN_MODEL`, or change `DEFAULT_MODEL` in `src/learn/segments.ts`.
Either change starts a fresh cache, because the model is part of the key.

`LEARN_MODEL_OPTIONS` is a JSON object merged into every call:
`response_format` for a model that supports JSON mode, or a reasoning switch
for a hybrid model. The SvelteKit benchmark found thinking worth nothing for
this task, at 3–12× the latency. It is empty by default, because a host may
reject a field it does not know.

## Deployment

Nothing here has been created. Everything is optional: without these
bindings `/learn/*` answers 503, and the app says Learn mode is unavailable.

```sh
cd deploy/cloudflare
pnpm exec wrangler kv namespace create openscroll-learn   # → id for LEARN_CACHE
pnpm exec wrangler d1 create openscroll-learn             # → database_id for LEARN_DB
pnpm exec wrangler pages secret put LEARN_ID_SECRET --project-name openscroll
#   a long random value, e.g. `openssl rand -hex 32`. Changing it later
#   orphans every synced row, as every account gets a new anonymous id.
```

Next, uncomment the Learn block at the end of `wrangler.jsonc` and fill in
the ids:

- `ai`: Workers AI.
- `kv_namespaces`: `LEARN_CACHE`.
- `d1_databases`: `LEARN_DB`.
- `ratelimits`: optional. `wrangler types` accepts it in this Pages config.
  If a deploy refuses it, leave it out, and a per-isolate in-memory limiter
  is used instead.

Then deploy as usual (`pnpm run deploy`). The D1 tables are created on first
use (`CREATE TABLE IF NOT EXISTS`; schema in `progress.ts`).

The web build calls `/learn/*` on its own origin, or on the proxy set in
Settings. **Native builds** need the deployment's address. Build with
`--dart-define=OPENSCROLL_LEARN_SERVER=https://<your-pages-domain>`, or enter
it in Settings → Learn → Learn server.

### Limits and abuse protection

Native apps send no Origin, so these are what protect the endpoints:

| | |
| --- | --- |
| Body | 64 KiB (progress 128 KiB) |
| Segments | 48 per request |
| Tokens | 60 per segment, 40 characters each; English 600 characters |
| Hebrew check | Every token must be Hebrew (letters, points, presentation forms) or the punctuation found among them, and most of a phrase's tokens must have a letter. Latin letters never pass. A token the server would refuse is masked as `-` by the client, so the phrase still goes; its answer for that index is dropped |
| Tokens per request | 1,200, so one request makes at most 30 model calls (a chunk averages over half of 80 tokens), inside the Free plan's 50 subrequests |
| Model calls | ≤ 6 phrases and ≤ 80 tokens each (a single longer phrase goes alone), so no answer outgrows `max_tokens` (a truncated chunk would fail for everyone and never be cached) |
| Rate | Per IP per minute: 30 model analyses (the binding, if bound), 240 requests of any kind, 10 account checks (only when a token is not already verified). A cache hit never counts against the model budget |

The client splits long phrases and large sections to fit these caps
(`LearnLimits`), so a reader never trips them.

### Measured on real text

`tool/learn_corpus_check.dart` runs the client's request path over a sample
of a local corpus. It prints numbers only. The command:

```sh
cd app && dart run tool/learn_corpus_check.dart ~/artscroll-corpus/files --every 60
```

On a sample of 739 files (509 sections and 160 Vilna pages):

| What | Result |
| --- | --- |
| Tokens the server would refuse | 0 of 65,073 section tokens and 0 of 41,515 Vilna tokens |
| Phrases skipped as not Hebrew | 1 of 18,998 |
| Longest phrase | 21 tokens |
| Requests per section | mean 1.5, max 8 |
| Cache key unchanged when introductions, footnotes and inline notes are switched off | 428 of 428 sections |
| Drawn words that find their place in the analysis, English editions | all |
| Same, Hebrew-language editions (`tal-bav-heb`, `mis-heb`) | roughly ¾; see Known edges |
| Sections with nothing to analyse | 81, mostly Hebrew-language Chumash, Mishnah and Tur files with no aligned `<original>` |

### Checked locally

`wrangler pages dev` was run with local D1 and KV and a test secret; no
Cloudflare resources were created. It ran a 300-row push as one statement,
the max/latest-write merge, the cursor and the 503 without AI. The account
check ran against the live ArtScroll store page for a linked test device.
**Not run:**

- any live Workers AI call (envelope, real latency against the client's
  90-second timeout, coverage);
- the bindings on a deployed Pages project;
- the reader end to end.

The model benchmark (`scripts/bench-learn.ts`) has run only against a fake
endpoint. The token benchmark below ran against Workers AI.

### Fewer tokens: what was measured (2026-11-22)

`scripts/bench-learn-variants.ts` with the variants in `src/learn/variants.ts`,
on the segments the app really sends (`tool/learn_segments_dump.dart`):
Berachos 2a and Shabbos 31a in the Schottenstein edition and a Mishnah.
That is 258 segments, 1,014 tokens and 43 calls a pass, three passes each,
on the default model with thinking off. `lemma=` and `gloss=` compare with
the current prompt's first pass. The current prompt's own later passes are
the noise floor (marked *).

| variant | in | out | neurons | s/call | cover | lemma= | gloss= | gloss~ |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| current prompt | 41,374 | 23,073 | 954 | 10.5 | 95.7% | 94.4%* | 92.8%* | 0.96* |
| bare (no points) | 36,129 | 21,233 | 857 | 10.6 | 92.6% | 83.4% | 84.3% | 0.90 |
| bare + `=` lemma refs | 38,364 | 21,318 | 885 | 13.0 | 65.9% | 80.3% | 82.3% | 0.89 |
| bare + refs + rows | 33,118 | 11,611 | 576 | 7.9 | 95.5% | 74.9% | 70.3% | 0.81 |

- **Points.** Removing them saves 13% of the input and 10% of the neurons.
  It costs three points of coverage and some ten points of agreement: the
  points are what tell the model which word it is.
- **Hebrew placeholders.** These save next to nothing, because the output is
  not mostly Hebrew. Each word's entry is mostly JSON scaffolding
  (`{"i":…,"lemma":…,"gloss":…,"hint":…}`), and only the lemma is Hebrew.
  Asked to write `=`/`=N`, the model lost the format on a third of the tokens.
- **Rows** (`[lemma, gloss, hint]` in token order, no keys, no `i`). This
  halves the output (what costs the most), cuts neurons by 40% and calls by
  a quarter, at the same coverage. Measured only together with no points
  and lemma references, so its agreement mixes all three. The run to
  isolate it (`--variants baseline,rows`) was stopped by the account's
  free daily allocation and is still to do.
- **The neuron budget.** On Workers Free the account has 10,000 neurons a
  day, shared by every reader and every benchmark. The current prompt costs
  ~950 neurons per ~1,000 tokens of text, so about ten dafs of new analysis
  a day; the shared cache serves the rest. A full three-pass run of all
  variants used the whole day's allocation. Run the benchmark with
  `--limit`, or on a paid plan.

## Lessons kept

- **The client tokenises, and the model only annotates by index.** Entries
  out of range or duplicated are dropped, and the page always shows the
  publisher's own words. Tested on both sides, including with a model that
  echoes text into every field.
- **The worked example in the prompt is load-bearing.** Without it, three or
  more segments came back as `{"segments":[]}`. `--no-example` on the
  benchmark shows this.
- **Chunks of six phrases, four at once.** At eight phrases, models dropped
  segments.
- **An empty answer for requested segments is a failure, not "nothing to
  say".** The server answers 502 and caches nothing. The client keeps a
  section on the device only when every phrase was analysed.
- **Reasoning off** is left to `LEARN_MODEL_OPTIONS`.
- **Per-occurrence counting; asking costs; a deterministic hash** picks
  which eligible words go first.

## Known edges

- **Hebrew-language editions** (`tal-bav-heb`, `mis-heb`, some `tal-yer`)
  align only about three quarters of their words. A phrase there holds
  several `<original>` pieces between Hebrew elucidation. The phrase pair
  keeps only the first piece, and the existing Hebrew view prints the pieces
  welded together without a space (`נֶעֱרָךְ,אֶלָּא`). Unplaced words are drawn
  bare, never with another word's gloss. The fix belongs in the renderer:
  keep every `<original>` of a phrase, and the space between them.
  English editions align in full.

- Lemmas are the model's opinion. A wrong one splits a root into two words
  that never pool their counts. Set *credit for other forms* to 0 to count
  exact forms only.
- Tapping a phrase on the Vilna page shows its translation without counting
  as asking. A phrase is several words, and the tap does not say which word
  was the hard one.
- Merging by max undercounts readings made offline on two devices at once.
  That is the price of a merge that cannot double-count.
- Once the daf's glosses are readable, every word of the visible page is
  booked as read, as a scrolled paragraph is.
- The in-memory rate limiter is per isolate. The size caps bound what any
  one request can spend.
