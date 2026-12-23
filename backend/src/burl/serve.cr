# Deliberately *not* required from `src/burl.cr`, and here that is a
# security property rather than a build-size one (ADR-0034 §6).
#
# `burl.cr` is what `ui/` pulls in as a `path:` shard dependency. Keeping
# the serve tree out of it means the desktop binary gains no *implicit*
# path to a listening socket by way of ordinary library growth — nobody
# adds a feature to `Notes` or `Database` and accidentally links `HTTP::
# Server` in behind it. `serve_spec.cr` asserts the half a future edit
# could quietly undo: that `src/burl.cr` requires nothing under `serve`.
#
# **That is no longer the whole of the guarantee, and has not been since
# #394.** Until then the sentence stopped here: "the HTTP server is not
# in that binary at all... the only thing that constructs one is the
# `serve` verb of `Burl::CLI`, which somebody has to type." `packages.
# burl-ui` now links this tree too — `ui/src/burl_ui/app_serve.cr`
# requires `burl-backend/burl/serve` directly, the identical one-line
# shape `cli.cr` below uses, rather than through `burl.cr` — because
# #323's own comment thread decided the UI needs a "Serve..." action and
# accepted
# the cost out loud: "the guarantee becomes a setting rather than a
# structural fact." ADR-0034 §6's 2026-09-06 amendment is where that
# acceptance is written down against the actual mechanism: the socket now
# exists in two binaries, not one, and in `burl-ui` it is reachable only
# from `App#start_serving!`, which nothing calls except a person clicking
# that action — the same "somebody has to type it" shape restated as
# "somebody has to click it." The bind address still defaults to
# `127.0.0.1` in both binaries, so reaching the LAN is still a second,
# explicit decision on top of that click.
#
# That is stricter than ADR-0023's dormancy, which is one compile-time
# constant, and stricter on purpose: 0023 argues a switch belongs at
# compile time rather than in an environment variable, because "an
# environment variable that could raise a security prompt would be a
# security prompt somebody can be made to see". A listening socket is the
# same argument with more at stake, and the UI's version of "compile
# time" is now "the one call site a code reviewer can grep for" —
# `serve_spec.cr` asserts that too, alongside the `burl.cr` example this
# comment used to say was the whole boundary.
require "./totp"
require "./serve/host_key"
require "./serve/host_statement"
require "./serve/known_hosts"
require "./serve/gate"
require "./serve/nonces"
require "./serve/signed_request"
require "./serve/stopped"
require "./serve/pair_requests"
require "./serve/blobs"
require "./serve/host"
require "./serve/address_follow"
require "./serve/client"
require "./serve/rehydrate"
require "./serve/carries"
require "./serve/compaction"
require "./serve/code_lines"
require "./serve/code_socket"
require "./serve/code_show_trace"
require "./discovery"
require "./serve/discovery_trace"
require "./serve/recent_hosts"
require "./serve/sync_record"
