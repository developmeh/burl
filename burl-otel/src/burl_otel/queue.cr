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
    # ## There is no Mutex here, and that is deliberate
    #
    # Both fibers run in burl's default execution context, which has one
    # scheduler (burl asserts it at startup, in `Burl::Runtime`; before
    # Crystal 1.21 the reason given here was "not built `-Dpreview_mt`").
    # So the producing fiber and the export fiber never run Crystal code
    # at the same instant, and a plain `Deque` between them is
    # safe with nothing around it. A `Mutex` added "to be safe" would
    # cost an atomic on every span for a race that cannot occur.
    #
    # **What would have to change if the export fiber ever ran in a
    # context of its own, or the default context gained a scheduler
    # (#569's network context would be the first):**
    # `#push`, `#drain` and `#take_dropped` each read-modify-write
    # `@items`, `@dropped` or `@batch_opened_at`, so all three would need
    # one lock between them -- and `#batch_ready?` would need to be
    # inside it too, since it reads `@items.size` to decide something the
    # caller then acts on. That is four methods and one `Mutex`; it is
    # written down here so the next reader does not have to rediscover
    # which four.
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
      end

      def size : Int32
        @items.size
      end

      def empty? : Bool
        @items.empty?
      end

      def full? : Bool
        @items.size >= @capacity
      end

      # Never blocks and never grows. Returns whether the item was added
      # without costing an older one -- `false` says a drop happened on
      # this call, which is the only moment a caller could react to one.
      def push(item : T, now : Time::Instant = Time.instant) : Bool
        dropped_here = false

        if full?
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
        count = @dropped
        @dropped = 0_i64
        count
      end

      # N items, or a span's worth of waiting, whichever comes first.
      #
      # `now` is a parameter so a spec can cross the time boundary
      # without sleeping for five seconds. A spec that slept would be a
      # spec nobody runs.
      def batch_ready?(now : Time::Instant = Time.instant) : Bool
        return false if @items.empty?
        return true if @items.size >= @batch_size

        now - @batch_opened_at >= @batch_span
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
        count = Math.min(limit, @items.size)
        batch = Array(T).new(count)
        count.times { batch << @items.shift }
        @batch_opened_at = now
        batch
      end
    end
  end
end
