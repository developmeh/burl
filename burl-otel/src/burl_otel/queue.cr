# The bounded dropping queue and the batch policy.
#
# **SIGNAL-AGNOSTIC** (ADR-0044 §8), and generic over what it holds for
# exactly that reason: a metrics exporter batches metric points through
# this class verbatim. The test is the *code*, not the prose: the
# reasoning below argues from burl's real traffic, which is spans today,
# but if a declaration, a signature or a call in this file ever names
# `Span`, that is the seam closing.
module Burl
  module OTel
    # A fixed-size FIFO that drops its oldest item rather than growing or
    # blocking, plus the two rules that decide when a batch is ready.
    #
    # ## Why dropping, and why the oldest
    #
    # ADR-0044's third property. The #563 specimen held one file open for
    # eleven days, so "the collector is unreachable for a fortnight" is
    # burl's ordinary case rather than its pathological one, and an
    # unbounded queue behind a dead collector is a leak measured in
    # weeks. Blocking is worse still: `burl-ui`'s frame loop is the
    # producer, so a full queue that blocked the sender would freeze the
    # editor -- which is the defect that disqualified
    # `jgaskins/opentelemetry` in ADR-0044 §5.
    #
    # **Oldest out** because the newest span is the one nearest whatever
    # the person is looking at. Dropping the newest would mean that the
    # moment burl got busy enough to matter, the only spans kept would
    # be the ones from before it did.
    #
    # ## One Mutex, because the two sides can run on different threads
    #
    # This used to say "there is no Mutex here, and that is deliberate".
    # It also named the day that would stop being true: "if the export
    # fiber ever ran in a context of its own ... (#569's network context
    # would be the first)". #569 S2 is that day. In burl-ui the producer
    # is the frame, on the main thread in the default context. The
    # consumer is the export fiber in the `burl-network` context, on
    # another OS thread (`Exporter`'s `launch:`). The two now run Crystal
    # code at the same instant, and an unguarded `Deque` between them is
    # a data race.
    #
    # The old comment's list of four was right, and those four are what
    # is locked. `#push`, `#drain` and `#take_dropped` each
    # read-modify-write `@items`, `@dropped` or `@batch_opened_at`.
    # `#batch_ready?` reads `@items.size` to decide something the caller
    # then acts on. The three plain readers (`#size`, `#empty?`, `#full?`)
    # take the lock too. A `Deque`'s size read in the middle of a `#shift`
    # on another thread is not a number to branch on, and
    # `Exporter#drain_all` branches on it. `#dropped` stays a bare getter,
    # because the specs are its only readers.
    #
    # **What the lock costs the frame:** an uncontended lock per span, and
    # at worst a wait for one `#drain` of `batch_size` shifts. No I/O is
    # ever done under the lock. burl-mcp and burl-backend keep their
    # export fiber in the default context, so for them the lock is never
    # contended.
    #
    # **It also carries the handoff of each span.** A span is written by
    # the fiber that made it and read by the encoder after `#drain`. The
    # lock that `#push` releases and `#drain` takes is what orders those
    # writes before those reads (see `Span`'s note).
    #
    # The lock is never held across a call out of this class. `Mutex` is
    # not reentrant, which is why `#push` calls `#full_unlocked?` and not
    # `#full?`.
    class Queue(T)
      # 2048 items is roughly a minute of a busy burl at the seams
      # ADR-0044 §1 names, and a few hundred kilobytes at rest. It is
      # sized to survive a collector restart, not an outage -- an outage
      # is what `#dropped` is for.
      DEFAULT_CAPACITY = 2048

      # The OTel SDK's own default for `maxExportBatchSize` is 512, and
      # matching it means a collector operator's intuition about burl's
      # traffic shape is right without reading this file.
      DEFAULT_BATCH_SIZE = 512

      # `scheduledDelayMillis` in the SDK, 5 seconds there too. This is
      # the longest a single span waits before a person can see it.
      DEFAULT_BATCH_SPAN = 5.seconds

      getter capacity : Int32
      getter batch_size : Int32
      getter batch_span : Time::Span

      # Items lost to a full queue since the last `#take_dropped`. It is
      # readable and resettable because it rides the next *successful*
      # export (ADR-0044 §3): a drop count that were cleared on a failed
      # export would be a silent loss, and one that were never cleared
      # would report a fortnight-old outage for ever.
      getter dropped : Int64 = 0_i64

      def initialize(
        @capacity : Int32 = DEFAULT_CAPACITY,
        @batch_size : Int32 = DEFAULT_BATCH_SIZE,
        @batch_span : Time::Span = DEFAULT_BATCH_SPAN,
      )
        raise ArgumentError.new("capacity must be positive, got #{@capacity}") if @capacity < 1
        raise ArgumentError.new("batch_size must be positive, got #{@batch_size}") if @batch_size < 1

        # Deliberately not pre-sized to `@capacity`. Tracing is off by
        # default, so the common case is a queue that never holds an
        # item, and reserving 2048 slots at construction would be a cost
        # paid by every burl for a feature most of them do not run.
        @items = Deque(T).new

        # Monotonic, never wall-clock: the whole point of this anchor is
        # a duration, and this machine suspends. See `Span`'s timing
        # note for the same reasoning at nanosecond scale.
        @batch_opened_at = Time.instant

        @lock = Mutex.new
      end

      def size : Int32
        @lock.synchronize { @items.size }
      end

      def empty? : Bool
        @lock.synchronize { @items.empty? }
      end

      def full? : Bool
        @lock.synchronize { full_unlocked? }
      end

      # Never blocks and never grows. Returns whether the item was added
      # without costing an older one -- `false` says a drop happened on
      # this call, which is the only moment a caller could react to one.
      def push(item : T, now : Time::Instant = Time.instant) : Bool
        @lock.synchronize { push_unlocked(item, now) }
      end

      # The lock is held by the caller, `#push`.
      private def push_unlocked(item : T, now : Time::Instant) : Bool
        dropped_here = false

        if full_unlocked?
          @items.shift
          @dropped += 1
          dropped_here = true
        end

        # The anchor is set by the push that makes the queue non-empty,
        # so a non-empty queue always has a meaningful one and the field
        # never has to be nilable. A drop does not reset it: the batch
        # has genuinely been waiting since it opened, and an item
        # arriving must not be able to postpone the export of the ones
        # behind it for ever.
        @batch_opened_at = now if @items.empty?

        @items << item
        !dropped_here
      end

      # The dropped count, zeroed. Called when an export succeeds, so
      # the number that rides it is exactly the loss since the last one
      # that got through.
      def take_dropped : Int64
        @lock.synchronize do
          count = @dropped
          @dropped = 0_i64
          count
        end
      end

      # N items, or a span's worth of waiting, whichever comes first.
      #
      # `now` is a parameter so a spec can cross the time boundary
      # without sleeping for five seconds. A spec that slept would be a
      # spec nobody runs.
      def batch_ready?(now : Time::Instant = Time.instant) : Bool
        @lock.synchronize do
          next false if @items.empty?
          next true if @items.size >= @batch_size

          now - @batch_opened_at >= @batch_span
        end
      end

      # Up to `limit` items in FIFO order, leaving the queue usable.
      #
      # The wait anchor restarts here even on a partial drain. A
      # remainder that still exceeds `batch_size` is ready again
      # immediately by the first rule, so the only items this can delay
      # are a sub-batch remainder -- which is precisely the population
      # the time rule exists to bound, and bounding it from the last
      # export rather than from the last arrival is what a scheduled
      # delay means.
      def drain(limit : Int32 = @batch_size, now : Time::Instant = Time.instant) : Array(T)
        @lock.synchronize do
          count = Math.min(limit, @items.size)
          batch = Array(T).new(count)
          count.times { batch << @items.shift }
          @batch_opened_at = now
          batch
        end
      end

      private def full_unlocked? : Bool
        @items.size >= @capacity
      end
    end
  end
end
