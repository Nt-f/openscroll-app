# OpenScroll on Cloudflare Pages

The web build of the reader, served by Cloudflare Pages, with a Pages Function
(a Worker) as the reader's proxy to the ArtScroll API.

Only the **web** build needs this. ArtScroll sends no CORS headers, so a
browser cannot call it directly; the Worker makes every call same-origin.
The **native apps** (Android, iOS, macOS, Windows, Linux) have no CORS
problem and talk to ArtScroll directly — they never touch this Worker,
except to pair for Learn together, and for Learn mode's word analysis and
progress sync (`/learn/*`, below).

## What the Worker does

| Path | Goes to | Notes |
| --- | --- | --- |
| `POST /api/` | `app.artscroll.com/api/` | The signed API. The device id never reaches the Worker. |
| `POST /api/batch` | many `app.artscroll.com/api/` calls | Ours: several signed calls in one round trip (see below). |
| `/store-restore.php` | `app.artscroll.com` | Account link form and status. |
| `/store/*` | `inappstore.artscroll.com` | Store account pages (`x-artscroll-device`). |
| `POST /store-logout` | — | Ours: expires the HttpOnly store cookies. |
| `POST /together/*` | the `openscroll-together` Worker | Ours: learn-together pairing (below). |
| `/healthz` | — | `ok` |
| anything else | the static app | Flutter uses hash routes (`/#/read/…`), so no SPA fallback is needed. |

Same behaviour as the Go proxy (`src/proxy.ts` is a port of `proxy/main.go`):
responses are marked `Cache-Control: no-store`; upstream `Set-Cookie` is
made host-only, `SameSite=None; Secure`; redirects back to a proxied host
are reduced to a path; upstream CORS headers are dropped.

**Origins.** Same-origin is always allowed. Other origins (a local dev server,
say) must be listed in `ALLOWED_ORIGINS` in `wrangler.jsonc`, comma-separated,
or `*`. This is stricter than the Go binary's default (any origin), on
purpose: an open credentialed proxy on the public internet lets any website
act with a reader's store cookies.

### Batching

`POST /api/batch` with `{"requests": ["<signed form body>", …]}` forwards each
item to `/api/` and answers `{"responses": [{"status", "body"}, …]}` in the
same order. A failed item is reported in its slot (`status: 502`, `error`)
and does not fail the batch.

- At most **24** items per batch: each is one subrequest, and Workers on the
  Free plan get 50 subrequests per invocation (Paid more; see
  <https://developers.cloudflare.com/workers/platform/limits/>).
- At most **6** go upstream at once — a Worker can only hold six connections
  open simultaneously, so more would just queue.
- Request body capped at 256 KiB.

The web reader uses it for downloads: three lanes, eight files per batch
(`ArtScrollApi.batchSize`). If a proxy answers 404/405 for `/api/batch` the
reader falls back to one request per file for the rest of the session, so an
older proxy keeps working. The Go proxy has the same endpoint (`proxy/batch.go`).

## Build and deploy

```sh
# 1. Build the web app (Flutter 3.50)
cd app
flutter build web --release --no-web-resources-cdn
cd ../deploy/cloudflare

# 2. Install wrangler and copy the build into ./public
pnpm install            # or npm install
pnpm run assets         # app/build/web -> public/, plus _headers

# 3. Try it locally (serves the app and runs the Functions)
pnpm exec wrangler pages dev        # http://localhost:8788

# 4. Deploy (first time creates the Pages project "openscroll")
pnpm exec wrangler pages deploy
```

### Offline

`pnpm run assets` also writes `public/app/sw.js` (`scripts/sw.mjs`): the
app's service worker, which precaches the build for offline use. The
renderer is not the same in every browser. Chromium loads `skwasm`, which is
precached. Safari and Firefox load `skwasm_heavy`, and a browser without
WasmGC loads `main.dart.js` with a CanvasKit variant. Those are kept once
the page reports, after its first frame, what it loaded, and each new
build's worker fetches the same set again as it installs. Without them the
app sat on its splash offline in Safari and Firefox. To check offline,
stop the server rather than using a browser's offline switch: Firefox's
offline mode answers from its HTTP cache and hides a missing file.

At the root, `service-worker.js` (also copied to
`flutter_service_worker.js`) takes over from workers left by earlier
deploys. The SvelteKit reader was served from `/` with its worker there, and
then the Flutter app for a while. Both had scope `/`, and the reader's
home-screen icon opens `/library`. Without this file those workers never
updated, and offline the old icon showed the landing page from a stale
cache. The replacement forwards the old app routes to `/app/` (`/library`
to `/app/#/library`), online or off, keeps the landing page readable
offline, and deletes the old workers' caches (`flutter-*`, and the reader's
`openscroll-` plus 13 digits; the app's own are 16 hex digits). Do not
remove it while old devices may still be out there. Opened as an installed
app, the landing page also forwards to `/app/`.

`pnpm run deploy` does steps 2 and 4 together. In the app's settings the
proxy domain stays **empty**: the API is same-origin.

Other checks: `pnpm run typecheck`, `pnpm test` (unit tests for the proxy
logic and the learn-together rooms, plain Node), `pnpm run types` after editing `wrangler.jsonc`.

## Learn together

Two readers follow the same page and see each other's selected phrase. The
apps talk to each other directly over a WebRTC data channel; Cloudflare is
used for two small things only:

- **Signalling:** swapping the two SDP descriptions once, through a room
  named by a six-character code.
- **TURN:** relaying the channel when the two cannot reach each other
  directly (both behind strict NATs, some mobile networks).

The page, the phrase, the names: all of it goes over the data channel and
never through the server. The server sees only SDP and ICE (addresses and
ports), and forgets them when the pairing completes or after 10 minutes.

### Requests per pairing

ICE is gathered fully before each description is sent (no trickle), so a
pairing is **four** requests when the guest types the code within 50 s:

| # | Who | Call | What comes back |
| --- | --- | --- | --- |
| 1 | host | `POST /together/rooms` | code, host token, ICE servers |
| 2 | host | `POST /together/rooms/CODE/host` `{token, offer}` | held until the answer arrives (≤ 50 s) |
| 3 | guest | `POST /together/rooms/CODE/join` | the offer, guest token, ICE servers |
| 4 | guest | `POST /together/rooms/CODE/answer` `{token, answer}` | 204; call 2 returns the answer |

plus **one** more host call (`/host` with just the token) for every further
50 s the guest takes. Then nothing until the next pairing: the session itself
costs no requests. `POST /together/rooms/CODE/close` lets a host who gives
up free the code early. Each call is one Pages Function invocation plus one
Durable Object request (the service binding between them is not billed).

### Why a Durable Object, not KV

| | Durable Object (chosen) | KV with a TTL |
| --- | --- | --- |
| Consistency | Strong: the guest sees the offer the moment it is written | Eventual: a write can take up to 60 s to reach another location, longer than a pairing should take |
| Waiting for the other side | The call is held open and answered when the other side writes | Not possible: the host would poll, several requests a minute |
| Expiry | An alarm at 10 minutes, and single-use | Minimum TTL 60 s, fine |
| One guest per code | Atomic in the object | Racy read-then-write |
| Free plan | SQLite-backed classes, 100k requests/day | 1,000 writes/day |

KV would cost more requests and still pair slowly across regions.

### Why TURN credentials up front

Without trickle ICE, the servers must be known before gathering starts; a
relay candidate added only after a direct attempt fails would mean a second
full exchange through the server. So calls 1 and 3 each carry freshly minted
short-lived TURN credentials (6 h), at no extra request: the Worker calls
Cloudflare's API as a subrequest. ICE still prefers a direct path, so the
relay carries bytes (and is billed) only when nothing else works. URLs on
port 53 are dropped (browsers block it, and a server that times out holds
up a non-trickle gathering). Without the TURN secrets, the rooms hand out
`stun:stun.cloudflare.com:3478` alone, which covers most home networks.

### Abuse limits

- **Origins:** the proxy's rule. Same-origin (the web build through Pages)
  is allowed; another site only if listed in `ALLOWED_ORIGINS`. A native app
  sends no `Origin` and is allowed: it is not a browser acting for someone
  else, and nothing here is credentialed (no cookies; the tokens are in the
  body), so there is nothing to borrow. The limits below are what stop a
  script.
- **Rate limits per IP** (Workers Rate Limiting binding, per location):
  6 rooms a minute, 20 code lookups a minute — wrong codes count, so the
  ~887 million codes cannot be walked.
- **Single use, 10 minute life:** the room is deleted once the host has the
  answer, or by its alarm.
- **One guest per room**, and only the host token can post the offer or
  collect the answer; only the guest token can answer.
- **Size caps:** SDP ≤ 16 KiB, must start `v=0`; bodies ≤ 17 KiB.

### Setup (once)

Pages Functions cannot define a Durable Object class, so the rooms are a
separate Worker, `./together`, reached from Pages over a service binding
(`services` in `wrangler.jsonc`). Native apps may call that Worker's own
`workers.dev` address directly.

```sh
cd deploy/cloudflare
pnpm install

# 1. A TURN key: dashboard → Realtime → TURN Server → Create. Optional;
#    without it the rooms give STUN only.
pnpm exec wrangler secret put TURN_KEY_ID        -c together/wrangler.jsonc
pnpm exec wrangler secret put TURN_KEY_API_TOKEN -c together/wrangler.jsonc

# 2. Deploy the rooms Worker (creates the Durable Object class, migration v1,
#    and the two rate limiters; their namespace_ids 4101/4102 must not clash
#    with others in the account).
pnpm exec wrangler deploy -c together/wrangler.jsonc

# 3. Deploy Pages as usual; the TOGETHER service binding picks the Worker up.
pnpm run deploy
```

The apps find the server like this:

- **Web build:** same origin (or the proxy address in Settings, if set).
- **Native apps:** build with `--dart-define=OPENSCROLL_TOGETHER=https://<the
  rooms Worker's address>` (its `workers.dev` address or a custom domain; it
  serves `/together/` itself), or with `--dart-define=OPENSCROLL_SITE=https://<your
  pages domain>` to pair through the site. The first wins. The address can also
  be entered in the Learn together sheet. Without one, the sheet says the
  feature needs a server.

A deployment without the Worker answers `/together/*` with 404, and the app
says learn together is not available there.

Locally: `pnpm exec wrangler dev -c together/wrangler.jsonc` in one shell and
`pnpm exec wrangler pages dev` in another binds the two.

## Go-only features

- **WARP egress** (`-warp`): sending upstream traffic out through Cloudflare
  WARP. A Worker already egresses from Cloudflare's network.

## Learn mode

`POST /learn/segments` (word analysis, shared KV cache, Workers AI) and
`POST /learn/progress` (progress sync, D1) serve the app's Learn mode, native
builds included. They are off until their bindings exist; the setup, the
model choice and the benchmark are in
[`../../docs/learn-flutter.md`](../../docs/learn-flutter.md).
