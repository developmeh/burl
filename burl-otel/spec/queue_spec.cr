require "./spec_helper"

# **Every drop example below overflows the queue.** Asserting "nothing
# was dropped" on a queue that never filled measures nothing at all, so
# each of these pushes past capacity and then says what survived and how
# many were lost. The two halves matter separately: a count on its own
# is satisfied by dropping the newest.
describe "Burl::OTel::Queue" do
  it "refuses a capacity or batch size that cannot hold anything" do
    expect_raises(ArgumentError, /capacity/) do
      Burl::OTel::Queue(Int32).new(capacity: 0)
    end

    expect_raises(ArgumentError, /batch_size/) do
      Burl::OTel::Queue(Int32).new(batch_size: 0)
    end
  end

  describe "when it overflows" do
    it "drops the oldest and keeps the newest" do
      queue = Burl::OTel::Queue(Int32).new(capacity: 3, batch_size: 100)
      5.times { |i| queue.push(i) }

      queue.size.should eq(3)
      queue.dropped.should eq(2)
      queue.drain(100).should eq([2, 3, 4])
    end

    it "reports the drop on the push that caused it" do
      queue = Burl::OTel::Queue(Int32).new(capacity: 2, batch_size: 100)

      queue.push(1).should be_true
      queue.push(2).should be_true
      queue.push(3).should be_false
      queue.dropped.should eq(1)
    end

    it "never exceeds its capacity however hard it is pushed" do
      queue = Burl::OTel::Queue(Int32).new(capacity: 8, batch_size: 1000)
      1000.times { |i| queue.push(i) }

      queue.size.should eq(8)
      queue.dropped.should eq(992)
      queue.drain(1000).should eq((992..999).to_a)
    end
  end

  describe "#take_dropped" do
    it "reads the count and resets it, because it rides one export only" do
      queue = Burl::OTel::Queue(Int32).new(capacity: 1, batch_size: 100)
      4.times { |i| queue.push(i) }

      queue.take_dropped.should eq(3)
      queue.dropped.should eq(0)
      queue.take_dropped.should eq(0)
    end
  end

  describe "#batch_ready?" do
    it "is false on an empty queue however long it has been empty" do
      queue = Burl::OTel::Queue(Int32).new(batch_span: 1.second)

      queue.batch_ready?(Time.instant + 1.hour).should be_false
    end

    it "is true at the item count, before the span has elapsed" do
      queue = Burl::OTel::Queue(Int32).new(capacity: 100, batch_size: 4, batch_span: 1.hour)
      3.times { |i| queue.push(i) }
      queue.batch_ready?.should be_false

      queue.push(3)
      queue.batch_ready?.should be_true
    end

    it "is true at the span, before the item count is reached" do
      # `now` is injected rather than slept for: an example that slept
      # five seconds is an example nobody runs.
      opened = Time.instant
      queue = Burl::OTel::Queue(Int32).new(capacity: 100, batch_size: 512, batch_span: 5.seconds)
      queue.push(1, now: opened)

      queue.batch_ready?(opened + 4999.milliseconds).should be_false
      queue.batch_ready?(opened + 5.seconds).should be_true
    end

    it "measures the span from the push that opened the batch, not the last one" do
      # Otherwise a steady trickle of spans would postpone the export of
      # the ones behind them for ever.
      opened = Time.instant
      queue = Burl::OTel::Queue(Int32).new(capacity: 100, batch_size: 512, batch_span: 5.seconds)
      queue.push(1, now: opened)
      queue.push(2, now: opened + 4.seconds)

      queue.batch_ready?(opened + 5.seconds).should be_true
    end

    it "measures the span from the last drain, not from the queue's birth" do
      opened = Time.instant
      queue = Burl::OTel::Queue(Int32).new(capacity: 100, batch_size: 512, batch_span: 5.seconds)
      queue.push(1, now: opened)
      queue.push(2, now: opened)

      queue.drain(1, now: opened + 5.seconds)

      # One item is still in there, and its wait restarts with the
      # export rather than continuing from when it arrived.
      queue.size.should eq(1)
      queue.batch_ready?(opened + 9.seconds).should be_false
      queue.batch_ready?(opened + 10.seconds).should be_true
    end
  end

  describe "#drain" do
    it "returns items in FIFO order and leaves the queue usable" do
      queue = Burl::OTel::Queue(Int32).new(capacity: 100, batch_size: 2)
      4.times { |i| queue.push(i) }

      queue.drain.should eq([0, 1])
      queue.size.should eq(2)

      queue.push(9)
      queue.drain.should eq([2, 3])
      queue.drain.should eq([9])
      queue.empty?.should be_true
    end

    it "returns an empty batch rather than raising on an empty queue" do
      Burl::OTel::Queue(Int32).new.drain.should be_empty
    end
  end

  it "holds whatever it is given, because a metrics exporter reuses it verbatim" do
    # ADR-0044 §8's seam, asserted rather than asserted-in-a-comment: if
    # this class ever grows a reference to `Span`, this example is what
    # stops compiling.
    queue = Burl::OTel::Queue(String).new(capacity: 2, batch_size: 2)
    queue.push("a")
    queue.push("b")

    queue.drain.should eq(["a", "b"])
  end

  # #569 S2: burl-ui's producer (the frame, default context) and consumer
  # (the export fiber, `burl-network` context) are on two OS threads.
  # This puts them there. The pusher is this example's own fiber, and the
  # drainer is in a `Concurrent` context of its own, which has its own
  # thread.
  #
  # It is a conservation check: every item pushed is either drained or
  # counted as dropped, the drained ones come out in order with none
  # twice, and the last one pushed survives, because the queue drops the
  # oldest. An unguarded `Deque` shifted and pushed from two threads
  # breaks at least one of those, or crashes. A crash in the drainer is
  # sent back as the failure, and the `select` timeout keeps a wedged
  # drainer from hanging the suite.
  describe "with its producer and consumer on two threads (#569 S2)" do
    it "loses nothing it did not count, and duplicates nothing" do
      total = 300_000
      queue = Burl::OTel::Queue(Int32).new(capacity: 64, batch_size: 7)
      finished = Atomic(Bool).new(false)
      done = Channel(Exception?).new(1)
      received = [] of Int32
      dropped = 0_i64
      drainer_thread : Thread? = nil

      Fiber::ExecutionContext::Concurrent.new("queue-spec-drainer").spawn do
        drainer_thread = Thread.current
        loop do
          # Read before the drain, so the last pass sees every push.
          last_pass = finished.get
          received.concat(queue.drain)
          dropped += queue.take_dropped
          break if last_pass && queue.empty?
        end
        done.send(nil)
      rescue exception
        done.send(exception)
      end

      total.times { |item| queue.push(item) }
      finished.set(true)

      select
      when failure = done.receive
        raise failure if failure
      when timeout(60.seconds)
        fail "the drainer did not finish within 60 s"
      end

      # That the two sides really were on two threads. Without this, a
      # drainer that ran in this thread would pass everything below.
      drainer_thread.should_not be_nil
      drainer_thread.should_not be(Thread.current)

      (received.size.to_i64 + dropped).should eq(total)
      received.each_cons_pair { |earlier, later| later.should be > earlier }
      received.last.should eq(total - 1)
    end
  end
end
