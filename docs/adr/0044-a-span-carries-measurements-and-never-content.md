# 0044. A span carries measurements and never content, and burl exports it through its own shard

## Status

**Amended 2026-11-16 (sections 3 and 6)**, plan note 1307, slice SPANID.
Paul asked *"lets add identity to the spans"* so that traces in Tempo tell
machines apart, and chose *"Machine name + device id"*. The resource
now carries `host.name` and `host.id`; section 6 lists them and says
where each value comes from.

**Amended 2026-09-26 (section 3)**, plan note 253, D6. Paul: *"Verbatim
id"*, overruling that plan's pick of a hash. The structural note spans
(`burl.notes.create`, `.restore`, `.rename`, `.set_archived`, `.move`,
`.delete`; Open 351) carry the note's `stable_id` and its old and new
parent's, verbatim, as an exception to section 3's refusal of
`stable_id`s. Titles, bodies and the rest of that list stand:
`burl.notes.rename` names the note and neither of its titles.

**Accepted — 2026-09-26**, under Paul's ruling on #563 (2026-09-25):
*"#563 closes when 2 and 3 are done, and ADR-0044 moves from Proposed to
Accepted in the same change."* Item 2 (a test span's trace id found in
Tempo) was met on 2026-09-25; item 3, the footer line in section 7, landed
in the change that made this edit (note 201, option A, approved
2026-09-26).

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
| `burl.db.open` / `burl.db.close` | `Database.open`, `.create`, `.in_memory`, `#close` | the handle whose age #563 could not measure |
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
reason is section 8: a later auto-instrumentation layer wraps named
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

**Amended 2026-11-17 (plan 281, OPENFAST): `reclaimable_bytes` is
reported only when it is already known.** Its garbage half is
`Merkle#known_garbage_bytes`, the session's remembered answer, and both
the garbage figure and the sum are absent when nothing has walked the
object store yet, which is the case at every open. The reason is the one
above, met at a larger scale. Reading `reclaimable_bytes` on a cold
handle *is* a full walk of the object store, 11.27 s on a copy of
burl.burl (334 MB). Done for the `burl.db.open` span, it held every
traced `burl-mcp` start past the 30 s an MCP client gives a server to
connect, so an instrument that changed what it measured had stopped the
server it measured. The close and error spans and the crash report read
the same `ConnectionState` and get the same rule. They carry the figure
whenever anything in the session computed it, and never start a full
walk: a remembered answer is brought up to date from the roots added
since, and is dropped, to be walked for again later, when it cannot be.
A crash report's database "has just broken", the case
`ConnectionState`'s header already refuses extra walks for.

### 3. A span carries measurements and never content

This is the boundary the title names, and it is stated as refusals
because it cannot be walked back once bytes have left the machine.

**Never, in any span, attribute or event:** note bodies, block text,
titles, `rich_spans` or the editor buffer; guidance text; search queries,
find text and smart-view clauses; wiki-link targets, note `stable_id`s
and `[[title]]`s; task text, tags, contexts and projects; attachment
filenames and mime types; dictionary entries; either side of a conflict;
and MCP tool arguments.

*Amended 2026-09-26:* a structural note span names its note and that
note's parents by `stable_id`, verbatim. See *Status*.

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

*Amended 2026-11-16:* the machine's name is permitted too, as the
resource's `host.name`. See section 6.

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

**An ambient `OTEL_*` endpoint does not switch tracing on by itself.**
The gate is `BURL_TRACE` when that variable is present at all, and
`settings.json`'s `tracing_enabled` otherwise. Those `OTEL_*` variables
are routinely exported for a whole machine or container by something
that is not burl — a service mesh, a cluster-wide sidecar convention —
and starting to export because an ambient variable happens to exist is
the kind of thing §3 spends a section refusing to do quietly. They
answer *where to send*, never *whether to send*.

**And burl's own endpoint keys are bases, while the `OTEL_*` pair
follows the spec.** `OTEL_EXPORTER_OTLP_ENDPOINT` is a base and
`OTEL_EXPORTER_OTLP_TRACES_ENDPOINT` is per-signal, because somebody
exporting those is speaking that spec and expects its rules.
`settings.json`'s `tracing_endpoint` and `BURL_TRACE_ENDPOINT` get
`/v1/traces` appended, because the panel's field is captioned *Collector
address* and hinted `https://host:4318` — **the wireframe decides this,
not the key's name**, and the name argues the other way. One layer
appends and hands `Transport` a finished URL; splitting that decision
across the resolver and the transport would be one rule half-implemented
in two places.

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

### 6. It conforms to the OpenTelemetry specification, and says where it does not

Paul's ruling on reading the audit: *"stick with our own module and make
sure we conform to the spec."* Writing our own exporter is not a licence
to invent a wire format that happens to satisfy one collector. **The
target is the specification; his collector is the test, not the
definition.** A burl that emits something Tempo tolerates but an OTLP
receiver rejects would have to be rewritten the first time he changes
anything in that chain.

**Versions targeted:** OTLP specification **1.11.0**, and the
OpenTelemetry SDK environment-variable and trace API specifications as
of 2026-09-23. Every rule below was read off those documents while
writing this section, not recalled.

**The OTLP/JSON encoding, which is the Protobuf JSON Mapping with two
exceptions that bite.** Field names in lowerCamelCase; `int64`,
`fixed64` and `uint64` as **strings** (so `timeUnixNano` and
`startTimeUnixNano` are quoted); `Content-Type: application/json`. Then:

- **`traceId`, `spanId` and `parentSpanId` are case-insensitive hex
  strings**, not the base64 the standard mapping would give. This is the
  single most likely thing to get wrong, because base64 is what a
  generic protobuf-to-JSON step produces and the result is accepted by
  nothing.
- **Enum values MUST be integers.** The standard mapping permits the
  name strings; OTLP forbids them. So a span kind is `1`, never
  `"SPAN_KIND_INTERNAL"`.

**Endpoint construction, which has a rule that reads backwards.**
`OTEL_EXPORTER_OTLP_ENDPOINT` is a base and the exporter **appends**
`/v1/traces` to it. `OTEL_EXPORTER_OTLP_TRACES_ENDPOINT` is per-signal
and is used **as-is**, with no path appended. Defaults:
`http://localhost:4318` for OTLP/HTTP, `OTEL_EXPORTER_OTLP_TIMEOUT`
10 seconds, `OTEL_EXPORTER_OTLP_PROTOCOL` `http/protobuf` — see the
stated non-conformance below for what we do about that last one.
`OTEL_EXPORTER_OTLP_CERTIFICATE` is the trusted certificate for
verifying the server, `OTEL_EXPORTER_OTLP_HEADERS` is W3C-Baggage-shaped
key-value pairs, `OTEL_SERVICE_NAME` sets `service.name` and **beats**
a `service.name` inside `OTEL_RESOURCE_ATTRIBUTES`, and
`OTEL_SDK_DISABLED` defaults to `false` with only the case-insensitive
string `"true"` turning the SDK off.

burl's own `BURL_TRACE*` variables sit **on top** of all of these, per
§4's chain. They are a convenience over a conforming base, not a
replacement for it.

**Retry, which is narrower than the instinct.** Retry only **429, 502,
503 and 504**; honour `Retry-After` when present and use exponential
backoff with jitter when it is not; **never retry any other 4xx or
5xx**, and the spec singles out `400 Bad Request` as one the client MUST
NOT retry. That matters here because a plain-`http` endpoint against his
TLS-only collector returns exactly 400 — a configuration error, and
retrying it would turn a wrong setting into a loop.

**Partial success is an outcome, not a failure.** It arrives as HTTP
**200** with `partialSuccess` populated in the response body, and the
client **MUST NOT** retry it. `rejectedSpans` is counted into
`Trace.health` and surfaced as its own state; treating it as an error
would produce a retry storm against a collector that is working.

**Do not parse the error body at all.** The spec says the body of every
4xx and 5xx response MUST be a Protobuf-encoded `Status` message, even
for a request sent as JSON. Paul's collector **does not do that** — a
rejected request measured on 2026-09-24 came back as JSON
(`{"code":3,"message":"ID.UnmarshalJSONIter: length mismatch…"}`). So
neither format can be assumed. **Read the status code and the
`Retry-After` header; treat the body as opaque diagnostic text**, and
never report a failure to parse it as the reason the export failed.

#### The collector is lenient, so it cannot be the conformance test

Measured against Paul's collector on 2026-09-24, with a real span rather
than the empty `resourceSpans` a reachability check sends:

| sent | result |
|---|---|
| fully conformant span | **200**, `{"partialSuccess":{}}`, nothing rejected |
| `traceId`/`spanId` as **base64** | **400**, `ID.UnmarshalJSONIter: length mismatch` |
| `kind` as the **enum name string** | **200 — accepted** |
| `timeUnixNano` as a JSON **number** | **200 — accepted** |
| plain `http://` on the TLS port | **400**, "Client sent an HTTP request to an HTTPS server" |
| no CA supplied | TLS verify failure, no HTTP exchange |

**Two of the six are things the specification forbids and this collector
takes anyway.** That is the finding, and it is worth more than the four
that behaved: *"his collector accepted it"* is not evidence of
conformance, and an acceptance criterion resting on a 200 from
lenovo-server would have blessed a non-conformant encoder indefinitely.
The hex-id rule is enforced and would have been caught; the enum and
int64 rules are not, and would have shipped.

So the instruments are split by what each is fit for, and neither
substitutes for the other:

- **The hermetic check asserts the JSON shapes directly** — hex ids,
  integer enums, quoted int64s, lowerCamelCase — against the OTLP proto's
  JSON mapping. It is the conformance test.
- **The collector proves reachability, TLS and arrival**, and nothing
  about correctness beyond what it happens to reject.

The 400 on plain `http://` is also the concrete reason the never-retry
rule matters here rather than in the abstract: a scheme typo is a
configuration error that must surface, and retrying it would turn a
wrong setting into a loop.

**Attribute names use semantic conventions where one exists.**
`service.name`, `service.version`, `service.instance.id`;
`telemetry.sdk.name` = `burl-otel`, `telemetry.sdk.language` =
`crystal`, `telemetry.sdk.version`; `exception.type` and
`exception.message` on exception events; span status per the trace API.
**Everything burl-specific goes under `burl.*`** and nowhere else, so a
reader can tell at a glance which attributes are ours to change.

*Amended 2026-11-16 (plan 1307):* the resource also carries `host.name`
and `host.id`, both semantic-convention names. Without them, two
machines exporting to one collector differ only by
`service.instance.id`, which changes every run, so Tempo cannot say
which machine a trace came from. `host.name` is the name the machine
already writes attribution under (`Burl::Attribution.host`: the
`BURL_HOSTNAME` override, else the hostname up to its first dot, as
discovery spells it).
`host.id` is the device id from system config, which section 3
already permits. The id belongs to a config folder, not to a computer:
it is the file `device_id` in burl's config folder, so two operating
system users on one machine report two ids, and a `~/.config` synced
between machines reports one. When burl cannot write that folder, the
id is a fresh UUIDv7 on every run, because nothing keeps the one it
generated. Both reach `Resource` as arguments from
`Burl::Trace.resource`, which burl-ui, burl-mcp and the CLI all call,
so `burl-otel` still depends on nothing in the backend.
`OTEL_RESOURCE_ATTRIBUTES` overrides either one, as it does every
other argument. Both values go to whatever collector is configured.

§3's redaction lands on `exception.message`, and that is conformant
rather than a deviation: the convention makes that attribute optional,
so omitting or withholding it is a choice the spec allows.

**Stated non-conformances, listed rather than left silent.** A gap
somebody has to discover is worse than one written down:

- **No gRPC.** OTLP/HTTP only. A desktop app does not need a second
  transport and gRPC would be the dependency this shard exists to avoid.
- **No protobuf encoding.** We send `http/json` only. The spec's default
  protocol is `http/protobuf`, so **a conforming
  `OTEL_EXPORTER_OTLP_PROTOCOL` of `grpc` or `http/protobuf` must be
  refused loudly with the reason**, not silently downgraded to JSON. A
  silent downgrade is how somebody spends an afternoon wondering why
  their protobuf receiver is quiet.
- **No metrics, logs or profiles.** Traces only, today. §8 is why the
  transport does not assume otherwise.
- **No context propagation.** Nothing here reads or writes W3C
  `traceparent`. burl talks to no traced peer; `burl-mcp` and `burl-ui`
  are separate processes on one file, not an RPC chain.

### 7. A silent non-export is the failure nobody sees

Tracing that has quietly stopped working is worse than tracing that is
off, because the person believes they have it.

`Trace.health` is one record — sent, dropped, last success, last failure
and its kind — with **three renderings and no second source of truth**:
the Tracing panel, one non-repeating footer line on the first failure
after being enabled, and a stderr line on each working/failing transition
for `burl-mcp` and the CLI, which have no panel. The footer line was
claimed here before it existed; it was built on 2026-09-26
(`Burl::UI::TracingNotice`, for 2.5 seconds, in the file-details zone,
wording the panel's own sentence for the failure).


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

**But "refuse at the moment it is made" does not cover every setting,
and the line is whether the fact is static or dynamic.** A CA path that
will not load is a **typo**: it is a statement about the local
filesystem, it is false the instant it is typed, and it will never
become true on its own. Refusing it is right. A hostname that will not
resolve is a statement about **the network**, and the overwhelmingly
likely cause is a VPN that is not up *yet*. Refusing that would mean
tracing cannot be enabled at boot before the tunnel comes up, and cannot
recover without restarting burl — so a resolution failure is **recorded
into `Trace.health` and retried**, not refused.

The test for the next setting that has to choose: **can this become true
without anybody typing anything?** If yes, record and retry. If no,
refuse while the person is still looking at the panel.

**One residual is known, narrow, and unfixed.** The address is resolved
once at enable time, on the fiber that enables tracing, which is what
this document's consequences require. It does **not** stop
`HTTP::Client` calling `getaddrinfo` again when it reconnects — there is
no hook on it that takes a resolved address, and rewriting the URI's
host to the IP would break TLS hostname verification. So for a
**hostname** endpoint a reconnect can stall the frame for as long as the
resolver takes. It is a per-outage event rather than a per-batch one,
`Transport` holds one long-lived client, and Paul's endpoint is an IP —
which is a fact about his configuration and not about this code. Closing
it means `Transport` growing a resolved-address parameter and a separate
TLS hostname, and that is a decision rather than a tidy-up.

**And the expiry worry this raised is bounded, which is worth recording
because the unbounded version of it was reported first.** The collector's
*leaf* certificate expires 2026-12-20 and cert-manager renews it, which
read as "a renewal could silently turn a working setup into a
verification failure". What we pin is the **CA**, and
`~/.config/burl/observability-ca.crt` is `CN=observability-ca` with
`notAfter` **2036-09-18** — read off the file rather than assumed. So a
leaf renewed under that CA is transparent to burl, and only a rotation
of the CA itself would need the file re-copying. That is a fact about
Paul's PKI rather than about this code, and it is the sort that expires:
re-read the file rather than trusting this sentence.

### 8. Direction, not scope: metrics, logs, and auto-instrumentation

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
