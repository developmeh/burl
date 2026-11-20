require "./spec_helper"

# A sink that keeps what it was handed, which is the only way to see
# what a `#span` block produced.
private class Collector
  getter spans = [] of Burl::OTel::Span

  def sink : Burl::OTel::Sink
    ->(span : Burl::OTel::Span) { @spans << span; nil }
  end

  def last : Burl::OTel::Span
    @spans.last
  end
end

private class Boom < Exception
end

private class RedactorBoom < Exception
end

describe Burl::OTel::Tracer do
  describe "#span" do
    it "hands a finished span to the sink" do
      collector = Collector.new
      tracer = Burl::OTel::Tracer.new(collector.sink)

      tracer.span("burl.db.save") { }

      collector.spans.size.should eq(1)
      collector.last.name.should eq("burl.db.save")
      collector.last.ended?.should be_true
      collector.last.status_code.should eq(Burl::OTel::StatusCode::Unset)
    end

    it "returns whatever the block returned" do
      tracer = Burl::OTel::Tracer.new(Collector.new.sink)

      tracer.span("burl.db.save") { 42 }.should eq(42)
    end

    it "carries the attributes it was given and the ones written inside" do
      collector = Collector.new
      tracer = Burl::OTel::Tracer.new(collector.sink)
      given = Burl::OTel::Attributes.new
      given["burl.db.page_count"] = 512

      tracer.span("burl.db.save", given) do |span|
        span.attributes["burl.db.freelist_count"] = 3
      end

      collector.last.attributes["burl.db.page_count"].should eq(512)
      collector.last.attributes["burl.db.freelist_count"].should eq(3)
    end

    it "makes a child of a parent span" do
      collector = Collector.new
      tracer = Burl::OTel::Tracer.new(collector.sink)

      tracer.span("burl.mcp.request") do |request|
        tracer.span("burl.mcp.tool", parent: request) { }
      end

      tool, request = collector.spans
      tool.trace_id.should eq(request.trace_id)
      tool.parent_span_id.should eq(request.span_id)
    end

    it "does not inherit the no-op span's invalid context" do
      # A live tracer nested inside a block a disabled one yielded is an
      # ordinary thing for two binaries sharing a call path to do, and
      # inheriting all-zero ids from it would mint a trace nothing can
      # look up.
      collector = Collector.new
      tracer = Burl::OTel::Tracer.new(collector.sink)

      tracer.span("burl.db.save", parent: Burl::OTel::Span.noop) { }

      collector.last.trace_id.should_not eq(Bytes.new(16))
      collector.last.parent_span_id.should be_nil
    end

    it "begins at `started` when given one, on the wall clock as well" do
      collector = Collector.new
      tracer = Burl::OTel::Tracer.new(collector.sink)
      before = Time.utc

      started = Time.instant - 300.milliseconds
      tracer.span("burl.ui.slow_frame", started: started) { }
      since = Time.instant - started

      span = collector.last
      span.duration_nanos.not_nil!.should be >= 300_000_000
      # No longer than this spec measured from the same `started` on the
      # same clock, after the span ended: a wrong clock lands outside it,
      # and a slow box moves both together. Not a fixed ceiling (plan 281
      # LOADBOUNDS-3; under 60 s after LOADBOUNDS-2, 1 s before).
      span.duration_nanos.not_nil!.should be <= since.total_nanoseconds.to_i64
      # Its wall start is about 300 ms before the call, not at it.
      (before.to_unix_ns - span.start_unix_nano).should be >= 290_000_000
    end
  end

  describe "when the block raises" do
    it "re-raises the caller's own exception object, unchanged" do
      # Not merely an exception of the same class: the same object, so
      # the same message and the same callstack. A tracer that rewrapped
      # or swallowed this would be found by somebody debugging the wrong
      # exception.
      collector = Collector.new
      tracer = Burl::OTel::Tracer.new(collector.sink)
      original = Boom.new("the original")

      raised = nil.as(Exception?)
      begin
        tracer.span("burl.db.save") { raise original }
      rescue exception
        raised = exception
      end

      raised.should be(original)
      raised.not_nil!.message.should eq("the original")
    end

    it "marks the span an error and still exports it" do
      collector = Collector.new
      tracer = Burl::OTel::Tracer.new(collector.sink)

      expect_raises(Boom) { tracer.span("burl.db.save") { raise Boom.new("x") } }

      collector.spans.size.should eq(1)
      collector.last.status_code.should eq(Burl::OTel::StatusCode::Error)
      collector.last.status_description.should eq("Boom")
      collector.last.ended?.should be_true
    end

    it "records an exception event through the redactor" do
      collector = Collector.new
      tracer = Burl::OTel::Tracer.new(collector.sink)

      expect_raises(Boom) { tracer.span("burl.db.save") { raise Boom.new("x") } }

      event = collector.last.events.first
      event.name.should eq("exception")
      event.attributes["exception.type"].should eq("Boom")
    end
  end

  describe "the default redactor" do
    it "emits no exception.message at all" do
      # ADR-0044 §3, and the direction matters more than the width: a
      # SQLite or Crystal exception message can quote a bound value, so
      # if `redact.cr` is ever bypassed or misconfigured the failure
      # must be too little detail and never somebody's note text.
      attributes = Burl::OTel::Tracer::DEFAULT_REDACTOR.call(
        Boom.new("UNIQUE constraint failed: objects.hash -- 'Paul''s private note'")
      )

      attributes.has_key?("exception.message").should be_false
      attributes.keys.should eq(["exception.type", "burl.exception.message_withheld"])
      attributes["exception.type"].should eq("Boom")
      attributes["burl.exception.message_withheld"].should eq(true)
    end

    it "emits no stacktrace either, since a Crystal backtrace carries paths" do
      attributes = Burl::OTel::Tracer::DEFAULT_REDACTOR.call(Boom.new("x"))

      attributes.has_key?("exception.stacktrace").should be_false
    end

    it "does not leak the message through any value it does emit" do
      # A positive control for the two absence assertions above: the
      # message is a string nothing else in the attribute list could
      # contain by accident, so this fails if a future redactor puts it
      # under some other key.
      secret = "a-value-only-this-example-uses"
      attributes = Burl::OTel::Tracer::DEFAULT_REDACTOR.call(Boom.new(secret))

      attributes.each { |_key, value| value.to_s.should_not contain(secret) }
    end
  end

  describe "a supplied redactor" do
    it "replaces the default, which is what redact.cr does" do
      collector = Collector.new
      redactor = ->(exception : Exception) {
        attributes = Burl::OTel::Attributes.new
        attributes["exception.type"] = exception.class.name
        attributes["exception.message"] = exception.message || ""
        attributes
      }
      tracer = Burl::OTel::Tracer.new(collector.sink, redactor)

      expect_raises(Boom) { tracer.span("burl.db.save") { raise Boom.new("allowed") } }

      collector.last.events.first.attributes["exception.message"].should eq("allowed")
    end

    it "cannot replace the caller's exception by raising itself" do
      collector = Collector.new
      health = Burl::OTel::Health.new
      exploding = ->(_exception : Exception) { raise RedactorBoom.new("redactor") }
      tracer = Burl::OTel::Tracer.new(collector.sink, exploding, health)
      original = Boom.new("the original")

      raised = nil.as(Exception?)
      begin
        tracer.span("burl.db.save") { raise original }
      rescue exception
        raised = exception
      end

      raised.should be(original)
      health.last_failure_kind.should eq(Burl::OTel::FailureKind::Internal)
      health.last_failure_detail.should eq("RedactorBoom")
    end
  end

  describe "a sink that raises" do
    it "does not escape a successful span" do
      health = Burl::OTel::Health.new
      tracer = Burl::OTel::Tracer.new(->(_span : Burl::OTel::Span) { raise Boom.new("sink") }, health: health)

      tracer.span("burl.db.save") { 7 }.should eq(7)

      health.last_failure_kind.should eq(Burl::OTel::FailureKind::Internal)
      health.state.should eq(Burl::OTel::State::Failing)
    end

    it "does not replace the caller's exception on a failing span" do
      tracer = Burl::OTel::Tracer.new(->(_span : Burl::OTel::Span) { raise Boom.new("sink") })
      original = RedactorBoom.new("the original")

      raised = nil.as(Exception?)
      begin
        tracer.span("burl.db.save") { raise original }
      rescue exception
        raised = exception
      end

      raised.should be(original)
    end
  end

  describe ".disabled" do
    it "is one instance" do
      Burl::OTel::Tracer.disabled.should be(Burl::OTel::Tracer.disabled)
    end

    it "yields the no-op span and returns the block's value" do
      Burl::OTel::Tracer.disabled.span("burl.db.save") { |span| span.noop? }.should be_true
      Burl::OTel::Tracer.disabled.span("burl.db.save") { 42 }.should eq(42)
    end

    it "keeps nothing a call site writes inside the block" do
      # This is the property that makes "no `if tracing_enabled?` at the
      # call sites" survivable: an instrumented call site runs its
      # attribute writes whether or not tracing is on, and none of them
      # may be kept.
      Burl::OTel::Tracer.disabled.span("burl.db.save") do |span|
        span.attributes["burl.db.page_count"] = 512
        span.add_event("checkpoint")
        span.set_status(Burl::OTel::StatusCode::Error, "no")
      end

      Burl::OTel::Span.noop.attributes.size.should eq(0)
      Burl::OTel::Span.noop.events.size.should eq(0)
      Burl::OTel::Span.noop.status_code.should eq(Burl::OTel::StatusCode::Unset)
    end

    it "lets an exception straight through" do
      original = Boom.new("the original")

      raised = nil.as(Exception?)
      begin
        Burl::OTel::Tracer.disabled.span("burl.db.save") { raise original }
      rescue exception
        raised = exception
      end

      raised.should be(original)
    end

    it "is a Tracer, so a call site cannot tell which one it has" do
      # The type is what makes the disabled path invisible at the call
      # site, and a call site that had to name `DisabledTracer` would be
      # a call site with a branch in it.
      tracer = Burl::OTel::Tracer.disabled.as(Burl::OTel::Tracer)

      tracer.span("burl.db.save") { |span| span.recording? }.should be_false
    end
  end
end
