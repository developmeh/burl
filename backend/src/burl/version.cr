module Burl
  # The shipped version, baked in at compile time from the root
  # `VERSION` file by way of the `BURL_VERSION` environment variable
  # `backend/flake-module.nix`'s `burl-mcp` buildPhase exports.
  #
  # Same shape as `ui/src/burl_ui/version.cr`, for the same reason: a
  # version the environment can change at runtime is not one that can be
  # trusted in a bug report, and `burl-mcp` had been reporting its
  # `initialize` handshake's `serverInfo.version` as a hardcoded "0.1.0"
  # regardless of the binary's actual build — this is what fixes that at
  # the source rather than at the one call site that happened to notice.
  #
  # `|| "dev"` outside nix for the same reason `burl_ui`'s does: `crystal
  # build`/`crystal spec` run unpackaged is the normal iteration loop
  # here, `BURL_VERSION` is unset there, and a build that says `dev` is
  # exactly what an unpackaged build should say.
  VERSION = {{ env("BURL_VERSION") || "dev" }}
end
