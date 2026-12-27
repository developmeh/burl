require "burl-otel"
require "./terminal_text"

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

    # What tracing can say on stderr. Every such line is built by `.line`
    # and known again by `.line?`, so a program that reads a child's stderr
    # for the reason it failed can leave tracing's lines out (plan 1507, BUG
    # FORKREASON). The words are read by other releases of burl too: a
    # changed opening keeps its old one in `.line?`.
    enum Said
      Working
      Rejecting
      Failing
      Unused
      NotEnabled
      NotFlushed

      def opening : String
        case self
        in .working?     then "tracing working"
        in .rejecting?   then "tracing partly rejected"
        in .failing?     then "tracing failing"
        in .unused?      then "tracing has exported nothing yet"
        in .not_enabled? then "tracing not enabled"
        in .not_flushed? then "could not flush tracing"
        end
      end

      # What stands between the opening and the detail.
      def separator : String
        not_enabled? || not_flushed? ? ": " : " -- "
      end
    end

    # One of tracing's lines, always one line: a newline in `detail` would
    # start a second one that `.line?` does not know.
    def self.line(program : String, said : Said, detail : String? = nil) : String
      detail = detail.try(&.scrub.gsub(/\s*[\r\n]+\s*/, " "))
      detail ? "#{program}: #{said.opening}#{said.separator}#{detail}" : "#{program}: #{said.opening}"
    end

    # Whether `line` is one of tracing's own, from any of burl's programs.
    # Only its start is asked, so a reason that mentions tracing is not one.
    def self.line?(line : String) : Bool
      text = line.sub(/\A[\w-]+: /, "")
      Said.values.any? { |said| text.starts_with?(said.opening) }
    end

    # ADR-0044 §7's third rendering: one line, on an edge, for the two
    # binaries that have no panel and no footer (#563 S7).
    #
    # ## Why the prose lives here and not in each binary
    #
    # §7 gives `Trace.health` *three renderings and no second source of
    # truth*. The record is the thing that must not be duplicated, and
    # two binaries each formatting their own sentence would not be a
    # second record -- but it would be two answers to "what does
    # `State::Rejecting` say to a person", free to drift, in files
    # nothing compares. One function, two callers, and a spec that reads
    # the string.
    #
    # ## What it may say
    #
    # ADR-0044 §3, and the boundary is that **every field quoted here is
    # already in `Health`**, which is the record the panel shows. The
    # detail was written by whoever recorded the failure -- `Transport`
    # scrubs and clamps its own, `Health.clamp` caps the rest -- and this
    # function adds nothing and reaches for nothing new. It scrubs again
    # anyway, because a detail that reached `Health` from somewhere other
    # than `Transport` (the unresolvable-hostname one, built from a name
    # out of `settings.json`) has been through no such filter, and **a
    # newline in a stderr line would turn one line into two**, which is
    # the property the reds here count.
    #
    # It renders from one `Health#snapshot` rather than the getters, for
    # the reason `Health`'s class note gives: the sink runs after the
    # record's lock is released, so another thread's writer can be
    # mid-record while this reads.
    def self.transition_line(program : String, record : Burl::OTel::Health) : String
      health = record.snapshot
      case health.state
      in .working?
        line(program, Said::Working, "#{health.sent} span(s) sent, #{health.dropped} dropped")
      in .rejecting?
        line(program, Said::Rejecting, "#{health.rejected} rejected: #{scrub(health.last_failure_detail)}")
      in .failing?
        line(program, Said::Failing, "#{health.last_failure_kind}: #{scrub(health.last_failure_detail)}")
      in .unused?
        # Not reachable today: nothing sets `Unused`, so nothing can
        # transition *to* it. It is an arm rather than a `raise` because
        # an exhaustive `case` over `State` is the thing that makes a
        # future member somebody's decision, and a reporter that aborts
        # the export fiber to complain about a state it did not expect
        # is a worse answer than a line.
        line(program, Said::Unused)
      end
    end

    # The resource every burl binary exports with: its own name and
    # version, plus which machine it runs on (plan 1307, SPANID).
    #
    # `host.name` is the name this machine writes attribution under, and
    # `host.id` is its device id, so a trace and a line's author name the
    # machine the same way. burl-ui, burl-mcp and the CLI all build their
    # resource here, so none of them can drop the two fields.
    def self.resource(service_name : String, service_version : String) : Burl::OTel::Resource
      Burl::OTel::Resource.new(
        service_name,
        service_version,
        host_name: Burl::Attribution.host,
        host_id: Burl::DeviceId.current,
      )
    end

    # The sink `Exporter` takes, bound to a program name and an `IO`.
    #
    # **STDERR by default and there is no stdout branch anywhere in this
    # file.** `burl-mcp`'s stdout is the JSON-RPC protocol and one stray
    # line corrupts a session for the rest of its life; the `io`
    # parameter exists so a spec can read the string back, and is not an
    # invitation to point it somewhere else.
    def self.transition_sink(program : String, io : IO = TerminalText::ERROR) : Burl::OTel::TransitionSink
      ->(health : Burl::OTel::Health) do
        io.puts transition_line(program, health)
        nil
      end
    end

    # Printable ASCII, clamped, through `Transport`'s own scrubber so
    # that a panel row and a stderr line cannot disagree about what a
    # detail looks like.
    private def self.scrub(detail : String) : String
      Burl::OTel::Transport.scrub(detail)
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

    # The span a seam deep below its caller should name as its parent,
    # for the fiber asking. `Tracer#span` has no ambient current span on
    # purpose (burl-otel's tracer.cr), so this is burl's, and it is
    # narrow: it is set only by `.with_parent`, only around one call, and
    # only for the fiber that set it. `nil` means "a root span", which is
    # what every seam produced before this existed.
    #
    # Per fiber rather than one class variable, because a span named as
    # parent by a fiber that has since yielded would otherwise become the
    # parent of whatever another fiber does next.
    @@parents = {} of Fiber => Burl::OTel::Span

    def self.parent : Burl::OTel::Span?
      @@parents[Fiber.current]?
    end

    # Make `span` the parent `.parent` answers, for this fiber, for the
    # duration of the block; then put back whatever was there. The one
    # user today is burl-mcp's `burl.mcp.tool`, so that the structural
    # spans `Notes` emits (`burl.notes.*`) nest under the tool call that
    # caused them.
    def self.with_parent(span : Burl::OTel::Span, &)
      fiber = Fiber.current
      previous = @@parents[fiber]?
      @@parents[fiber] = span
      begin
        yield
      ensure
        if previous
          @@parents[fiber] = previous
        else
          @@parents.delete(fiber)
        end
      end
    end
  end
end
