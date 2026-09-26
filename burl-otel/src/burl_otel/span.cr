# A span: its ids, its timing, what it measured.
#
# **TRACES ONLY** (ADR-0044 §8). A `metrics.cr` would sit beside this
# file and share everything under it.
#
# **No JSON in this file.** Ids are bytes, not hex; timestamps are
# integers, not strings; the kind is an enum, not a number in a
# document. ADR-0044 §6's three conformance traps -- hex ids rather than
# base64, integer enums rather than names, 64-bit integers as JSON
# strings -- are all encoding decisions and all belong to
# `trace_encoder.cr`, in one place where they can be got right once.
module Burl
  module OTel
    # OTLP's `SpanKind`, with its wire numbers.
    #
    # The numbers are here rather than in the encoder because they are
    # the specification's, not a rendering choice: OTLP forbids the name
    # strings the standard Protobuf JSON Mapping would permit (ADR-0044
    # §6), so `1` is what a span kind *is* and not how it happens to be
    # written down today. An encoder that reads `kind.value` cannot
    # drift from this table; one that switched on the member names
    # could.
    #
    # `SPAN_KIND_UNSPECIFIED = 0` is deliberately absent. The spec says
    # implementations should use `INTERNAL` where they would have
    # emitted it, so a member for it would exist only to be a mistake
    # somebody could make.
    enum SpanKind
      Internal = 1
      Server   = 2
      Client   = 3
      Producer = 4
      Consumer = 5
    end

    # The trace API's status. `Unset` is the default and `Ok` is
    # reserved for an application deliberately saying so; burl's
    # instrumentation sets `Error` and otherwise leaves it alone.
    enum StatusCode
      Unset = 0
      Ok    = 1
      Error = 2
    end

    # Something that happened at a point inside a span.
    #
    # Immutable, because an event is a record of an instant and there is
    # no such thing as amending one.
    struct Event
      getter name : String
      getter time_unix_nano : Int64
      getter attributes : Attributes

      def initialize(@name : String, @time_unix_nano : Int64, @attributes : Attributes)
      end
    end

    # One measured operation.
    #
    # ## The timing, which is the part that is easy to get wrong
    #
    # OTLP wants `startTimeUnixNano` and `endTimeUnixNano`: two
    # wall-clock instants. The obvious implementation reads the wall
    # clock twice, and it is wrong, because **the duration is then the
    # difference between two readings of a clock that can move on its
    # own.** This machine suspends and resumes; NTP steps it. A span
    # that straddles either gets a duration that is minutes long or
    # negative, and a negative duration is a bug that gets debugged as a
    # bug in whatever the span was measuring.
    #
    # So there are three readings and only one of them is a wall clock:
    #
    #   - `Time.utc` once, at start, which is the epoch anchor;
    #   - `Time.instant` at start and again at end, whose difference
    #     is the elapsed time and cannot go backwards.
    #
    # `Time.instant` is Crystal's monotonic clock; `Time.monotonic` is
    # the deprecated spelling of the same thing, and
    # `ui/src/burl_ui/app.cr` says so at its own double-click timer. The
    # parameter below keeps the word "monotonic" because that is what
    # the field is *for*, and a reader meeting `Time::Instant` should
    # not have to work out whether it is a wall clock.
    #
    # The end wall time is *derived*: start plus elapsed. It is
    # therefore not what a clock said when the span ended, and that is
    # the trade -- a duration that is always right, against an end
    # instant that inherits whatever error the start instant had. For
    # tracing that is the correct side to be wrong on, because every
    # question asked of a trace is about a duration or an ordering
    # within one trace, and both survive a constant offset.
    #
    # ## The nanoseconds fit, and here is the arithmetic
    #
    # `Time#to_unix_ns` returns an `Int128` (measured -- it is not
    # `Int64`, which is what a reader expects). It is narrowed to
    # `Int64` here because OTLP's field is a 64-bit fixed and because
    # `Int64` is what arithmetic elsewhere in this shard uses.
    # Nanoseconds since 1970 exceed `Int64::MAX` in the year 2262; burl
    # will have other problems.
    #
    # ## No Mutex here: `Queue`'s lock orders the handoff
    #
    # A span is mutated by the fiber that created it and read by the
    # export fiber after `#finish`. Since #569 S2, burl-ui's export fiber
    # is in the `burl-network` context, so those two can be on different
    # OS threads. The creator has finished with a span before
    # `Queue#push` takes it, and the encoder reads it only after
    # `Queue#drain` has returned it. Both of those take the queue's one
    # lock, so every write here happens before every read there. A span
    # that stayed mutable after it was pushed would need a lock of its
    # own, and nothing does that today.
    class Span
      # OTLP's id widths, and the spec's: a 16-byte trace id and an
      # 8-byte span id.
      TRACE_ID_BYTES = 16
      SPAN_ID_BYTES  =  8

      getter trace_id : Bytes
      getter span_id : Bytes
      getter parent_span_id : Bytes?
      getter name : String
      getter kind : SpanKind
      getter attributes : Attributes
      getter events : Array(Event)
      getter status_code : StatusCode
      getter status_description : String
      getter start_unix_nano : Int64

      # `nil` until `#finish`. The encoder must not be handed an
      # unfinished span, and this is how it can tell.
      getter end_unix_nano : Int64?

      def initialize(
        @name : String,
        kind : SpanKind = SpanKind::Internal,
        attributes : Attributes? = nil,
        trace_id : Bytes? = nil,
        span_id : Bytes? = nil,
        parent_span_id : Bytes? = nil,
        start_at : Time = Time.utc,
        start_monotonic : Time::Instant = Time.instant,
      )
        @kind = kind
        @attributes = attributes || Attributes.new
        @events = [] of Event
        @status_code = StatusCode::Unset
        @status_description = ""

        # A root span mints a trace id; a child inherits its parent's.
        # `Random::Secure` rather than `Random` because a trace id is
        # the key somebody looks a trace up by, and two burls that
        # started in the same second must not be able to collide.
        @trace_id = trace_id || Random::Secure.random_bytes(TRACE_ID_BYTES)
        @span_id = span_id || Random::Secure.random_bytes(SPAN_ID_BYTES)
        @parent_span_id = parent_span_id

        # The two anchors, and `#finish` combines them. Both are
        # parameters, and `start_monotonic` is a parameter for one
        # reason worth stating: the claim this class makes is *the end
        # instant is the start instant plus monotonic elapsed, never a
        # second wall-clock reading*, and a claim that cannot be handed
        # both clocks separately cannot be asserted at all -- a spec
        # would be reduced to timing a real span and checking the
        # duration looked plausible, which is true of the wrong
        # implementation too.
        @start_unix_nano = start_at.to_unix_ns.to_i64
        @start_monotonic = start_monotonic
        @end_unix_nano = nil
      end

      # The shared do-nothing span a disabled `Tracer` yields.
      #
      # See `NoopSpan`. It is reached through `Span` because every call
      # site's block parameter is typed `Span`, and the whole point of
      # the disabled path is that a call site cannot tell.
      def self.noop : Span
        NoopSpan::INSTANCE
      end

      # False only for `Span.noop`. Ask this before *constructing* an
      # attribute that costs something to compute -- ADR-0044 §2's eight
      # PRAGMAs, for instance. It is not `if tracing_enabled?` at a call
      # site, which ADR-0044's consequences forbid; it is the question
      # of whether a value is worth computing, and it has a real answer
      # on both sides.
      def recording? : Bool
        !noop? && !ended?
      end

      # Whether this is the shared no-op instance. Separate from
      # `#recording?` because that one is the trace API's predicate and
      # goes false when a span ends, which is a different question from
      # "is this a real span at all".
      def noop? : Bool
        false
      end

      def ended? : Bool
        !@end_unix_nano.nil?
      end

      # Nanoseconds from start to end; `nil` while the span is open.
      #
      # Never negative, and that is a property of the monotonic clock
      # rather than of a clamp here -- a clamp would turn the symptom of
      # a wrong anchor into a plausible-looking zero.
      def duration_nanos : Int64?
        if finish = @end_unix_nano
          finish - @start_unix_nano
        end
      end

      # Idempotent: the first call fixes the end instant and later ones
      # are ignored.
      #
      # `Tracer#span` ends the span in an `ensure`, so a caller who also
      # ends it inside the block is the ordinary case rather than a
      # mistake -- and a second end that moved the timestamp would
      # silently add the time spent unwinding to whatever the span was
      # measuring.
      def finish(now : Time::Instant = Time.instant) : Nil
        return if ended?
        @end_unix_nano = @start_unix_nano + elapsed_nanos(now)
      end

      # Per the trace API, a description is meaningful only on `Error`;
      # it is dropped rather than stored for the other two, so that no
      # encoder has to decide whether to emit it.
      def set_status(code : StatusCode, description : String = "") : Nil
        @status_code = code
        @status_description = code.error? ? description : ""
      end

      # An event's timestamp is anchored the same way the end is: the
      # span's start wall time plus monotonic elapsed. An event that
      # read the wall clock directly could land before its own span's
      # start.
      def add_event(name : String, attributes : Attributes? = nil, now : Time::Instant = Time.instant) : Nil
        @events << Event.new(
          name,
          @start_unix_nano + elapsed_nanos(now),
          attributes || Attributes.new,
        )
      end

      # `Time::Span#total_nanoseconds` is a `Float64`, whose 53-bit
      # mantissa stops being exact somewhere around 104 days; seconds
      # plus the nanosecond component is exact for any span. The cost of
      # getting this wrong is invisible -- a duration that is quietly
      # approximate -- so it is done the exact way even though no span
      # burl emits is anywhere near the boundary.
      private def elapsed_nanos(now : Time::Instant) : Int64
        elapsed = now - @start_monotonic
        elapsed.to_i * 1_000_000_000_i64 + elapsed.nanoseconds
      end
    end

    # The span a disabled tracer yields: one instance, process-wide,
    # that records nothing.
    #
    # ADR-0044's consequences make the disabled path a design constraint
    # rather than an aspiration -- *"there is no `if tracing_enabled?`
    # at the call sites, because sixty of those is how the constraint
    # gets forgotten in one of them"*. That only works if the object a
    # call site is handed behaves like a span and costs nothing, which
    # is what this is.
    #
    # Its context is OTLP's invalid one: all-zero ids. Nothing encodes
    # it, because nothing exports it -- a disabled tracer has no sink --
    # and the zeros are what a debugger shows somebody who has got hold
    # of this object by accident.
    class NoopSpan < Span
      INSTANCE = NoopSpan.new

      def initialize
        super(
          "",
          attributes: Attributes.discard,
          trace_id: Bytes.new(TRACE_ID_BYTES),
          span_id: Bytes.new(SPAN_ID_BYTES),
        )
      end

      def noop? : Bool
        true
      end

      # Every mutator is a no-op, including `#finish`. A no-op span that
      # accumulated events, or that let its `end_unix_nano` be set,
      # would be a process-lifetime leak on the path whose entire
      # justification is that it allocates nothing.
      #
      # Attribute writes are stopped one layer down, by
      # `Attributes.discard`, which is why there is no `attributes`
      # override here.
      def finish(now : Time::Instant = Time.instant) : Nil
      end

      def set_status(code : StatusCode, description : String = "") : Nil
      end

      def add_event(name : String, attributes : Attributes? = nil, now : Time::Instant = Time.instant) : Nil
      end
    end
  end
end
