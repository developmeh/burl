# The export runtime: one fiber that drives Queue -> encode -> Transport
# -> Health, and the three ADR-0044 properties that live in the driving
# rather than in any of the four things driven.
#
# **SIGNAL-AGNOSTIC** (ADR-0044 §8), and generic over what it exports
# for exactly that reason: a metrics exporter is this file verbatim with
# a different encoder and a different signal path. The encoder arrives
# as a **callable**, which is the whole seam -- if a declaration, a
# signature or a branch in this file ever names `Span`, that seam has
# closed. `trace_exporter.cr` is the traces-shaped binding and is the
# only place the word appears.
#
# ## Three of the five properties are made true here
#
# **1. It never blocks the caller.** `#export` is a bounded `Deque`
# push and a branch, and there is deliberately **no `Channel`** anywhere
# in this file. A `Channel#send` is the obvious way to hand a fiber some
# work and it is the exact defect ADR-0044 §5 disqualified
# `jgaskins/opentelemetry` for: a buffered channel blocks its sender
# once it is full, so the frame loop would stall behind a collector.
# The consequence of having no channel is that the export fiber cannot
# be *woken*, only *found waiting*, which is why it polls on `#tick`.
# A quarter of a second of added latency on a five-second batch window
# is the price, and it is the right way round -- the cost lands on the
# telemetry and never on the person typing.
#
# **3. It drops rather than grows.** `Queue` does the dropping; what is
# here is making sure the count is never lost. `Queue#take_dropped`
# **zeroes**, so it must be taken exactly once per export attempt and
# routed to exactly one of `Health#record_success` (the ride-along
# ADR-0044 §3 names) or `Health#record_dropped` (the outage path
# `Health`'s own comment argues for: during an outage no export
# succeeds, so a ride-along alone would report `dropped == 0` for a
# fortnight while the queue overflowed).
#
# **4. It cannot crash the application.** The fiber body is a bare
# rescue that records a `FailureKind::Internal` and keeps looping. The
# `#export` side needs no guard of its own because `Tracer#span` already
# calls its sink inside one.
#
# ## Backoff here is BETWEEN batches; `Transport` retries WITHIN a post
#
# Two different things with one name, and running them together is how
# an exporter DDoSes a collector that is coming back up. `Transport`
# owns attempts 1..3 of a single POST on ADR-0044 §6's narrow list
# (429/502/503/504, `Retry-After` honoured). This file owns the pause
# before the *next* batch is attempted at all: 5s, 10s, 30s, 60s, then
# 60s for ever, jittered.
#
# **A non-retryable failure gets no backoff, and that is not an
# oversight.** A 400 is what a plain-`http` endpoint against a TLS-only
# collector returns (ADR-0044 §6, measured) -- a configuration error,
# not congestion. Backing off on it would slow down the loop that
# surfaces the typo without making the typo any less wrong. So the
# predicate is congestion, and it has two members `Outcome#retryable?`
# cannot supply: a refused connection and a timeout are set
# `retryable: false` there because `Transport` must not *re-POST* them,
# which is a different question from whether this file should wait
# before building the next batch.
#
# ## DNS is resolved once, at construction, and this is not the whole fix
#
# ADR-0044's consequences: `Socket::Addrinfo.resolve` is a blocking
# `getaddrinfo` **on the calling thread**, and Crystal's scheduler is
# cooperative and single-threaded here -- so a lookup on the export
# fiber stalls the frame loop just as surely as one on the frame loop
# would. Paul's endpoint is an IP and returns without a lookup, and that
# is a fact about his configuration rather than about this code.
#
# So the resolve is paid once, on whichever fiber constructs the
# exporter, at the moment tracing is enabled. **What that does not do is
# stop `HTTP::Client` calling `getaddrinfo` itself when it connects** --
# there is no hook on it that takes a resolved address, and `Transport`
# is what would have to grow one. What is bought today is real and
# smaller than it sounds: the first lookup, which is the one that can
# time out, happens at enable time; the OS resolver cache then serves
# the connect; and `Transport` holds one long-lived client, so a connect
# is a per-outage event rather than a per-batch one. `#resolved_address`
# is held so that a later `Transport` able to take one needs no change
# here.
#
# **A name that will not resolve is recorded, not raised.** ADR-0044 §7
# refuses a bad CA at the moment the setting is made, and this is
# deliberately not that: a CA path that does not load is a typo, while a
# name that does not resolve is very often a laptop whose VPN is not up
# yet. Refusing would mean tracing could not be enabled at boot and
# could not recover without a restart.
require "socket"

module Burl
  module OTel
    # One encoded batch, and the two counts the caller cannot recompute.
    #
    # **SIGNAL-AGNOSTIC, and it duplicates `TraceEncoder::Payload`'s
    # shape on purpose.** `Payload` lives in a TRACES ONLY file, so the
    # generic runtime naming it would close §8's seam for the sake of
    # three fields. The day `OtlpJson` moves out of `trace_encoder.cr`
    # into the `json_encoding.cr` that file's own header already
    # promises, these two should become one type and `Payload` should be
    # the one that goes.
    #
    # `skipped` is items the encoder refused -- an unfinished span, in
    # the traces case. They are a loss and are counted as one, which is
    # the only reason the number has to come back out of the encoder at
    # all.
    struct EncodedBatch
      getter body : String
      getter count : Int32
      getter skipped : Int32

      def initialize(@body : String, @count : Int32, @skipped : Int32 = 0)
      end

      # Nothing to post. Distinct from "nothing happened": a batch that
      # is empty because every member was skipped still has drops to
      # record.
      def empty? : Bool
        @count.zero?
      end
    end

    # Told that `Health#state` has just CHANGED, and handed the record
    # that changed.
    #
    # **ADR-0044 §7's third rendering, and the only one of the three with
    # nowhere to draw.** The panel and the footer are read off `Health`
    # whenever somebody looks; `burl-mcp` and the CLI have no panel and
    # no footer, so the only moment either of them can say anything is
    # the moment the answer changes. Hence an edge and not a poll.
    #
    # **It is an EDGE, and that is the property most easily got wrong.**
    # A collector that is down stays down: a hook called per failed
    # export would print a line every few seconds for as long as the
    # outage lasted, which is a log rather than a signal. The edge is
    # `Health#record_*`'s own `Bool` return and nothing else -- that
    # record is the single source of truth ADR-0044 §7 forbids a second
    # of, and this file deliberately keeps no parallel copy of the last
    # state to compare against.
    #
    # It is handed the whole `Health` rather than a state, a kind and a
    # detail, for the same reason: three arguments assembled here would
    # be a second, lossier copy of a record the callee can already read.
    #
    # It runs on the export fiber. A sink that blocks stalls exporting
    # and nothing else -- `#export` is still a bounded `Deque` push -- and
    # a sink that raises is caught; see `#report_transition`.
    alias TransitionSink = Proc(Health, Nil)

    # The fiber that exports, and everything about when it runs.
    class Exporter(T)
      # How often the export fiber wakes to ask whether a batch is
      # ready. See the no-`Channel` argument in this file's header --
      # this number exists because the fiber cannot be signalled.
      #
      # It bounds `#flush`'s latency too, which is the reason it is not
      # larger: a CLI that emits three spans and exits waits this long
      # and not five seconds.
      DEFAULT_TICK = 250.milliseconds

      # The inter-batch pause, indexed by consecutive congested
      # failures, and the last entry repeats for ever.
      BACKOFF_STEPS = [5.seconds, 10.seconds, 30.seconds, 60.seconds]

      # **Full-width downward**, the same shape and for the same reason
      # as `Transport::JITTER_FRACTION`: a uniform draw from half the
      # step to the whole of it, so several burls that lost one
      # collector do not come back in lockstep. The nominal figure is
      # therefore the ceiling of the pause rather than its mean.
      JITTER_FRACTION = 0.5

      # What `#flush` waits by default. Long enough for a batch to
      # encode and post over a working link, short enough that a CLI
      # exiting against a dead collector is not noticeably slower.
      DEFAULT_FLUSH_TIMEOUT = 5.seconds

      # `#flush` polls rather than waiting on anything, for the same
      # reason there is no channel: a `Channel` between these two fibers
      # is a thing that can block the wrong one. This is the resolution
      # of its deadline.
      FLUSH_POLL = 5.milliseconds

      # Whether the fiber has been started, and whether it may be.
      #
      # Three states rather than a `started` boolean because `#export`
      # after `#stop` must not resurrect the fiber, and a boolean cannot
      # tell "not yet" from "no longer".
      enum Stage
        Idle
        Running
        Stopped
      end

      getter queue : Queue(T)
      getter health : Health
      getter transport : Transport
      getter stage : Stage = Stage::Idle

      # The endpoint's address as it resolved at construction, or `nil`
      # if it did not. Held rather than used -- see the DNS paragraph in
      # this file's header for exactly what that is and is not worth.
      getter resolved_address : Socket::IPAddress? = nil

      # `resolver`, `random`, `tick` and `backoff_steps` are parameters
      # for one reason each and all four are about the specs being
      # runnable rather than about flexibility: a spec must be able to
      # assert that DNS is touched exactly once without owning a
      # nameserver, to pin a jittered delay, to drive a batch boundary
      # without waiting a real five seconds, and to watch the
      # progression reach its cap without waiting a real hundred and
      # five. The last one is the one that would otherwise be untestable
      # rather than merely slow -- a ladder whose cap nothing exercises
      # is a `Math.min` nobody has ever run.
      #
      # `on_transition` is the only one of the parameters that is not
      # for the specs. It is a constructor argument rather than a setter
      # because **the first transition can happen inside this method**:
      # a name that will not resolve is recorded below, and a binary that
      # attached its sink afterwards would be silent about exactly the
      # failure a person most needs telling about -- tracing that was
      # never going to work at all.
      def initialize(
        @transport : Transport,
        @encode : Proc(Array(T), EncodedBatch),
        @queue : Queue(T) = Queue(T).new,
        @health : Health = Health.new,
        @tick : Time::Span = DEFAULT_TICK,
        @random : Random = Random.new,
        @backoff_steps : Array(Time::Span) = BACKOFF_STEPS,
        resolver : Proc(URI, Socket::IPAddress)? = nil,
        @on_transition : TransitionSink? = nil,
      )
        raise ArgumentError.new("backoff_steps must not be empty") if @backoff_steps.empty?

        resolve = resolver || ->(uri : URI) { Exporter.resolve(uri) }

        begin
          @resolved_address = resolve.call(@transport.endpoint)
        rescue exception
          # Recorded rather than raised, and recorded as a connection
          # failure rather than a misconfiguration, because that is what
          # an unresolvable name usually is. `Health`'s detail is read in
          # a panel row, so it is the class name and the host and never a
          # resolver's prose.
          report_transition if @health.record_failure(
                                 FailureKind::ConnectionFailed,
                                 "could not resolve #{@transport.endpoint.hostname}: #{exception.class.name}"
                               )
        end
      end

      # The endpoint's address, resolved once.
      #
      # `Socket::Type::STREAM` rather than the default because we are
      # about to open a TCP connection and an unfiltered `getaddrinfo`
      # returns the same address once per socket type, which would make
      # `#first` a coin toss between TCP and UDP.
      def self.resolve(uri : URI) : Socket::IPAddress
        host = uri.hostname || uri.host || ""
        port = uri.port || (uri.scheme == "https" ? 443 : 80)
        Socket::Addrinfo.resolve(host, port, type: Socket::Type::STREAM).first.ip_address
      end

      # Hands one finished item to the export fiber, and **this is
      # ADR-0044's first property in four lines**.
      #
      # A branch, a `Deque#push` and possibly a `Deque#shift`. It never
      # waits, never allocates unboundedly, never posts and never
      # resolves. It does not yield either, which matters more than it
      # looks: a caller pushing a burst gets all of it in before the
      # export fiber runs at all, so a burst is bounded by the queue
      # rather than interleaved with a POST.
      #
      # It is unguarded on purpose -- `Tracer#span` already calls its
      # sink inside `#guard`, and a second rescue here would be a second
      # place `FailureKind::Internal` comes from for one event.
      def export(item : T) : Nil
        return if @stage.stopped?

        start if @stage.idle?
        @queue.push(item)
        nil
      end

      # Starts the export fiber, once. Idempotent, and never restarts a
      # stopped exporter.
      #
      # Lazy because tracing that is enabled and has nothing to say
      # should cost no fiber: `burl-mcp` handling a `tools/list` and
      # exiting never reaches this.
      def start : Nil
        return unless @stage.idle?

        @stage = Stage::Running
        spawn(name: "burl-otel-export") { run }
        nil
      end

      # Stops the fiber after its current work. Non-blocking: it sets a
      # flag the loop reads, so a fiber parked in a POST against a hung
      # collector finishes that POST and then exits. Blocking here would
      # put the hung collector back on the caller's fiber, which is the
      # property this whole file exists to hold.
      def stop : Nil
        @stage = Stage::Stopped
        nil
      end

      # Drain and post what is queued, bounded, then return.
      #
      # **The reason this method exists**: a CLI that emits three spans
      # and exits is otherwise invisible, because three spans is neither
      # a full batch nor five seconds of waiting.
      #
      # Returns whether the flush completed. `false` means the deadline
      # expired first -- the fiber was mid-POST against something that
      # is not answering -- and **not** that anything was lost yet.
      # A caller that then exits does lose it; a caller that carries on
      # does not.
      #
      # The work happens on the export fiber, never here. Draining and
      # posting from the calling fiber would mean two fibers posting on
      # one `HTTP::Client` across a yield point, and it would put the
      # POST back on the caller.
      def flush(timeout : Time::Span = DEFAULT_FLUSH_TIMEOUT) : Bool
        # Nothing has ever been exported, so there is no fiber and
        # nothing to wait for. Not merged with the queue-empty case:
        # an empty queue on a *running* exporter may still have a batch
        # in flight, and reporting that as flushed is how a CLI loses
        # the spans it just drained.
        return true if @stage.idle?
        return false if @stage.stopped?

        target = @flush_requests + 1
        @flush_requests = target
        deadline = Time.instant + timeout

        while @flush_completions < target
          return false if Time.instant >= deadline
          sleep FLUSH_POLL
        end

        true
      end

      # Flush, then stop. What a binary calls on the way out.
      def shutdown(timeout : Time::Span = DEFAULT_FLUSH_TIMEOUT) : Bool
        flushed = flush(timeout)
        stop
        flushed
      end

      # Whether the next batch is being held back, and for how much
      # longer. Public because it is the only observable difference
      # between a congested failure and a configuration one, and a
      # property nothing can assert is a property that rots.
      def backing_off?(now : Time::Instant = Time.instant) : Bool
        if until_instant = @backoff_until
          now < until_instant
        else
          false
        end
      end

      def backoff_remaining(now : Time::Instant = Time.instant) : Time::Span?
        until_instant = @backoff_until
        return nil if until_instant.nil?
        return nil if now >= until_instant

        until_instant - now
      end

      # How many congested failures in a row the backoff has counted.
      # Zero when the last export was accepted or failed for a reason
      # that is not congestion.
      def backoff_attempts : Int32
        @backoff_index + 1
      end

      # `-1` is "no backoff", so `@backoff_steps[@backoff_index]` is
      # never reached with it.
      @backoff_index : Int32 = -1
      @backoff_until : Time::Instant? = nil

      # Two monotonically increasing counters rather than a flag,
      # because a flag cannot tell "the flush I asked for" from "a
      # flush somebody else asked for while I was waiting".
      @flush_requests : Int64 = 0_i64
      @flush_completions : Int64 = 0_i64

      private def run : Nil
        until @stage.stopped?
          tick
          sleep @tick
        end
      ensure
        # The fiber that owns the client is the fiber that closes it.
        # Closing from `#stop` would close it under an in-flight POST.
        begin
          @transport.close
        rescue exception
          record_internal(exception)
        end
      end

      # One pass. **ADR-0044's fourth property is this method's rescue**:
      # whatever the encoder, the transport or the health record does,
      # the loop above keeps looping and the application never sees it.
      private def tick : Nil
        if pending = pending_flush
          # Its own rescue, so that an internal error still completes
          # the flush. Leaving `@flush_completions` behind would make
          # `#flush` wait out its whole deadline for a failure that had
          # already happened.
          begin
            drain_all
          rescue exception
            record_internal(exception)
          ensure
            @flush_completions = pending
          end
          return
        end

        return if backing_off?
        return unless @queue.batch_ready?

        export_batch(@queue.drain)
      rescue exception
        record_internal(exception)
      end

      private def pending_flush : Int64?
        @flush_requests > @flush_completions ? @flush_requests : nil
      end

      # Everything queued, in batch-sized posts.
      #
      # Bounded by what the queue could have been holding when the
      # flush was asked for, so a producer that keeps pushing cannot
      # hold the fiber here for ever -- which would starve `#stop` and,
      # through it, the process exit this method exists to serve.
      private def drain_all : Nil
        rounds = (@queue.capacity // @queue.batch_size) + 1

        rounds.times do
          break if @queue.empty?
          export_batch(@queue.drain)
        end
      end

      private def export_batch(items : Array(T)) : Nil
        return if items.empty?

        encoded = @encode.call(items)

        # Items the encoder refused are gone, and a loss nobody counted
        # is the reading ADR-0044 §7 exists to prevent. Recorded before
        # the early return, because a batch that is *entirely* skipped
        # is the case where the count matters most.
        @health.record_dropped(encoded.skipped) if encoded.skipped > 0
        return if encoded.empty?

        record(@transport.post(encoded.body), encoded)
      end

      # The one place `Queue#take_dropped` is called, and it is called
      # on **every** export attempt -- which is what makes "exactly
      # once" a property of the code rather than of a reader's care.
      # It zeroes, so a second reader would see nothing and a path that
      # skipped it would carry a fortnight-old count for ever.
      #
      # **It is also the only place `on_transition` fires from on the
      # ordinary path, and each fire is gated on the `Bool` the record
      # itself returned.** Writing `report_transition` unconditionally
      # under any of the three branches below is the defect ADR-0044 §7
      # exists to prevent: a collector that is down stays down, and this
      # method runs once per export attempt.
      private def record(outcome : Transport::Outcome, encoded : EncodedBatch) : Nil
        dropped = @queue.take_dropped

        if outcome.accepted?
          report_transition if @health.record_success(encoded.count, dropped)
          clear_backoff
          return
        end

        if outcome.partial?
          # `Outcome` knows what was rejected and never what was sent --
          # it never saw the batch -- so the subtraction is here.
          # Clamped because a collector reporting more rejected than we
          # sent would otherwise make `Health#sent` go backwards.
          rejected = outcome.rejected
          rejected = encoded.count.to_i64 if rejected > encoded.count
          changed = @health.record_partial_success(encoded.count.to_i64 - rejected, rejected, outcome.detail, dropped)
          report_transition if changed
          # ADR-0044 §6: a 200 with `partialSuccess` is a *working*
          # collector, and pausing on it would be backing off from
          # something that is fine.
          clear_backoff
          return
        end

        # The outage path `Health#record_dropped` exists for: no export
        # succeeded, so there is no ride-along to carry this, and the
        # alternative is reporting "it stopped working and lost
        # nothing".
        @health.record_dropped(dropped) if dropped > 0
        # `outcome.status` has always been here; it used to stop at this
        # line and be re-derived downstream from the detail string's
        # `HTTP nnn` prefix. See `Health#last_failure_status`.
        report_transition if @health.record_failure(outcome.kind, outcome.detail, outcome.status)

        congested?(outcome) ? advance_backoff : clear_backoff
      end

      # A failure of this shard's own, recorded and reported on the same
      # terms as any other. Extracted only because there are three
      # sites and the third of three copies is the one that forgets the
      # edge.
      #
      # The class name and nothing else, on `DEFAULT_REDACTOR`'s terms:
      # ADR-0044 §3 has no exemption for the exporter's own exceptions,
      # and this detail reaches a stderr line as well as a panel row.
      private def record_internal(exception : Exception) : Nil
        report_transition if @health.record_failure(FailureKind::Internal, exception.class.name)
      end

      # Hands the record to the binary's sink, if it has one.
      #
      # **A sink that raises is swallowed, and the two alternatives were
      # both worse.** Letting it out kills the export fiber -- this is
      # called from inside `#record`, whose caller is `#tick`, whose
      # rescue would then call this again -- which is ADR-0044's fourth
      # property broken by the thing reporting on it. Recording a
      # `FailureKind::Internal` instead would make `Health` say tracing
      # is failing when exports are arriving perfectly well, and §7's
      # whole subject is that record not lying about whether telemetry
      # gets through. So the failure of a *reporter* is not allowed to
      # become a fact about the *export*, and there is nowhere else in
      # this shard for it to go: there is no logging here at all, on
      # purpose (`burl-mcp`'s stdout is a protocol).
      #
      # The sinks this is written for are one `IO#puts` each.
      private def report_transition : Nil
        sink = @on_transition
        return if sink.nil?

        sink.call(@health)
      rescue
        # Deliberately empty -- see above.
      end

      # Is this the collector being busy or absent, or is it the
      # settings being wrong? Only the first earns a pause.
      #
      # The two kinds below are `retryable: false` in `Outcome` and that
      # is correct there: `Transport` must not re-POST a refused
      # connection three times in a row on one batch. Whether *this*
      # file should wait before building the next batch is a different
      # question with a different answer, and conflating them is how a
      # dead collector gets a connection attempt every 250ms.
      private def congested?(outcome : Transport::Outcome) : Bool
        return true if outcome.retryable?

        outcome.kind.connection_failed? || outcome.kind.timeout?
      end

      private def advance_backoff : Nil
        @backoff_index = Math.min(@backoff_index + 1, @backoff_steps.size - 1)
        @backoff_until = Time.instant + jittered(@backoff_steps[@backoff_index])
      end

      private def clear_backoff : Nil
        @backoff_index = -1
        @backoff_until = nil
      end

      private def jittered(step : Time::Span) : Time::Span
        step * (1.0 - JITTER_FRACTION * @random.rand)
      end
    end
  end
end
