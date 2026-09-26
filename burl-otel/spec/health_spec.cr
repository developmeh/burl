require "./spec_helper"

describe Burl::OTel::Health do
  it "starts unused, which is not the same as working" do
    # A burl started with tracing on that has had nothing to send is not
    # broken and is not proven either. ADR-0044 §7 -- a rendering that
    # said "working" here would be the false reassurance the section
    # exists to forbid.
    health = Burl::OTel::Health.new

    health.state.should eq(Burl::OTel::State::Unused)
    health.ever_succeeded?.should be_false
    health.ever_failed?.should be_false
    health.last_failure_kind.should eq(Burl::OTel::FailureKind::None)
  end

  describe "transitions" do
    # Each `#record_*` returns whether it changed the state, because
    # §7's stderr line fires on a working/failing *transition* and its
    # footer line on the *first* failure. Both are edges, and the record
    # cannot be asked about an edge after the fact.
    it "reports the first success as a change and the second as not" do
      health = Burl::OTel::Health.new

      health.record_success(10).should be_true
      health.record_success(10).should be_false
      health.state.should eq(Burl::OTel::State::Working)
    end

    it "reports a failure after a success as a change" do
      health = Burl::OTel::Health.new
      health.record_success(1)

      health.record_failure(Burl::OTel::FailureKind::Timeout, "10s").should be_true
      health.record_failure(Burl::OTel::FailureKind::Timeout, "10s").should be_false
      health.state.should eq(Burl::OTel::State::Failing)
    end

    it "reports a recovery as a change" do
      health = Burl::OTel::Health.new
      health.record_failure(Burl::OTel::FailureKind::ConnectionFailed)

      health.record_success(3).should be_true
      health.state.should eq(Burl::OTel::State::Working)
    end
  end

  it "keeps the last failure after a recovery, because the panel shows history" do
    health = Burl::OTel::Health.new
    health.record_failure(Burl::OTel::FailureKind::TlsVerifyFailed, "self-signed")
    health.record_success(5)

    health.state.should eq(Burl::OTel::State::Working)
    health.last_failure_kind.should eq(Burl::OTel::FailureKind::TlsVerifyFailed)
    health.last_failure_detail.should eq("self-signed")
    health.ever_failed?.should be_true
  end

  describe "partial success" do
    it "is its own state, distinct from failing" do
      # ADR-0044 §6: it arrives as HTTP 200 and MUST NOT be retried.
      # Anything that read this as a failure would produce a retry storm
      # against a collector that is working.
      health = Burl::OTel::Health.new
      health.record_partial_success(sent: 8, rejected: 2, detail: "2 spans rejected")

      # `should eq(Rejecting)` already excludes `Failing`; a second
      # assertion spelling that out could not fail on its own.
      health.state.should eq(Burl::OTel::State::Rejecting)
      health.sent.should eq(8)
      health.rejected.should eq(2)
      health.ever_succeeded?.should be_true
      health.last_failure_kind.should eq(Burl::OTel::FailureKind::PartialSuccess)
    end
  end

  describe "counters" do
    it "accumulates what was sent across exports" do
      health = Burl::OTel::Health.new
      health.record_success(10)
      health.record_success(7)

      health.sent.should eq(17)
    end

    it "takes the queue's drop count as a ride-along on a success" do
      health = Burl::OTel::Health.new
      health.record_success(10, dropped: 4)

      health.dropped.should eq(4)
    end

    it "accepts drops with no export, because an outage never produces one" do
      # The ride-along alone would report `dropped == 0` for the whole
      # of a fortnight-long outage, and "it stopped working and lost
      # nothing" is the reading §7 exists to prevent.
      health = Burl::OTel::Health.new
      health.record_failure(Burl::OTel::FailureKind::ConnectionFailed)
      health.record_dropped(2048)

      health.dropped.should eq(2048)
      health.state.should eq(Burl::OTel::State::Failing)
    end
  end

  it "clamps a detail string so a panel row stays a row" do
    health = Burl::OTel::Health.new
    health.record_failure(Burl::OTel::FailureKind::HttpError, "x" * 500)

    health.last_failure_detail.size.should eq(Burl::OTel::Health::DETAIL_LIMIT)
  end

  # The sink used to hang off `Exporter`, which is one of two writers to
  # this record; `Tracer#guard` is the other and could not reach it. The
  # seam example that proves the fix is in `exporter_spec.cr`; these are
  # the unit properties it rests on.
  describe "#on_transition" do
    it "fires once per change, with this record, after the state is set" do
      seen = [] of Burl::OTel::State
      health = Burl::OTel::Health.new
      health.on_transition = ->(reported : Burl::OTel::Health) do
        # The record is handed over, not a copy of three of its fields,
        # and `#state` already reads as the state being reported.
        reported.should be(health)
        seen << reported.state
        nil
      end

      health.record_success(1)
      health.record_failure(Burl::OTel::FailureKind::Timeout, "10s")
      health.record_success(1)

      seen.should eq [
        Burl::OTel::State::Working,
        Burl::OTel::State::Failing,
        Burl::OTel::State::Working,
      ]
    end

    # **The example that makes the one above mean something.** ADR-0044
    # §7's hook is an EDGE: a collector that is down stays down, and a
    # sink called per failed export is a log rather than a signal. That
    # used to be enforced by five call sites each writing
    # `report_transition if`; `#transition` enforces it now, and this is
    # the assertion that goes red if the `changed &&` is dropped --
    # which the example above would not.
    it "does not fire when a record changes nothing" do
      calls = 0
      health = Burl::OTel::Health.new(->(_reported : Burl::OTel::Health) { calls += 1; nil })

      health.record_success(1)
      calls.should eq 1

      10.times { health.record_success(1) }
      calls.should eq 1

      health.record_failure(Burl::OTel::FailureKind::Timeout, "10s")
      calls.should eq 2

      10.times { health.record_failure(Burl::OTel::FailureKind::Timeout, "10s") }
      calls.should eq 2
    end

    # A reporter's failure must not become a fact about the thing it
    # reports. On the export path letting it out would kill the export
    # fiber; on `Tracer#guard`'s path it would escape into somebody's
    # traced block and replace their exception with the telemetry's.
    it "swallows a sink that raises, and still records correctly" do
      health = Burl::OTel::Health.new(->(_reported : Burl::OTel::Health) : Nil { raise "the sink is broken" })

      health.record_success(7).should be_true
      health.state.should eq(Burl::OTel::State::Working)
      health.sent.should eq 7
    end

    it "is silent with no sink, which is every Health nobody wired one to" do
      health = Burl::OTel::Health.new

      health.on_transition.should be_nil
      health.record_success(1).should be_true
      health.state.should eq(Burl::OTel::State::Working)
    end
  end

  # #569 S2: burl-ui's two writers, the export fiber and `Tracer#guard`
  # on the frame, are on two OS threads. `@sent += n` from both without
  # the lock loses increments.
  describe "with two writers on two threads (#569 S2)" do
    it "counts every record from both" do
      per_writer = 100_000
      health = Burl::OTel::Health.new
      done = Channel(Exception?).new(1)
      writer_thread : Thread? = nil

      Fiber::ExecutionContext::Concurrent.new("health-spec-writer").spawn do
        writer_thread = Thread.current
        per_writer.times { health.record_success(1, dropped: 1) }
        done.send(nil)
      rescue exception
        done.send(exception)
      end

      per_writer.times { health.record_success(1, dropped: 1) }

      select
      when failure = done.receive
        raise failure if failure
      when timeout(60.seconds)
        fail "the second writer did not finish within 60 s"
      end

      # That the two writers really were on two threads.
      writer_thread.should_not be_nil
      writer_thread.should_not be(Thread.current)

      health.sent.should eq(2 * per_writer)
      health.dropped.should eq(2 * per_writer)
    end

    # The sink runs after the lock is released. A sink run under it
    # would lock the non-reentrant `Mutex` a second time, which raises,
    # and `#report`'s rescue would swallow that. So the symptom of
    # getting this wrong is a sink that silently did nothing, and this
    # example reads what the sink did.
    it "lets a sink record into the record it was handed" do
      health = Burl::OTel::Health.new
      health.on_transition = ->(record : Burl::OTel::Health) do
        record.record_dropped(1)
        nil
      end

      health.record_success(1).should be_true
      health.dropped.should eq(1)
    end

    # The panel's reader on the frame thread, against the export fiber
    # recording on another. The writer alternates an HTTP failure (kind,
    # detail and status all set) with a refused connection (status nil),
    # so any snapshot pairing one record's kind with the other's detail
    # or status was read mid-record.
    it "hands a reader every field from one record" do
      records = 200_000
      health = Burl::OTel::Health.new
      done = Channel(Exception?).new(1)
      finished = Atomic(Bool).new(false)
      writer_thread : Thread? = nil

      Fiber::ExecutionContext::Concurrent.new("health-spec-snapshot").spawn do
        writer_thread = Thread.current
        records.times do |i|
          if i.even?
            health.record_failure(Burl::OTel::FailureKind::HttpError, "http", status: 502)
          else
            health.record_failure(Burl::OTel::FailureKind::ConnectionFailed, "refused")
          end
        end
        finished.set(true)
        done.send(nil)
      rescue exception
        finished.set(true)
        done.send(exception)
      end

      reads = 0
      mixed = 0
      until finished.get
        s = health.snapshot
        reads += 1
        next if s.last_failure_kind == Burl::OTel::FailureKind::None
        http = s.last_failure_kind.http_error?
        whole = if http
                  s.last_failure_detail == "http" && s.last_failure_status == 502
                else
                  s.last_failure_detail == "refused" && s.last_failure_status.nil?
                end
        mixed += 1 unless whole
      end

      select
      when failure = done.receive
        raise failure if failure
      when timeout(60.seconds)
        fail "the writer did not finish within 60 s"
      end

      writer_thread.should_not be_nil
      writer_thread.should_not be(Thread.current)
      # That the reader really overlapped the writer.
      reads.should be > 1000
      mixed.should eq(0)
    end
  end
end
