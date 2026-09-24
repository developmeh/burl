require "burl-otel"

module Burl
  # The one place a burl process keeps its tracer (#563, ADR-0044).
  #
  # ## Why this exists rather than each caller holding one
  #
  # Three slices instrument three subsystems -- `Database`, `MCP::Protocol`
  # and `App` -- and none of them owns the others. Without a single
  # accessor each would have grown its own way to reach a tracer, and the
  # first one to need a *second* tracer would have found three answers to
  # "which one is live".
  #
  # It is deliberately a module-level accessor rather than an argument
  # threaded through constructors. `Database#save` is reached from the
  # UI, from `burl-mcp` and from the CLI, and giving it a tracer
  # parameter would mean every one of those call paths passing one
  # through -- the shape `Merkle#transactional` already refused for a
  # connection, and for the same reason: threading a session argument
  # through nine private methods is a worse class of change than the one
  # being fixed.
  #
  # ## It is off, and off costs nothing
  #
  # `@@tracer` starts as `Tracer.disabled`, whose `#span` yields the
  # block and returns. So a binary that never calls `.tracer=` never
  # resolves a configuration, never opens a socket, never spawns a fiber
  # and never allocates a span -- and **no call site anywhere is written
  # `if tracing_enabled?`**, which is ADR-0044's consequence about sixty
  # call sites and the one of them somebody forgets.
  #
  # That property is what makes it safe for `burl-mcp` to link this at
  # all. Its stdout is the JSON-RPC protocol; an exporter that did
  # anything on load would be a hang rather than a feature.
  #
  # ## Who sets it, and when
  #
  # Each binary's entry point, once, after it has resolved its
  # configuration through `Burl::Trace::Resolution` -- `ui.cr` for
  # burl-ui, `mcp.cr` for burl-mcp, `cli.cr` for the CLI. Never a
  # library, never a `Database`, and never twice: a second assignment
  # while the first exporter's fiber is running would orphan that fiber
  # holding a queue nobody drains.
  #
  # **A spec that sets it must restore it**, because this is process
  # state and the next example inherits whatever the last one left.
  # `.with_tracer` is that, and it restores through an `ensure` so a
  # failing example does not leak a live exporter into the rest of the
  # suite.
  module Trace
    @@tracer : Burl::OTel::Tracer = Burl::OTel::Tracer.disabled

    # The process's tracer. Never nil, so no call site tests for one.
    def self.tracer : Burl::OTel::Tracer
      @@tracer
    end

    # Install the tracer. An entry point's job, once, after configuration.
    def self.tracer=(tracer : Burl::OTel::Tracer) : Burl::OTel::Tracer
      @@tracer = tracer
    end

    # Whether anything is actually being traced. **For reporting, never
    # for gating a span** -- a call site that branches on this is the
    # `if tracing_enabled?` the disabled singleton exists to delete.
    # `App`'s footer and the Tracing panel are the intended callers.
    def self.active? : Bool
      !@@tracer.same?(Burl::OTel::Tracer.disabled)
    end

    # Swap the tracer for the duration of a block, then put back whatever
    # was there. The only safe way for a spec to touch process state.
    def self.with_tracer(tracer : Burl::OTel::Tracer, &)
      previous = @@tracer
      @@tracer = tracer
      begin
        yield
      ensure
        @@tracer = previous
      end
    end
  end
end
