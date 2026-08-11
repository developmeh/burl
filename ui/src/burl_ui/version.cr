module Burl
  module UI
    # The shipped version, baked in at compile time from the root
    # `VERSION` file by way of the `BURL_VERSION` environment variable
    # `ui/flake-module.nix`'s `buildPhase` exports.
    #
    # Same compile-time `{{ env(...) }}` shape `fonts.cr` uses for
    # `BURL_UI_FONT_PATH`, and for the same reason: the value ends up as
    # a string literal in the binary, so a released build cannot report a
    # version that disagrees with the derivation that produced it, and
    # nothing has to read a file at startup.
    #
    # Unlike the font path there is deliberately **no** runtime override.
    # A font path has to be overridable for testability (the render
    # harness runs against an unpackaged binary); a version that the
    # environment can change is a version that cannot be trusted in a bug
    # report, which is the only thing this exists for.
    #
    # The `|| "dev"` fallback is load-bearing, not defensive: `crystal
    # build`/`crystal spec` outside nix is the normal iteration loop here
    # (see HANDOFF's verified facts), `BURL_VERSION` is unset there, and
    # `env()` returns nil rather than failing. A build that says `dev` is
    # exactly what an unpackaged build should say.
    VERSION = {{ env("BURL_VERSION") || "dev" }}
  end
end
