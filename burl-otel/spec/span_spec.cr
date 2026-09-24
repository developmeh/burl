require "./spec_helper"

# A wall instant far from now, so that an implementation that read the
# wall clock a second time would land nowhere near the expected answer
# rather than within a tolerance of it.
private ANCHOR = Time.utc(2020, 1, 1, 0, 0, 0)

describe Burl::OTel::Span do
  describe "its ids" do
    it "mints a 16-byte trace id and an 8-byte span id" do
      span = Burl::OTel::Span.new("burl.db.save")

      span.trace_id.size.should eq(16)
      span.span_id.size.should eq(8)
      span.parent_span_id.should be_nil
    end

    it "mints a different trace id for every root span" do
      ids = Array.new(32) { Burl::OTel::Span.new("burl.db.save").trace_id.hexstring }

      ids.uniq.size.should eq(32)
    end

    it "takes its trace id from a parent and keeps its own span id" do
      parent = Burl::OTel::Span.new("burl.mcp.request")
      child = Burl::OTel::Span.new(
        "burl.mcp.tool",
        trace_id: parent.trace_id,
        parent_span_id: parent.span_id,
      )

      child.trace_id.should eq(parent.trace_id)
      child.parent_span_id.should eq(parent.span_id)
      child.span_id.should_not eq(parent.span_id)
    end
  end

  describe "its timing" do
    it "takes the start instant from the wall clock" do
      span = Burl::OTel::Span.new("burl.db.open", start_at: ANCHOR)

      span.start_unix_nano.should eq(ANCHOR.to_unix_ns.to_i64)
    end

    it "derives the end instant from monotonic elapsed, never a second wall read" do
      # The claim this file exists to make. Both clocks are handed in
      # separately, so the arithmetic is checkable rather than merely
      # plausible: an implementation that read `Time.utc` again at the
      # end would put `end_unix_nano` in 2026 rather than in 2020.
      started = Time.instant
      span = Burl::OTel::Span.new("burl.db.save", start_at: ANCHOR, start_monotonic: started)

      span.finish(now: started + 1500.milliseconds)

      span.end_unix_nano.should eq(ANCHOR.to_unix_ns.to_i64 + 1_500_000_000)
      span.duration_nanos.should eq(1_500_000_000)
    end

    it "keeps nanosecond precision rather than rounding to the millisecond" do
      started = Time.instant
      span = Burl::OTel::Span.new("burl.db.save", start_at: ANCHOR, start_monotonic: started)

      span.finish(now: started + Time::Span.new(seconds: 1, nanoseconds: 234_567_891))

      span.duration_nanos.should eq(1_234_567_891)
    end

    it "is open until it is finished" do
      span = Burl::OTel::Span.new("burl.db.save")

      span.ended?.should be_false
      span.end_unix_nano.should be_nil
      span.duration_nanos.should be_nil

      span.finish
      span.ended?.should be_true
    end

    it "ignores a second finish, so unwinding is not charged to the span" do
      started = Time.instant
      span = Burl::OTel::Span.new("burl.db.save", start_at: ANCHOR, start_monotonic: started)

      span.finish(now: started + 1.second)
      span.finish(now: started + 1.hour)

      span.duration_nanos.should eq(1_000_000_000)
    end
  end

  describe "its status" do
    it "starts unset" do
      Burl::OTel::Span.new("burl.db.save").status_code.should eq(Burl::OTel::StatusCode::Unset)
    end

    it "keeps a description only on Error, which is the trace API's rule" do
      span = Burl::OTel::Span.new("burl.db.save")

      span.set_status(Burl::OTel::StatusCode::Error, "Burl::CheckpointBusy")
      span.status_description.should eq("Burl::CheckpointBusy")

      span.set_status(Burl::OTel::StatusCode::Ok, "ignored")
      span.status_description.should eq("")
    end
  end

  describe "its events" do
    it "anchors an event on the span's own start, not on a fresh wall read" do
      started = Time.instant
      span = Burl::OTel::Span.new("burl.db.save", start_at: ANCHOR, start_monotonic: started)

      span.add_event("checkpoint", now: started + 250.milliseconds)

      event = span.events.first
      event.name.should eq("checkpoint")
      event.time_unix_nano.should eq(ANCHOR.to_unix_ns.to_i64 + 250_000_000)
    end

    it "keeps the attributes it was given" do
      span = Burl::OTel::Span.new("burl.db.save")
      attributes = Burl::OTel::Attributes.new
      attributes["exception.type"] = "Burl::CheckpointBusy"

      span.add_event("exception", attributes)

      span.events.first.attributes["exception.type"].should eq("Burl::CheckpointBusy")
    end
  end

  describe "the wire numbers" do
    it "matches OTLP's SpanKind and StatusCode values" do
      # ADR-0044 §6: enum values MUST be integers and these are the
      # specification's. An encoder reads `.value`, so this table is
      # what it emits.
      Burl::OTel::SpanKind::Internal.value.should eq(1)
      Burl::OTel::SpanKind::Server.value.should eq(2)
      Burl::OTel::SpanKind::Client.value.should eq(3)
      Burl::OTel::SpanKind::Producer.value.should eq(4)
      Burl::OTel::SpanKind::Consumer.value.should eq(5)

      Burl::OTel::StatusCode::Unset.value.should eq(0)
      Burl::OTel::StatusCode::Ok.value.should eq(1)
      Burl::OTel::StatusCode::Error.value.should eq(2)
    end
  end

  describe ".noop" do
    it "is one instance" do
      Burl::OTel::Span.noop.should be(Burl::OTel::Span.noop)
    end

    it "carries OTLP's invalid context, all zeros" do
      Burl::OTel::Span.noop.trace_id.should eq(Bytes.new(16))
      Burl::OTel::Span.noop.span_id.should eq(Bytes.new(8))
    end

    it "keeps nothing written to it, however much is written" do
      # The whole justification of the disabled path is that it does not
      # allocate, and a no-op span that accumulated events or
      # attributes would be a process-lifetime leak on exactly that
      # path.
      noop = Burl::OTel::Span.noop

      500.times do |i|
        noop.attributes["burl.iteration"] = i
        noop.add_event("tick")
        noop.set_status(Burl::OTel::StatusCode::Error, "no")
        noop.finish
      end

      noop.attributes.size.should eq(0)
      noop.events.size.should eq(0)
      noop.status_code.should eq(Burl::OTel::StatusCode::Unset)
      noop.ended?.should be_false
    end

    it "answers noop? and recording? the way a real span does not" do
      Burl::OTel::Span.noop.noop?.should be_true
      Burl::OTel::Span.noop.recording?.should be_false

      real = Burl::OTel::Span.new("burl.db.save")
      real.noop?.should be_false
      real.recording?.should be_true

      # `#recording?` is the trace API's predicate and goes false at the
      # end; `#noop?` is the other question and does not.
      real.finish
      real.recording?.should be_false
      real.noop?.should be_false
    end
  end
end
