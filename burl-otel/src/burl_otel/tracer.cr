# `Tracer`, the disabled no-op, and `#span` -- the one entry point.
#
# **TRACES ONLY** (ADR-0044 §8).
#
# This is also the auto-instrumentation seam. ADR-0044 §1: *a span goes
# at the method boundary and never inside a method body*, because a
# later layer wraps named methods and cannot replace a span buried in
# one. Nothing here enforces that -- it is a constraint on the call
# sites in `backend/` and `ui/` -- but this is the file whose shape
# makes it possible, and the reason `#span` takes a block rather than
# handing out `#start` and `#end`.
module Burl
  module OTel
    # Where a finished span goes. The exporter supplies one; it is a
    # bounded `Queue#push` and must not block, allocate unboundedly or
    # raise.
    alias Sink = Proc(Span, Nil)

    # An exception, turned into the attributes of an `exception` event.
    #
    # This is the redaction boundary (ADR-0044 §3) expressed as a
    # parameter, which is what lets `redact.cr` supply the allowlist
    # without this file knowing what is on it.
    alias Redactor = Proc(Exception, Attributes)

    # Starts spans, hands finished ones to a sink.
    class Tracer
      # **The default redactor is the maximally private one, and that is
      # the decision this file most has to get right.**
      #
      # ADR-0044 §3: a SQLite or Crystal exception message can quote a
      # bound value, and a constraint or type failure is exactly where a
      # value gets quoted. The allowlist that widens this for the
      # classes #563 cares about -- the `objects.hash` type skew,
      # `CheckpointBusy`, a migration failure, all of which are
      # class-and-shape rather than content -- lives in `redact.cr` and
      # is supplied by whoever constructs the `Tracer`.
      #
      # The two are not equally important. An allowlist that is too
      # narrow costs somebody an afternoon; a *default* that is too wide
      # ships a person's note text to a host, and cannot be walked back
      # once the bytes have left the machine. So the failure direction
      # here is "too little detail", always -- which means that if
      # `redact.cr` is ever bypassed, misconfigured, or not yet wired
      # up, nothing leaks.
      #
      # `exception.message` is absent rather than emptied. The semantic
      # convention makes that attribute optional, so omitting it is
      # conformant (ADR-0044 §6), and an empty string would read to a
      # person as *an exception with no message*.
      # `burl.exception.message_withheld` is what says otherwise -- it
      # is §3's "fixed withholding notice", and it is under `burl.*`
      # because §6 puts everything of ours there.
      #
      # `exception.stacktrace` is absent too, and not by oversight: a
      # Crystal backtrace carries absolute paths, and an inlined frame
      # can carry an argument.
      DEFAULT_REDACTOR = ->(exception : Exception) {
        attributes = Attributes.new
        attributes["exception.type"] = exception.class.name
        attributes["burl.exception.message_withheld"] = true
        attributes
      }

      # The singleton no-op.
      #
      # ADR-0044's consequences: *"`Tracer.disabled` is a singleton
      # whose `#span` yields and returns. There is no
      # `if tracing_enabled?` at the call sites, because sixty of those
      # is how the constraint gets forgotten in one of them."* Handing a
      # call site this object instead of a live tracer is the whole
      # mechanism, and it is why `#span` is the only entry point.
      def self.disabled : Tracer
        DisabledTracer::INSTANCE
      end

      getter health : Health?

      def initialize(
        @sink : Sink,
        @redactor : Redactor = DEFAULT_REDACTOR,
        @health : Health? = nil,
      )
      end

      # Starts a span, yields it, ends it, and hands it to the sink.
      # Returns whatever the block returned.
      #
      # ## On an exception
      #
      # The status becomes `Error`, an `exception` event is recorded
      # through the redactor, and **the caller's exception is re-raised
      # unchanged** -- the same object, so the same class, the same
      # message and the same callstack (Crystal's `raise` leaves an
      # already-populated callstack alone, measured rather than
      # assumed). A tracer that swallowed or rewrapped it would be a
      # tracer that changed the program it was measuring, and it would
      # be found by somebody debugging the wrong exception.
      #
      # ## Why the sink and the redactor are called inside a guard
      #
      # Both are supplied by the caller, and both run on a path where an
      # exception of their own would *replace* the application's. ADR-0044's
      # fourth property is that telemetry cannot crash the application;
      # here the sharper form is that it cannot crash it **with the
      # wrong exception**, which is worse than crashing it, because the
      # stack trace then names telemetry and the real fault is gone.
      #
      # ## `started`, for work found to be worth a span only once it is over
      #
      # The span begins at `started` instead of now, so it covers work
      # that ran before the block. Its wall start is now, less the
      # monotonic time since `started`, so start and end are on the same
      # clock, as `Span` requires. burl-ui's slow frame is the caller: a
      # frame is known to be slow only when it ends, and a span opened
      # around every frame would allocate on every frame to keep a few.
      def span(
        name : String,
        attributes : Attributes? = nil,
        kind : SpanKind = SpanKind::Internal,
        parent : Span? = nil,
        started : Time::Instant? = nil,
        &
      )
        span = new_span(name, attributes, kind, parent, started)

        begin
          yield span
        rescue exception
          span.set_status(StatusCode::Error, exception.class.name)
          guard { span.add_event("exception", @redactor.call(exception)) }
          raise exception
        ensure
          span.finish
          guard { @sink.call(span) }
        end
      end

      private def new_span(name : String, attributes : Attributes?, kind : SpanKind, parent : Span?,
                           started : Time::Instant?) : Span
        # A parent that is the no-op carries OTLP's invalid context --
        # all-zero ids -- so inheriting from it would mint a trace
        # nothing can look up. It happens whenever a live tracer is
        # nested inside a block a disabled one yielded, which is a
        # perfectly ordinary thing for two binaries sharing a call path
        # to do.
        parent = nil if parent && parent.noop?

        now = Time.instant
        started ||= now
        Span.new(
          name,
          kind: kind,
          attributes: attributes,
          trace_id: parent.try(&.trace_id),
          parent_span_id: parent.try(&.span_id),
          start_at: Time.utc - (now - started),
          start_monotonic: started,
        )
      end

      # Runs `yield` and records anything it raises rather than letting
      # it out.
      #
      # This is the one place in this shard that swallows an exception,
      # and it is deliberate. There is no logging here -- ADR-0044's
      # second property is that nothing may write stdout, and Crystal's
      # unconfigured `Log` backend *is* stdout, which in `burl-mcp` is
      # the JSON-RPC stream -- so `Health` is where a failure goes. With
      # no `Health` supplied it is genuinely silent, which is the price
      # of a `Tracer` constructed without one.
      private def guard(&) : Nil
        yield
      rescue exception
        # The class name only, on the same terms as `DEFAULT_REDACTOR`:
        # a detail string reaches a panel and a stderr line, and
        # ADR-0044 §3 does not have an exemption for the exporter's own
        # errors.
        @health.try(&.record_failure(FailureKind::Internal, exception.class.name))
      end
    end

    # The tracer that does nothing, of which there is one.
    #
    # `#span` yields `Span.noop` and returns the block's value. No span
    # is allocated, no attributes list is allocated, nothing written to
    # the yielded span is kept, and nothing is enqueued -- so a call
    # site instrumented for tracing costs a virtual call and a block
    # invocation when tracing is off.
    #
    # It is a subclass rather than a flag on `Tracer` because a flag is
    # a branch, and a branch is a thing that can be got wrong in one of
    # the sixty places ADR-0044 is worried about. Here the branch
    # happens once, where the tracer is chosen.
    class DisabledTracer < Tracer
      INSTANCE = DisabledTracer.new

      # A sink that is never called, because `#span` never reaches it.
      # It exists because `Tracer` requires one, and a `nil` sink would
      # put a nil check on the live path to save a constant on the dead
      # one.
      NULL_SINK = ->(_span : Span) { }

      def initialize
        super(NULL_SINK)
      end

      def span(
        name : String,
        attributes : Attributes? = nil,
        kind : SpanKind = SpanKind::Internal,
        parent : Span? = nil,
        started : Time::Instant? = nil,
        &
      )
        yield Span.noop
      end
    end
  end
end
