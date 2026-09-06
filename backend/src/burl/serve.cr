# Deliberately *not* required from `src/burl.cr`, and here that is a
# security property rather than a build-size one (ADR-0034 §6).
#
# `burl.cr` is what `ui/` pulls in as a `path:` shard dependency. Keeping
# the serve tree out of it means there is no code path from `burl-ui` to a
# listening socket, and no switch to find either: the HTTP server is not
# in that binary at all. The only thing that constructs one is the `serve`
# verb of `Burl::CLI`, which somebody has to type — and even then the bind
# address defaults to `127.0.0.1`, so reaching the LAN is a second
# explicit decision.
#
# That is stricter than ADR-0023's dormancy, which is one compile-time
# constant, and stricter on purpose: 0023 argues a switch belongs at
# compile time rather than in an environment variable, because "an
# environment variable that could raise a security prompt would be a
# security prompt somebody can be made to see". A listening socket is the
# same argument with more at stake. `serve_spec.cr` asserts the half a
# future edit could quietly undo — that `src/burl.cr` requires nothing
# under `serve`.
require "./totp"
require "./serve/host_key"
require "./serve/known_hosts"
require "./serve/gate"
require "./serve/blobs"
require "./serve/host"
require "./serve/client"
require "./serve/rehydrate"
