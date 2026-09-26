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
# ## Where the export fiber runs: `launch:` (#569 S2)
#
# ADR-0044's consequences: `Socket::Addrinfo.resolve` is a blocking
# `getaddrinfo` **on the calling thread**. The same is true of the one
# `HTTP::Client` calls when it connects. In the default execution
# context there is one scheduler (`Burl::Runtime` asserts it), so an
# export fiber there that is resolving stalls every other fiber in that
# context. In burl-ui, one of those fibers is the frame. S0's resolver
# control measured it: a 3003 ms frame at a reconnect, with the shim
# delaying `getaddrinfo` by 3000 ms.
#
# **`launch:` is how a binary moves the fiber somewhere else.** It is
# handed the fiber's body and starts it, so burl-ui passes one that
# spawns into its `burl-network` context (ADR-0049 option (v-a): blocking
# work gets its own context, and the frame stays where it is). A resolve
# or a connect then blocks only that context's thread. It is a callable
# rather than a `Fiber::ExecutionContext` so that this shard names no
# runtime type. Without it, the fiber is a plain `spawn` in the caller's
# context, which is where burl-mcp and burl-backend keep it.
#
# A launched exporter shares three things with the threads that call it.
# `Queue` and `Health` each carry one `Mutex` (see their notes), and the
# fields the two sides both touch here (`@stage` and the two flush
# counters) are `Atomic`. The backoff fields and `@resolved_address` are
# written only by the export fiber. Their public readers are for the
# specs, which read them after waiting for the value they expect.
#
# ## DNS is resolved once, at the start, and this is not the whole fix
#
# Without `launch:`, the resolve is paid once, on whichever fiber
# constructs the exporter, at the moment tracing is enabled. **With
# `launch:`, the constructor starts the fiber at once and the resolve is
# the first thing the fiber does**, so it runs in the launched context
# and never on the caller. Tracing reports an unresolvable name at
# enable time either way. Only the thread that pays for the lookup
# differs.
#
# **What neither does is stop `HTTP::Client` calling `getaddrinfo`
# itself when it connects.** There is no hook on it that takes a
# resolved address, and `Transport` is what would have to grow one.
# What the early resolve buys is smaller than it sounds. The first
# lookup, which is the one that can time out, happens at enable time,
# and `Transport` holds one long-lived client, so a connect happens once
# per outage rather than once per batch. The connect still calls
# `getaddrinfo` again: S0's shim counted 2 calls on master 2378d3a3 in 25 s
# of its resolver control, one at enable and one at the first connect,
# and each was delayed the full 3000 ms. `#resolved_address`
# is held so that a later `Transport` able to take one needs no change
# here. The connect's lookup is the one `launch:` exists to take off the
# frame.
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

    # `TransitionSink` and the argument for it now live in `health.cr`,
    # beside the `#transition` that fires it. It moved there with the
    # sink itself: `Exporter` was one of two writers to a shared
    # `Health` and the only one that could reach a sink, which is the
    # defect that move fixes. `on_transition:` is still an `Exporter`
    # constructor argument, because that is where every binary supplies
    # it and because the first transition can happen inside
    # `#initialize`; it is installed on `@health` there.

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

      # Written by the caller's threads (`#export`, `#start`, `#stop`) and
      # read by the export fiber, which may be on another thread.
      @stage = Atomic(Stage).new(Stage::Idle)

      def stage : Stage
        @stage.get
      end

      # The endpoint's address as it resolved at the start, or `nil` if
      # it did not, or has not yet on a launched exporter. Held rather
      # than used -- see the DNS paragraph in this file's header for
      # exactly what that is and is not worth.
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
      # for the specs. It stays an argument *here*, rather than moving
      # to `Health.new` with the sink itself, because this is where
      # every binary supplies it and because **the first transition can
      # happen inside this method**: a name that will not resolve is
      # recorded below, and a binary that attached its sink afterwards
      # would be silent about exactly the failure a person most needs
      # telling about -- tracing that was never going to work at all.
      #
      # What it does now is *install* it on `@health`, first thing, so
      # the ordering above still holds and the other writer to that same
      # record -- `Tracer#guard`, via `TraceExporter.tracer` -- is
      # reported through the same sink. See `Health#on_transition`.
      #
      # `launch` is not for the specs either. It is where the export
      # fiber runs (this file's header, #569 S2). Given one, the
      # constructor starts the fiber at once, and the resolve moves onto
      # it. The unresolvable-name transition is then recorded from the
      # launched fiber, shortly after construction rather than inside it.
      # The sink is installed first either way.
      def initialize(
        @transport : Transport,
        @encode : Proc(Array(T), EncodedBatch),
        @queue : Queue(T) = Queue(T).new,
        @health : Health = Health.new,
        @tick : Time::Span = DEFAULT_TICK,
        @random : Random = Random.new,
        @backoff_steps : Array(Time::Span) = BACKOFF_STEPS,
        resolver : Proc(URI, Socket::IPAddress)? = nil,
        on_transition : TransitionSink? = nil,
        @launch : Proc(Proc(Nil), Nil)? = nil,
      )
        raise ArgumentError.new("backoff_steps must not be empty") if @backoff_steps.empty?

        @health.on_transition = on_transition if on_transition

        @resolver = resolver || ->(uri : URI) { Exporter.resolve(uri) }

        if @launch
          start
        else
          resolve_endpoint
        end
      end

      # The one resolve: in the constructor without `launch:`, or first
      # thing on the launched fiber with it.
      private def resolve_endpoint : Nil
        @resolved_address = @resolver.call(@transport.endpoint)
      rescue exception
        # Recorded rather than raised, and recorded as a connection
        # failure rather than a misconfiguration, because that is what
        # an unresolvable name usually is. `Health`'s detail is read in
        # a panel row, so it is the class name and the host and never a
        # resolver's prose.
        @health.record_failure(
          FailureKind::ConnectionFailed,
          "could not resolve #{@transport.endpoint.hostname}: #{exception.class.name}"
        )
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
      # A branch, a `Deque#push` and possibly a `Deque#shift`, under the
      # queue's lock. It never allocates unboundedly, never posts and
      # never resolves. The only wait is for that lock, and the lock is
      # held for at most one `#drain` of a batch, never across I/O. In the
      # default context an uncontended lock does not yield, which matters
      # more than it looks: a caller pushing a burst gets all of it in
      # before a same-context export fiber runs at all, so a burst is
      # bounded by the queue rather than interleaved with a POST.
      #
      # It is unguarded on purpose -- `Tracer#span` already calls its
      # sink inside `#guard`, and a second rescue here would be a second
      # place `FailureKind::Internal` comes from for one event.
      def export(item : T) : Nil
        stage = @stage.get
        return if stage.stopped?

        start if stage.idle?
        @queue.push(item)
        nil
      end

      # Starts the export fiber, once. Idempotent, and never restarts a
      # stopped exporter. The compare-and-set is what makes "once" hold
      # when two threads export their first item at the same moment.
      #
      # Lazy without `launch:`, because tracing that is enabled and has
      # nothing to say should cost no fiber: `burl-mcp` handling a
      # `tools/list` and exiting never reaches this. A launched exporter
      # is started by its constructor, because its first act is the
      # resolve.
      def start : Nil
        _, started = @stage.compare_and_set(Stage::Idle, Stage::Running)
        return unless started

        if launch = @launch
          launch.call(-> { run })
        else
          spawn(name: "burl-otel-export") { run }
        end
        nil
      end

      # Stops the fiber after its current work. Non-blocking: it sets a
      # flag the loop reads, so a fiber parked in a POST against a hung
      # collector finishes that POST and then exits. Blocking here would
      # put the hung collector back on the caller's fiber, which is the
      # property this whole file exists to hold.
      def stop : Nil
        @stage.set(Stage::Stopped)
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
        stage = @stage.get
        return true if stage.idle?
        return false if stage.stopped?

        # `#add` returns the value before the add, so `target` is this
        # caller's own request even when another thread asks at once.
        target = @flush_requests.add(1_i64) + 1
        deadline = Time.instant + timeout

        while @flush_completions.get < target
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
      # flush somebody else asked for while I was waiting". `Atomic`
      # because `#flush` runs on the caller's thread and the completion is
      # written by the export fiber, which a launched exporter runs
      # elsewhere.
      @flush_requests = Atomic(Int64).new(0_i64)
      @flush_completions = Atomic(Int64).new(0_i64)

      private def run : Nil
        # A launched exporter resolves here, on its own context; see the
        # constructor.
        resolve_endpoint if @launch

        until @stage.get.stopped?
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
            @flush_completions.set(pending)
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
        requests = @flush_requests.get
        requests > @flush_completions.get ? requests : nil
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
      # **This used to be the only place `on_transition` fired from on
      # the ordinary path, with each fire hand-gated on the `Bool` the
      # record returned** -- and the comment here warned that writing
      # `report_transition` unconditionally under any branch below would
      # be the defect ADR-0044 §7 exists to prevent, because a collector
      # that is down stays down and this method runs once per attempt.
      #
      # The edge is now `Health#transition`'s, so the gate is structural
      # and there is nothing here to get wrong. The warning survives as
      # history because the thing it warns about is still true; what
      # changed is that no call site can commit it. The `Bool` returns
      # are kept -- the specs read them, and they say something the
      # caller may want -- but nothing in this file branches on one any
      # more.
      private def record(outcome : Transport::Outcome, encoded : EncodedBatch) : Nil
        dropped = @queue.take_dropped

        if outcome.accepted?
          @health.record_success(encoded.count, dropped)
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
          @health.record_partial_success(encoded.count.to_i64 - rejected, rejected, outcome.detail, dropped)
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
        #
        # `lost:` is `encoded.count` and is only ever passed here. These
        # items left the queue, were encoded and were POSTed, and the
        # POST failed after `Transport` exhausted its own retries --
        # `Queue#drain` took them and nothing puts them back, so this is
        # the one and only moment they can be counted. `encoded.count`
        # rather than `items.size`: the encoder may have skipped some,
        # and those are already in `#dropped` by way of
        # `encoded.skipped` a few lines up in `#export_batch`. Counting
        # them here too would report one span lost twice.
        @health.record_failure(outcome.kind, outcome.detail, outcome.status, lost: encoded.count)

        congested?(outcome) ? advance_backoff : clear_backoff
      end

      # A failure of this shard's own, recorded on the same terms as any
      # other. Extracted because there are three sites, and when the
      # reporting was done by hand the third copy was the one that
      # forgot the edge. It is one line now for the same reason that
      # risk is gone.
      #
      # The class name and nothing else, on `DEFAULT_REDACTOR`'s terms:
      # ADR-0044 §3 has no exemption for the exporter's own exceptions,
      # and this detail reaches a stderr line as well as a panel row.
      private def record_internal(exception : Exception) : Nil
        @health.record_failure(FailureKind::Internal, exception.class.name)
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
