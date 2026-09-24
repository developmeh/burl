# An OpenTelemetry exporter sized for a desktop application (ADR-0044).
#
# ## Why this is a shard in this repo rather than a dependency
#
# Two Crystal OpenTelemetry shards exist and both were audited on
# 2026-09-23 against the five questions this file's design turns on.
# ADR-0044 §5 carries the whole audit; the short version is that neither
# can take a custom CA, neither sets a timeout, one exports on the
# *caller's* fiber through a channel that blocks when full, and the
# other writes bare `puts` on its failure path -- which, in `burl-mcp`,
# is the JSON-RPC stream.
#
# So the five properties below are not aspirations, they are the reason
# this code exists at all. Every one of them was a "no" somewhere else.
#
# 1. **It never blocks the caller.** `burl-ui`'s frame loop yields to
#    Crystal's scheduler exactly once per frame (`ui/src/ui.cr`, the
#    `Fiber.yield` #394 added after a spawned listener was measured
#    never running). A `#span` that ends must return at deque speed.
# 2. **It never writes stdout.** Not `puts`, not `print`, and not
#    through `Log` -- Crystal's unconfigured `Log` backend is
#    `Log::IOBackend.new(@io = STDOUT)`, measured rather than assumed.
#    In `burl-mcp` stdout is the protocol and a stray line is a hang.
# 3. **It drops rather than grows.** A bounded deque, oldest out, with
#    a counter that rides the next successful export. The #563 specimen
#    held one file open for eleven days; an unbounded queue behind a
#    dead collector is a leak measured in weeks.
# 4. **It cannot crash the application.** The export fiber's body is a
#    bare rescue. A telemetry failure that took the editor with it
#    would be worse than no telemetry.
# 5. **It carries a redaction boundary.** ADR-0044 §3: a span carries
#    measurements and never content, and that includes a raw
#    `exception.message`, because a SQLite constraint failure is exactly
#    where a bound value gets quoted.
#
# ## It conforms to the specification, and the exceptions are the trap
#
# Paul's ruling: *"stick with our own module and make sure we conform to
# the spec."* His collector is the test, not the definition. ADR-0044 §6
# carries the whole of it against **OTLP 1.11.0**; the four things most
# likely to be got wrong while writing code in this directory:
#
# - **`traceId`/`spanId`/`parentSpanId` are HEX STRINGS**, not the
#   base64 the standard Protobuf JSON Mapping gives. A generic
#   proto-to-JSON step produces base64 and nothing accepts it.
# - **Enum values MUST be integers.** `1`, never
#   `"SPAN_KIND_INTERNAL"`. The standard mapping permits the names;
#   OTLP forbids them.
# - **64-bit ints are JSON STRINGS.** `"timeUnixNano": "17..."`.
# - **Do not parse an error body at all.** The spec says every 4xx/5xx
#   body is a protobuf `Status` message even for a JSON request;
#   Paul's collector sends JSON (measured 2026-09-24). Neither format
#   can be assumed, so read the status code and `Retry-After` and
#   treat the body as opaque diagnostic text. Never report a failure to
#   parse it as the reason the export failed.
#
# Retry only 429/502/503/504, honour `Retry-After`, and never retry any
# other 4xx -- a 400 is what a plain-`http` endpoint against a TLS-only
# collector returns, and retrying it turns a wrong setting into a loop.
# A `partialSuccess` body arrives with HTTP 200 and MUST NOT be retried.
#
# ## The split, and it is load-bearing for work nobody has approved yet
#
# Paul has said he will later propose Crystal auto-instrumentation and a
# full metrics stack. That is **direction and not scope** (ADR-0044 §8)
# -- nothing here builds it -- but the file layout is chosen so it is a
# addition rather than a rewrite:
#
#     SIGNAL-AGNOSTIC          reused verbatim by metrics and logs
#       attributes.cr   the attribute value type and its encoding
#       resource.cr     service.name/version/instance, the resource
#       queue.cr        the bounded dropping deque and batch policy
#       health.cr       sent/dropped/last-success/last-failure
#       redact.cr       the exception allowlist
#       transport.cr    TLS context, client, timeouts, backoff
#       exporter.cr     the one fiber, the inter-batch backoff, flush
#
#     TRACES ONLY              `metrics.cr` would sit beside these
#       span.cr         a span, its ids, its timing
#       tracer.cr       `Tracer`, the disabled no-op, `#span`
#       trace_encoder.cr spans -> an OTLP/JSON `/v1/traces` body,
#                       PLUS `OtlpJson`, which is signal-agnostic and
#                       is lodging in a traces file -- see below
#       trace_exporter.cr the encoder closure and the `Tracer` sink,
#                       which is all one signal has to supply the
#                       runtime in `exporter.cr`
#
# A metrics exporter posts to `/v1/metrics` through the *same*
# `Transport`, with the *same* `Resource`, `Queue` and `Health`. If a
# change makes one of the six signal-agnostic files know the word
# "span", that is the seam closing and it should be resisted.
#
# **One thing is in the wrong column today and this says so rather than
# letting the map quietly disagree with the territory.** `OtlpJson` --
# the `KeyValue`/`AnyValue` mapping every OTLP signal shares -- lives
# inside `trace_encoder.cr`. It is signal-agnostic and both that file's
# header and its own comment say so. It is not extracted yet because a
# `json_encoding.cr` with exactly one caller is speculative generality,
# and §8 is direction rather than scope.
#
# **The day a second encoder exists it MOVES rather than being copied.**
# That is the whole instruction, and it is written here rather than only
# beside the code because this block is the map somebody reads first.
#
# ## The auto-instrumentation seam
#
# `Tracer#span` is the only entry point, and burl's own instrumented
# seams are named methods -- `Database#save`, `Protocol#handle_line`,
# `App#reload_from_disk!`. **A span goes at the method boundary and
# never inside a method body**, because a later auto-instrumentation
# layer wraps named methods and cannot replace a span buried in one.
# That constraint costs nothing today and is the only thing that makes
# the later work cheap.

# **This file is `burl-otel.cr` with a HYPHEN while the directory beside
# it is `burl_otel/` with an UNDERSCORE, and neither is free to change.**
#
# Crystal resolves a bare `require "burl-otel"` against
# `lib/burl-otel/src/burl-otel.cr` -- the filename has to match the
# SHARD NAME, hyphen included. `HANDOFF.md` records this rule and it was
# hit anyway: the first `require "burl-otel"` from `backend/` failed
# with `can't find file 'burl-otel'`, which reads as a missing
# `shards install` rather than as a naming rule, and the nix build that
# produced it reported `exit=0` because the status came off a `tail`.
#
# The subdirectory keeps the underscore because every relative
# `require "./burl_otel/..."` below resolves by PATH rather than by
# shard name, and because that is Crystal's own convention inside a
# shard. The two spellings are both correct and are not a typo for
# somebody to tidy into agreement.
#
# Stdlib only, and the list is short on purpose -- ADR-0044 §5 is that
# this shard exists because the alternatives brought dependencies with
# them. `uri` is here for `URI.decode`, which is what percent-decodes an
# `OTEL_RESOURCE_ATTRIBUTES` value; `random/secure` mints trace ids.
require "random/secure"
require "uri"

# The requires mirror the split above, and a `metrics.cr` would join the
# second group rather than the first.
require "./burl_otel/attributes"
require "./burl_otel/resource"
require "./burl_otel/queue"
require "./burl_otel/health"
require "./burl_otel/redact"
require "./burl_otel/transport"
require "./burl_otel/span"
require "./burl_otel/tracer"
require "./burl_otel/trace_encoder"

# These two come last rather than each joining the column it belongs to,
# and the ordering is a fact about requires rather than about the split:
# `exporter.cr` is signal-agnostic and needs `transport.cr`, `queue.cr`
# and `health.cr` behind it; `trace_exporter.cr` is traces-only and
# needs both columns. The split above is about what a file may *know*,
# and these are the two files that join the halves without either half
# learning anything.
require "./burl_otel/exporter"
require "./burl_otel/trace_exporter"

module Burl
  # :nodoc:
  module OTel
    # This shard's own version, which is deliberately not burl's.
    #
    # `todotxt`'s flake module argues this at length and the argument is
    # the same here: a library's version is a statement about *its* API,
    # and nothing about burl's release cadence is a fact about OTLP
    # encoding. `flake-module.nix` reads `shard.yml` rather than this
    # constant; this one is what a dependent and a span's
    # `telemetry.sdk.version` read.
    VERSION = "0.1.0"
  end
end
