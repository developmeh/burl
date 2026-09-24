# 0044. A span carries measurements and never content, and burl exports it through its own shard

## Status

Proposed — 2026-09-23.

Paul's ask on #563, which converted that ticket from a reproduction hunt
into an instrumentation one: *"I wanna enable otel to burl. I have a
collector on lenovo-server and this would be a good way to trace what is
happening so lets plan out adding otel tracing with a settings option to
enable and set a host."* Design pass plus the exporter audit; the
slices under it are not built at the time of writing.

He ruled on the exporter twice. First for a library, with the vendoring
cost and the audit stated. Then, when the audit was reported, for the
fallback he had already named: *"if the library doesn't pass look for
other and if none exists I approve a new flake module for this lets make
sure its adaptable as I will want to propose some crystal
autoinstrumentation and full metric stack eventually."* Both libraries
failed. Section 5 is the audit that decided it.

## Context

**#563 has no witness.** `database disk image is malformed` was reported
once, on Paul's open notebook, on 2026-09-16. Thirteen reproduction arms
across two sessions — three on the ticket, ten more on 2026-09-23 — have
all come back green, against byte copies of the real 42 MB corpus, with
the exact store path that crashed, on a private Xvfb, with input proved
to be reaching the app rather than assumed. Three of those arms
*replicated* the conditions the ticket had listed as untested and found
no crash in any of them.

The ticket's own last comment names why that is where it stopped, and it
is not a missing arm. The crash report burl wrote that day carries mode,
selected note, frame, save-in-flight and body-unsaved — **everything
about the app and nothing about the connection.** No `data_version`, no
page or freelist count, no schema cookie, no WAL size, no handle age, no
inode. One occurrence carrying those fields would have named this; the
thirteen arms exist because none of them did.

So the thing to build is not a fourteenth arm. It is the instrument that
makes the next occurrence self-describing — and, since Paul already runs
a collector, one whose output goes somewhere he can query rather than to
a file he has to find.

**What makes this an ADR rather than a ticket.** Three of the decisions
below are boundaries rather than mechanisms, and each of them is the kind
that is expensive to reverse once bytes have left the machine or a key
has been written into somebody's notebook. Naming them here is what makes
the slices under them ordinary work.

## Decision

### 1. Three binaries emit, at named method boundaries

`burl-ui`, `burl-mcp` and the `burl-backend` CLI (including `burl serve`)
all emit spans. The seams are, with the reason each earns one:

| span | seam | why |
|---|---|---|
| `burl.db.open` / `burl.db.close` | `Database#initialize`, `#close` | the handle whose age #563 could not measure |
| `burl.db.save` | `Database#save` | checkpoint plus lean-tail rebuild, O(every note) |
| `burl.db.compact` | `Database#compact!` | the full VACUUM |
| `burl.db.migrate` | `Migrate.run`, one child per `to_vN` | #542's skew was invisible; this makes it a trace |
| `burl.db.snapshot` | `#publish_snapshot_to`, `#save_copy_to` | the per-request `VACUUM INTO` under serve |
| `burl.ui.autosave` | the save an `Autosaver#tick` fires | the tick is not a span; the fired save is |
| `burl.ui.flush_body` | `App#flush_body!` | the cheap `UPDATE` that is not gated on save-on-close |
| `burl.ui.detect_external_change` | `App#detect_external_change!` | **emitted only when `data_version` moved** |
| `burl.ui.reload_from_disk` | `App#reload_from_disk!` | "the UI didn't update" is #563's one unexplained phrase |
| `burl.import.report` / `burl.import.apply` | `Import.report`, `Import.apply!` | a drain, with counts |
| `burl.mcp.request` | `Protocol#handle_line` | the whole protocol through one seam |
| `burl.mcp.tool` | `Protocol#tools_call_response` | child of the above, carries the tool name |

**The span goes at the method boundary and never inside a method body.**
That is a constraint on how the instrumentation is written, and the
reason is section 6: a later auto-instrumentation layer wraps named
methods. Spans buried in method bodies cannot be replaced by one.

`detect_external_change!` is the one conditional emitter, and
deliberately so: it is polled every frame, and a span per frame is not
instrumentation, it is a denial of service against the collector.

### 2. The database's own state becomes state, not a tracing side table

The fields #563 wanted do not all exist to be read. Six are new: the
handle's `opened_at`, a count of external changes seen this session,
counts of saves and compactions issued, the binary version that last
migrated the file, and the open handle's inode against the inode
currently at the path.

**These are ordinary `Database` state, not tracing state**, and they are
worth having with tracing switched off for ever. `CrashReport::Context`
reads them too. A crash report that cannot describe the connection is the
gap #563 actually found, and a version of this work that fixed it only
for people running a collector would have fixed the smaller half.

Everything else the spans report — `page_count`, `freelist_count`,
`schema_version`, `user_version`, file and WAL and shm sizes,
`reclaimable_bytes`, `needs_compaction?` — is read on demand by a
`Trace::DbState.of(database)` that sits beside `Burl::Stats`, which
already computes four of them.

**Those attributes attach to `burl.db.open`, `burl.db.close` and to any
span that ends in an error.** Not to every span: eight PRAGMAs on every
save would be an instrument that changed what it measured.

### 3. A span carries measurements and never content

This is the boundary the title names, and it is stated as refusals
because it cannot be walked back once bytes have left the machine.

**Never, in any span, attribute or event:** note bodies, block text,
titles, `rich_spans` or the editor buffer; guidance text; search queries,
find text and smart-view clauses; wiki-link targets, note `stable_id`s
and `[[title]]`s; task text, tags, contexts and projects; attachment
filenames and mime types; dictionary entries; either side of a conflict;
and MCP tool arguments.

**And never a raw `exception.message`.** This one will be argued with, so
the argument is written down: a SQLite or Crystal exception message can
quote a bound value, and a constraint or type failure is exactly where a
value gets quoted. So an allowlist of exception classes whose message is
emitted verbatim, and `exception.type` plus a fixed withholding notice
for everything else. The #563-adjacent errors this is meant to catch —
the `objects.hash` type skew, `CheckpointBusy`, a migration failure — are
all class-and-shape rather than content, so the allowlist loses nothing
the ticket wants.

**Permitted and deliberate:** counts, byte sizes, page counts, durations,
version numbers, pragma values, tool names, error classes, booleans, and
the device id, which is already in the file and already travels in pins.

**The database path is the one hard case, and it is split.** By default a
span carries a stable hash of the absolute path plus a per-session random
id — enough to correlate, with no content. `BURL_TRACE_PATHS=1` sends the
real path, for the times he wants to know *which* notebook. Paul chose
the private default with a door.

**The contrast that makes this rule legible: a crash report may hold what
a span may not.** `CrashReport::Context` carries `buffer : String?` — the
live editor text — and that is correct, because it is written to
`~/.local/state/burl/crashes` and goes nowhere. The same field in a span
would ship somebody's notes to a host. The two must not share a
serialiser, and a future reader tempted to unify them should read this
paragraph first.

### 4. The collector's address is per machine, and never in the `.burl`

`tracing_enabled`, `tracing_endpoint` and `tracing_ca_file` live in
`settings.json` beside `font_size`. None of them is pinnable.

**ADR-0040 §1 already decided this and the reasoning transfers whole.**
`FileSettings::PORTABLE_KEYS` is an allowlist whose stated test is
whether a value is *a statement a person makes about the file*, and
`#set!` raises for anything else — the examples it names as refusals are
"a pane width the app observed, a recent-files list, a frame rate that
belongs to this GPU". A collector address on a private LAN, and a
filesystem path to a private CA, are that category exactly. A pinned
endpoint would point at nothing on the next machine, which is the
half-working key ADR-0040 §4 refuses `theme = custom` for.

Precedence, and the env layer is what makes `burl-mcp` configurable at
all, since no panel is ever opened for it:

    BURL_TRACE / BURL_TRACE_ENDPOINT / BURL_TRACE_CA_FILE
      > OTEL_EXPORTER_OTLP_ENDPOINT / OTEL_EXPORTER_OTLP_CERTIFICATE
      > settings.json
      > off

**`burl-mcp` follows the machine's settings**, per Paul's ruling — the
same `settings.json`, found by the same resolution, so enabling tracing
in burl-ui's panel enables it for MCP on that machine. That resolution is
already shared: `Burl::UI::Platform.config_dir` forwards to
`Burl::Paths.config_dir` in the backend shard. Only the last step —
`BURL_UI_SETTINGS` and the JSON parse — lives in `ui/`, so the backend
gets a small reader that honours the same two rules and reads only the
three tracing keys. **A reader and never a writer:** `burl-mcp` must not
be able to rewrite the person's settings file.

### 5. burl exports through its own shard, because both Crystal ones fail

Audited 2026-09-23 by reading the sources and running probes, against the
five questions the work actually turns on: can it take a custom CA with
verify PEER, does it ever write stdout, does export block the calling
fiber, is its queue bounded and does it drop, and does it survive a dead
or hung collector.

**`jgaskins/opentelemetry` v0.3.5 (last commit 2025-01-27)**

- **No custom CA.** `HTTPExporter` builds `HTTP::Client.new(@endpoint)`
  with no `tls:` argument and no hook to supply one. Against a private CA
  it cannot connect.
- **Writes stdout, through `Log`.** It calls no `puts` directly, but
  Crystal's unconfigured `Log` backend is `Log::IOBackend.new(@io =
  STDOUT)` — measured, not assumed: a compiled probe put `warn`, `error`
  and `info` on stdout with stderr empty. The export rescue logs the
  exception *and its backtrace*, so a dead collector writes multiple
  lines onto `burl-mcp`'s JSON-RPC stream, which is the documented client
  hang. Fixable by a `Log.setup` binding; see the consequence below.
- **Export runs on the caller's fiber.** `OpenTelemetry.trace`'s `ensure`
  block calls `exporter.trace(...)` directly, and `HTTPExporter#trace` is
  a `send` on a `Channel` of capacity 100. A full channel blocks the
  sender, and in `burl-ui` the sender is the frame loop.
- **No drop policy.** The channel blocks rather than drops;
  `BatchExporter`'s `MPSC::Channel` is a plain unbounded `Deque`.
- **No timeouts**, anywhere.
- **And a sixth, outside the five:** the span status is set to
  `"#{ex.class.name}: #{ex.message}"`, hardcoded, with no redaction seam.
  That is section 3's boundary, violated inside the API rather than
  inside an exporter that could be replaced.

**`wyhaines/opentelemetry-sdk.cr` v0.6.4 (last commit 2025-01-07)** —
fuller, and worse on the question that blocks.

- **Bare `puts` on the failure path**, at `exporters/http.cr:143` and
  `:168` and `buffered_exporter.cr:40`. Not `Log`; no binding, env var or
  setup can redirect them. Only patching the shard removes them.
- Same absent `tls:` hook; zero timeout calls in `src/`.
- Nine direct dependencies, one of them declared `branch: main`,
  unpinned — the shape `ui/shard.yml` documents refusing, for a failure
  mode that presents as struct-layout corruption at runtime.

`fdocr/opentelemetry` is a fork of the first. There is no third
candidate.

**So `burl-otel/` is a shard in this repo**, on the `raylib-widgets` and
`todotxt` precedent: zero dependencies, plain Crystal, its own flake
module, specs that run outside nix. What a wrapper around either library
would have had to supply is the TLS client, the bounded dropping queue,
the timeouts and the fiber — which is the whole exporter — while still
reporting raw exception messages through an API we do not control.

What that costs, recorded rather than glossed: we emit OTLP/**JSON**
rather than protobuf, and nobody outside this repo tracks the spec for
us. Both libraries last moved in January 2025, so the second cost is
smaller than it sounds.

### 6. A silent non-export is the failure nobody sees

Tracing that has quietly stopped working is worse than tracing that is
off, because the person believes they have it.

`Trace.health` is one record — sent, dropped, last success, last failure
and its kind — with **three renderings and no second source of truth**:
the Tracing panel, one non-repeating footer line on the first failure
after being enabled, and a stderr line on each working/failing transition
for `burl-mcp` and the CLI, which have no panel.

**A configuration error refuses at the moment it is made, not at export
time.** `OpenSSL::SSL::Context::Client#ca_certificates=` is
`SSL_CTX_load_verify_locations` and raises unless it returns 1, so a
missing, unreadable or malformed CA file fails while the person is
looking at the panel. The honest rendering of that is *not enabled* — the
checkbox does not latch on. A checkbox showing on while nothing is
exported is the exact failure this section exists to forbid.

There is deliberately **no `VerifyMode::NONE` branch anywhere**, not
behind an env var. An escape hatch is what the next surface inherits by
copying its neighbour, and a tracing feature that can be talked into not
verifying is worse than one that refuses.

### 7. Direction, not scope: metrics, logs, and auto-instrumentation

Paul has said he will later propose Crystal auto-instrumentation and a
full metrics stack. **None of that is built here**, and this section
grants no scope. What it does is fix the shape so that work is cheap
rather than a rewrite.

`burl-otel/` splits along the signal boundary:

- **Signal-agnostic:** the transport (TLS context, client, timeouts,
  backoff), the resource, the bounded dropping queue and batch policy,
  the health record, and the redaction allowlist. A metrics or logs
  exporter posts to `/v1/metrics` or `/v1/logs` through the same objects.
- **Traces only:** spans, ids, the trace encoder, and the `Tracer`.

And the auto-instrumentation seam is section 1's constraint restated:
because every span sits at a named method boundary, a later layer can
wrap those methods without touching a call site.

## Consequences

**The disabled path must cost nothing, and that is a design constraint
rather than an aspiration.** `Tracer.disabled` is a singleton whose
`#span` yields and returns. There is no `if tracing_enabled?` at the call
sites, because sixty of those is how the constraint gets forgotten in one
of them.

**A `Log.setup` at each binary's entry point is now load-bearing, and it
is wider than tracing.** Section 5 found that Crystal's default log
backend is stdout; that is true of *any* future shard or stdlib component
that logs, not only an OTel one. `burl-mcp` therefore binds everything to
stderr at startup. The two-bind block form is required, and the reason is
worth carrying: `Log.setup(sources, level, backend)` documents itself as
"discarding all previous configurations" and calls `builder.clear`, so
the obvious targeted redirect silences every other source in the process.
That was found by a positive control — an unrelated log line that should
have survived the redirect and vanished from both streams — and without
the control it would have shipped as a working fix.

**Tracing everything means the collector does the sampling.** Paul's
ruling, and it is the right one for #563 specifically: the question a
crash poses is what was *different* about the occurrence that crashed,
and that question needs the boring spans as its baseline. A burl that
traced only slow or failed operations would have nothing to compare the
crash against.

**Hostnames remain a hazard the design does not remove.** Crystal's
`Socket::Addrinfo.resolve` is a blocking `getaddrinfo` on the calling
thread, and burl-ui's frame loop yields to the scheduler exactly once per
frame. Paul's configured endpoint is an IP, so the resolve returns
immediately — but that is a fact about his configuration and not about
the code. The address is therefore resolved once, off the frame, at
enable time, and the exporter holds the result.

**The trace's own arrival has to be proved at the far end, not at the
near one.** A 200 from the collector's agent means the agent accepted it,
not that Tempo stored it; and an error response is both *shorter* and
*faster* than a success, so any size or latency taken off an unread
response flatters. The acceptance test is therefore a trace id printed by
the panel's test button **before** anyone goes looking, and then found in
Tempo through Grafana under that id.

**A green suite will not tell anyone this ADR's premises still hold.**
The one most likely to expire is section 4's: the moment somebody has a
reason to want an endpoint to travel with a notebook, `PORTABLE_KEYS` is
one line away from accepting it, and nothing in the tree would go red.
The guard that exists is `FileSettings`' own exhaustive-and-disjoint
assertion over `PINNABLE + NON_SETTINGS_KEYS`, which forces a new
portable key to be classified on purpose. It does not force anyone to
read this section first.
