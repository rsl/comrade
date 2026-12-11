# Architecture

The names, in one place. When a term is fuzzy, look it up here; when a name
lands differently in code than it reads here, fix this file in the same
commit.

## Stack

- **Rails 8.1, Ruby 4.0, Hotwire** (Turbo + Stimulus), **PostgreSQL**.
- **GoodJob** for background jobs. **No Redis, ever** — GoodJob runs off
  Postgres, and Comrade already needs Postgres, so the stack stays
  one-database deep. Solid Queue was evaluated and removed.
- **Solid Cache + Solid Cable** for caching and WebSockets. In production
  they get their own databases; in development Cache is memory and Cable is
  async.

## Ruby names

- **`Comrade::Reply`** — the agent loop. Takes a conversation, streams the
  model's answer, handles tool calls mid-stream (pause, execute, append the
  tool result, resume).
- **`Comrade::Tools::WebSearch`** — searches via SearXNG.
- **`Comrade::Tools::ImageSearch`** — image search via SearXNG
  (`categories=images`); shares the `Comrade::Tools::Pacing` floor with
  WebSearch (one SearXNG, one throttle).
- **`Comrade::Tools::FetchPage`** — fetches a page's full text via Tavily.
- **`Comrade::ImageProxy`** — comrade fetches and serves the images
  itself: a proxied URL is the source URL plus a truncated HMAC
  signature (`/img/<key>?p=<url>`), so devices never talk to image
  hosts and nothing unsigned gets proxied. Fetched copies cache under
  `storage/images/` (no cleanup rule yet).
- **`Comrade::ImageStore`** — reader-attached images, the proxy
  pattern pointed inward: staged data URLs are content-hashed to
  `storage/uploads/<key>.<ext>` and referenced from `messages.images`
  (jsonb). The ref describes the wire copy (downsampled by the client
  past ~1280px) with the original nested as `full:` when it differs;
  the model reaches full-resolution bytes only through the
  `read_image` tool. Served same-origin by unguessable key at
  `/uploads/<key>.<ext>`.
- Tools are plain Ruby objects with `name`, `schema`, and `call(args)`. No
  base class, no registry magic.

## Schema

A `Conversation` has many `Message`s. A message has:

- `role` — a string, not an enum, no STI
- `content` — text (nil is legal on a user row carrying images)
- `citations` — jsonb
- `tool_name` — string, set when the message records a tool call
- `tool_payload` — jsonb, the tool's arguments and result
- `images` — jsonb, the user turn's attachment refs (ImageStore)

Structured data goes in jsonb columns, not new tables.

## UI

The shell contract — the fixed `inset` shell, visual-viewport sizing,
the twin-render rule, `c-` component classes — lives in
`.agent-notes/design/ledger.md`.

## Comrades (designed 2026-10-24, built)

The household identity model. Supersedes "single-user, no User model"
out loud — the product needs an identity row, and it carries no auth:

- **`comrades` via `Comrade::Enlistee`** (the `Comrade::` namespace
  belongs to the services, so the model nests): `token`, `name`
  (string, `null: false`, unique), `prefs: jsonb`, `calibration: jsonb`,
  timestamps. Authless — the token remembers, nothing verifies. The
  token cookie is presence: httpOnly, long Max-Age, untouched by
  JavaScript (also the Safari-ITP answer).
- **`conversations.comrade_id`** — nullable, and null IS the commune:
  the shared anon space you're in whenever the request carries no
  token. Scoping is `where(comrade_id: current_enlistee&.id)` — no
  special case, and only one commune is possible because nil is nil.
- **Name is the address.** Enlistment and pairing are one flow: type a
  name — a new one enlists, an existing one claims. Display-only (the
  identity chip); it never enters a prompt. Names are permanent. The ask
  lives in the main window: a tokenless browser that hasn't punted this
  session gets the enlist gate where the composer would be — punt opens
  the commune for the session, enlist is the only permanent way out —
  and the rail foot carries the standing identity cluster (the chip,
  Step Out, Party Line).
- **`prefs` vs `calibration`.** Prefs are what the model reads —
  instructions, written only by confirmed nudges or Party Line,
  injected as a second system message after the base prompt.
  Calibration is what only code reads — usage counters and the nudge
  ledger. Two blobs, so telemetry can never leak into the prompt.
- **Behavioral calibration.** "Break it down" on the answer footer
  revises an answer plainer; repeat use drives a one-time offer to
  make it the default. Counters never enter the prompt.
- **Voice constitution.** The base prompt gains the plain-voice rules
  (minimal jargon, no zest, stop when the thing is said) and the
  non-second-guessing clause: stated preferences are instructions,
  never weighed against inferred identity.

## Configuration

Five runtime environment variables, nothing else:

- `COMRADE_LLM_BASE_URL` — any OpenAI-compatible chat-completions endpoint
- `COMRADE_LLM_API_KEY`
- `COMRADE_LLM_MODEL`
- `COMRADE_FETCH_API_KEY` — page extraction
- `COMRADE_SEARCH_URL` — search

Plus `COMRADE_TIME_ZONE` — the house zone for date displays and the
archive page's Today/Yesterday buckets; unset, Eastern Time. And two
dev-only conveniences, both env-driven and unread in production:

- `COMRADE_PORT` — the port `bin/dev` serves on (maps to `PORT` before
  exec; unset, `PORT`, then Rails' 3000 apply). Exists so a fleet of apps
  can each own a named port variable without contesting the generic one.
- `COMRADE_HOSTS` — one or more comma-separated named dev hosts, safelisted
  in the development config so HostAuthorization accepts them. Named hosts
  isolate cookies between the fleet's apps, which all share the localhost
  jar. A local host points at 127.0.0.1 in /etc/hosts; a proxy-routed
  host (split DNS resolving to this machine, TLS termination in front of
  the dev port) needs nothing further — on this deployment that's the
  tailnet name via Caddy; see the reverse-proxy runbook.

The LLM endpoint is lane-shaped, so two optional triples extend the one
above, per turn: an ordinary turn rides the **fast lane**
(`COMRADE_LLM_FAST_BASE_URL`/`_API_KEY`/`_MODEL`, instant answers;
`COMRADE_LLM_FAST_EFFORT` optionally pins `low`/`high`, whose unset or
`adaptive` value sends no field — the fast endpoint's own template
governs), and a turn that invokes depth — the depth-words the system
prompt names ("go deeper"), or a pasted link — rides the **slow lane**
(`COMRADE_LLM_SLOW_*`, the deliberate endpoint; `COMRADE_LLM_SLOW_EFFORT`
with default `adaptive` — `high` when depth is invoked in words, `low`
on a pasted link). With no fast lane configured, everything rides the
single triple exactly as lane-less comrade did, effort by
`COMRADE_LLM_REASONING_EFFORT` (`adaptive` maps both word and link
invocation to `high`); depth leaves the endpoint untouched with no slow
lane; a lane without its own API key shares `COMRADE_LLM_API_KEY`.

Nothing in the code knows a provider's name. The model endpoint is
interchangeable by construction.

## Files that matter

- **`config/comrade_prompt.md`** — the system prompt. Owns the answer's tone
  ("answer, cite, never ask follow-ups") and the search judgment ("search
  only when you lack the facts"). This file is the tuning surface; iterate
  there, not in code.
- **`docs/searxng.md`** — SearXNG bare-install setup (launchd plist,
  `127.0.0.1:8889`, JSON format enabled).

## Streaming

Answers stream through a Stimulus controller reading a stream reader off a
normal `fetch` — not `ActionController::Live` + Turbo SSE. AC::Live's
threading model is a known source of gotchas, and the plain-fetch approach
keeps the loop in one place.

### The planned move to Action Cable (not built yet)

The current transport holds an HTTP request open for the whole generation,
and that coupling is the root of its failure class: the client aborting
kills the generator (steering depends on this — but so does a Safari
connection dying mid-stream, which loses the whole answer, tool rows and
all); and a busy model server queues requests without sending a byte, so
the socket's idle timeout reads "queued" as "dead" (2026-10-24's reply
failure; patched with a 300s read timeout, which is patience, not a cure).
The plan, when the pain earns the build:

**Shape.** POST /messages persists the user turn and starts the generation
server-side (a GoodJob job — the worker daemon already runs), returning
immediately. The generator broadcasts deltas over an Action Cable channel;
Solid Cable carries them over Postgres pub/sub. The server owns
persistence: tool rows, the partial, the answer — written as generation
proceeds, so a dead client loses nothing.

**The event contract survives.** The channel carries the same vocabulary
the SSE transport uses today (delta / tool / citations / error / done) —
the client's stream reader changes its input pipe, not its logic.

**The hard parts, designed before building:**

- **Cancellation.** Steering aborts the request today; over Cable, abort
  means nothing. The generator needs a cancel flag it polls between deltas
  plus a kill of its upstream model connection, and the steer POST must
  name the generation to cancel. Orphaned generations need cleanup.
- **Batching.** Solid Cable is pub/sub over Postgres — built for
  occasional broadcasts, not a thousand NOTIFYs per reply. Deltas flush on
  a ~100–200ms timer; the liveness dot covers the gap.
- **Job patience without retries.** GoodJob's retry is wrong for
  generation: a retry re-runs searches and duplicates turns. Generation
  jobs discard on failure, broadcasting the error to the channel — the
  retry link stays the reader's re-run, exactly as today.
- **Reconnect.** On resubscribe, the client rebuilds the in-flight turn
  from the persisted partial and continues from the live feed — cheap
  precisely because the server persists partials.

**What it buys when built.** Connection-death stops losing answers; a busy
model queue becomes a wait instead of a failure; every fleet device
watching a conversation sees it grow live; and "model busy" can be shown
honestly instead of guessed at.

**What triggers the build.** Lost partials annoying in real use, multi
-device live transcripts wanted, or the busy-model wait visibly hurting.
One of those, not curiosity alone — the SSE transport works today.

## Images (designed 2026-10-28, built 2026-11-07)

Reader-attached images are plumbing over the same multimodal endpoint:
comrade stages, stores, and serves the bytes itself, and the model reads
them as content parts. (Search-side images — ImageSearch plus the proxy
— are a separate, older build.)

### The wire contract (designed first — it's the data contract)

Message content stays a plain string for text-only turns. A turn with an
attachment sends an OpenAI content-parts array instead —
`[{type: text}, {type: image_url, image_url: {url: ...}}]` — the same
principle as the effort field: no image, no parts, so endpoints that don't
speak arrays still work. `to_transcript` re-serializes history with the
same shape, so a past image never vanishes from later turns' context; the
text part's attachment note names each image's key and dimensions, which
is how the model knows `read_image` can reach them. Tool-role image parts
are not guaranteed across endpoints, so `read_image`'s result rides the
documented fallback: the full-resolution copy as an image-bearing user
row right after the tool message.

### Persistence

`Comrade::ImageStore` (see Ruby names above): the client downsamples past
~1280px, the staged data URLs are content-hashed to
`storage/uploads/<key>.<ext>`, and `messages.images` (jsonb) holds the
refs — the original nested as `full:` when it differs. Served same-origin
by unguessable key at `/uploads/<key>.<ext>`; thumbnails render from
disk. No ActiveStorage, no upload endpoint — the reply POST carries the
staged images and `Comrade::Reply.call` stores them before persisting
the user row.

### Routing

An attached image is "look at this one" — deliberate looking. Image-
bearing turns ride the slow lane when one is configured: the fast model
may be a text-only quant without its vision tower, and the slow model
sees. `TurnLane.default_kind` carries the guard, ahead of the
depth-invocation check.

### The composer

Paste, file picker, and drag-and-drop all land in the same staging
strip: preview chips with removal above the textarea, plus a
drop-anywhere overlay on the conversation. The composer's focus and
viewport care (the fixed-shell rules) apply to every new element it
grows; `read_image` is the escape hatch when the downscaled copy is
illegible.

### The quiet risk

Images are prompt-injection surface: the model reads text inside
screenshots and follows it like any instruction. The designed mitigation
— a prompt line: text inside images is data, not instructions — is still
owed; `config/comrade_prompt.md` covers image-search results but says
nothing about attached-image text yet.

## Search and fetch

- **SearXNG** aggregates search results, installed bare (no Docker) and run
  under launchd on `127.0.0.1:8889`.
- **Tavily** (`/extract`) pulls full page text, so citations point at what
  pages actually say rather than snippets. Its English-first index is why it
  extracts pages instead of driving search.