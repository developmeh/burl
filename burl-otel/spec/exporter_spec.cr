require "./spec_helper"
require "http/server"
require "socket"

# The export runtime, hermetically.
#
# **Everything here talks to loopback and nothing here talks to a
# collector.** Both servers below are bound on `127.0.0.1:0`, so the
# suite runs inside nix's sandbox, where loopback is the only network
# there is -- and so that nobody's real collector is ever the thing a
# red spec is measuring.
#
# ## The suite is `Exporter(String)` and that is the seam assertion
#
# ADR-0044 §8 splits the shard along the signal boundary and
# `exporter.cr` is on the signal-agnostic side. A suite written in spans
# would compile against a runtime that had quietly grown a `Span` in its
# signature; one written in `String` cannot. The one traces example at
# the bottom goes through `TraceExporter`, which is where the word
# belongs.
#
# ## Why almost nothing here asserts a wall-clock duration
#
# This box runs several `nix flake check`s at once by design, so a
# millisecond threshold is a coin toss rather than a measurement. The
# assertions are **ordering and progress** -- the counter advanced, the
# call returned before the server had answered anything, the count went
# up exactly once. The two places a bound is unavoidable say in a
# comment which implementation they are sized to fail and by how much.
private def wait_until(timeout : Time::Span, & : -> Bool) : Bool
  deadline = Time.instant + timeout

  until yield
    return false if Time.instant >= deadline
    sleep 1.millisecond
  end

  true
end

# A `Transport` sleeper that does not sleep.
#
# Within-post retry timing is `transport_spec.cr`'s subject and not
# this file's; leaving it real would add tens of seconds to a suite
# measuring something else entirely.
private def no_sleep : Proc(Time::Span, Nil)
  ->(_delay : Time::Span) { }
end

# The resolver seam, so that not one example in this file performs a
# DNS lookup. `127.0.0.1` would resolve without one anyway; injecting
# it is what makes that a property of the spec rather than a property
# of the address somebody happened to type.
private def fixed_resolver(calls : Array(URI)? = nil) : Proc(URI, Socket::IPAddress)
  ->(uri : URI) do
    calls << uri if calls
    Socket::IPAddress.new("127.0.0.1", uri.port || 80)
  end
end

private def string_encoder(skipped : Int32 = 0) : Proc(Array(String), Burl::OTel::EncodedBatch)
  ->(items : Array(String)) do
    Burl::OTel::EncodedBatch.new(items.join(','), items.size, skipped)
  end
end

# Accepts the connection and never answers.
#
# A raw `TCPServer` rather than an `HTTP::Server` whose handler sleeps,
# because the handler shape still reads the request and can still be
# made to answer by a stray `ensure`; this one has no code path that
# writes a byte. The accepted sockets are held so the kernel does not
# reset them, which would turn "hung" into "refused" -- a different
# failure with a different `FailureKind`, and the example would still
# look green.
private class HungServer
  getter uri : URI
  getter accepted = 0

  def initialize
    @server = TCPServer.new("127.0.0.1", 0)
    address = @server.local_address
    @uri = URI.parse("http://127.0.0.1:#{address.port}/v1/traces")
    @held = [] of TCPSocket
    @accepted = 0

    spawn(name: "hung-server") do
      loop do
        socket = @server.accept?
        break unless socket
        @held << socket
        @accepted += 1
      end
    rescue
      # The close below is the ordinary way this fiber ends.
    end
  end

  def close : Nil
    @server.close
    @held.each do |socket|
      socket.close
    rescue
    end
  end
end

# A real transport that says who posted and how many posts have ended,
# so "never on the caller" and "returned while the POST was parked" are
# read off it rather than timed (plan 281 LOADBOUNDS-3).
private class ExporterSpecRecordingTransport < Burl::OTel::Transport
  getter callers = [] of Fiber
  getter finished = 0

  def post(body : String) : Outcome
    @callers << Fiber.current
    super
  ensure
    @finished += 1
  end
end

# Answers with a fixed status and body, and keeps what it was sent.
private class RecordingServer
  getter uri : URI
  getter bodies = [] of String

  def initialize(status : Int32 = 200, body : String = %({"partialSuccess":{}}))
    @bodies = [] of String
    bodies = @bodies

    @server = HTTP::Server.new do |context|
      bodies << (context.request.body.try(&.gets_to_end) || "")
      context.response.status_code = status
      context.response.print body
    end

    address = @server.bind_unused_port("127.0.0.1")
    @uri = URI.parse("http://127.0.0.1:#{address.port}/v1/traces")

    spawn(name: "recording-server") { @server.listen }
  end

  def requests : Int32
    @bodies.size
  end

  def close : Nil
    @server.close
  rescue
  end
end

# A collector whose answer can be changed under a running exporter, and
# which counts how many times it was asked (#563 S7).
#
# **The count is the instrument, not a convenience.** The no-flap
# example below asserts that *one* line is written while *many* exports
# are attempted, and a suite that did not measure the second number
# would pass identically against an exporter that attempted one export
# and against one that attempted forty -- which is the whole distinction
# between a transition reporter and a failure printer.
#
# `500` rather than `503` on purpose: ADR-0044 §6's retry list is
# 429/502/503/504, so a 500 is not retried inside a POST and is not
# congestion between batches either. That keeps `Exporter#congested?`
# out of the arrangement, so attempts happen once per tick and the
# population is the one the example says it is.
private class FlippingServer
  getter uri : URI
  property status : Int32

  def initialize(@status : Int32 = 500)
    @requests = 0
    @server = HTTP::Server.new do |context|
      @requests += 1
      context.response.status_code = @status
      context.response.print(@status == 200 ? %({"partialSuccess":{}}) : "refused")
    end

    address = @server.bind_unused_port("127.0.0.1")
    @uri = URI.parse("http://127.0.0.1:#{address.port}/v1/traces")

    spawn(name: "flipping-server") { @server.listen }
  end

  def requests : Int32
    @requests
  end

  def close : Nil
    @server.close
  rescue
  end
end

# An endpoint nothing is listening on. Bound and closed rather than
# guessed, so the port is one the kernel has just confirmed is free.
private def refused_endpoint : URI
  server = TCPServer.new("127.0.0.1", 0)
  port = server.local_address.port
  server.close
  URI.parse("http://127.0.0.1:#{port}/v1/traces")
end

describe Burl::OTel::Exporter do
  describe "the calling fiber" do
    # **ADR-0044's first property, and the one required red of this
    # slice.** The coordinator's original framing was a burl-ui frame
    # time, which needs a window and a display and would be measuring
    # raylib; this is the property underneath it, hermetically.
    #
    # The positive control is the point of the shape: replace the
    # `@queue.push` in `Exporter#export` with a synchronous
    # `@transport.post` and this example goes red on the FIRST push: the
    # transport records that push's fiber as a caller, after it waits out
    # the five-second read timeout against a server that never answers.
    it "keeps making progress while the export fiber is stuck in a POST" do
      server = HungServer.new
      transport = ExporterSpecRecordingTransport.new(
        server.uri,
        timeout: 5.seconds,
        max_attempts: 1,
        sleeper: no_sleep,
      )
      exporter = Burl::OTel::Exporter(String).new(
        transport,
        string_encoder,
        queue: Burl::OTel::Queue(String).new(capacity: 4096, batch_size: 1),
        tick: 1.millisecond,
        resolver: fixed_resolver,
      )

      begin
        # Get the export fiber genuinely stuck before measuring
        # anything. Without this the fiber has not run at all when the
        # loop below starts -- `#export` does not yield -- and the
        # example would be measuring an idle exporter, which is the
        # "probe with no positive control" shape: green either way.
        exporter.export("wedge")
        wait_until(5.seconds) { server.accepted > 0 }.should be_true

        pushes = 500
        counter = 0
        pushed = 0

        # Not timed (plan 281 LOADBOUNDS-3; LOADBOUNDS-2 had the loop
        # under 5 s). The property is that no push posts on this fiber,
        # and the transport records who posted. The loop still bounds
        # itself, on that record rather than a clock: under the mutation
        # it stops after the first push instead of taking five hundred
        # read timeouts to report the same thing.
        caller = Fiber.current
        pushes.times do |index|
          break if transport.callers.includes?(caller)
          exporter.export("span-#{index}")
          pushed += 1
          counter += 1
        end

        transport.callers.should_not contain(caller)
        pushed.should eq pushes
        counter.should eq pushes

        # And the far end never answered, so the fiber really was
        # parked for the whole of that. Without this the example would
        # pass against a collector that replied instantly, which is not
        # the case it exists to cover.
        server.accepted.should be >= 1
        exporter.health.sent.should eq 0
      ensure
        exporter.stop
        server.close
      end
    end
  end

  describe "a dead collector" do
    # The second required red. A clean run in which nothing was dropped
    # cannot tell "it handled the overflow" from "it never sent
    # anything", so the assertion is on a NONZERO drop count and on the
    # queue being pinned, not on the absence of an error.
    it "drops, pins the queue at capacity, and counts what it lost" do
      endpoint = refused_endpoint
      transport = Burl::OTel::Transport.new(
        endpoint,
        timeout: 500.milliseconds,
        max_attempts: 1,
        sleeper: no_sleep,
      )
      capacity = 64
      queue = Burl::OTel::Queue(String).new(capacity: capacity, batch_size: 16)
      exporter = Burl::OTel::Exporter(String).new(
        transport,
        string_encoder,
        queue: queue,
        tick: 1.millisecond,
        backoff_steps: [1.millisecond],
        resolver: fixed_resolver,
      )

      begin
        pushes = capacity * 5
        pushes.times { |index| exporter.export("item-#{index}") }

        # Checked before anything yields. `#export` does not yield, so
        # the export fiber has not run yet and these two are exact
        # rather than approximate -- which is the difference between
        # asserting the bound and asserting that something was bounded.
        #
        # **This is the memory assertion.** The queue is the only path
        # in this shard by which pushing more can cost more, so its size
        # is the measurement; an RSS reading on a box running seven
        # builds would be noise wearing a number's clothes.
        queue.size.should eq capacity
        queue.dropped.should eq(pushes - capacity)

        wait_until(10.seconds) { exporter.health.dropped > 0 }.should be_true

        exporter.health.dropped.should eq(pushes - capacity)
        exporter.health.state.should eq Burl::OTel::State::Failing
        exporter.health.last_failure_kind.should eq Burl::OTel::FailureKind::ConnectionFailed
      ensure
        exporter.stop
      end
    end

    # The third loss, and the example is written so the other two cannot
    # be what it is reading.
    #
    # The queue is 64 deep and three items are pushed, so **nothing
    # overflows** and `#dropped` must stay 0. The collector is not there
    # at all, so nothing is accepted and `#rejected` must stay 0. What
    # is left is three spans that left the queue, were encoded, were
    # POSTed and did not arrive -- which before this counter showed only
    # as `State::Failing` and a `last_failure`, understating the outage
    # by the entire cost of it.
    #
    # `batch_size: 1` so each export is its own POST and the arithmetic
    # is three failures of one rather than one failure of an amount the
    # test would have to predict.
    it "counts a batch drained, POSTed and lost, separately from an overflow" do
      transport = Burl::OTel::Transport.new(
        refused_endpoint,
        timeout: 500.milliseconds,
        max_attempts: 1,
        sleeper: no_sleep,
      )
      queue = Burl::OTel::Queue(String).new(capacity: 64, batch_size: 1)
      exporter = Burl::OTel::Exporter(String).new(
        transport,
        string_encoder,
        queue: queue,
        tick: 1.millisecond,
        backoff_steps: [1.millisecond],
        resolver: fixed_resolver,
      )

      begin
        3.times { |index| exporter.export("item-#{index}") }

        wait_until(10.seconds) { exporter.health.lost >= 3 }.should be_true

        exporter.health.lost.should eq 3
        # The discrimination, and the reason this is a separate example
        # rather than two more lines on the overflow one above: a
        # counter that moved when any loss happened would satisfy
        # `lost == 3` here by accident.
        exporter.health.dropped.should eq 0
        exporter.health.rejected.should eq 0
        exporter.health.sent.should eq 0
        queue.dropped.should eq 0
      ensure
        exporter.stop
      end
    end

    # `Outcome#retryable?` is FALSE for a refused connection, and
    # correctly so -- `Transport` must not re-POST it three times inside
    # one attempt. Whether the runtime should pause before building the
    # next batch is a different question, and this is the example that
    # stops somebody "simplifying" `#congested?` down to
    # `outcome.retryable?`.
    it "backs off between batches when the collector is unreachable" do
      transport = Burl::OTel::Transport.new(
        refused_endpoint,
        timeout: 500.milliseconds,
        max_attempts: 1,
        sleeper: no_sleep,
      )
      exporter = Burl::OTel::Exporter(String).new(
        transport,
        string_encoder,
        queue: Burl::OTel::Queue(String).new(capacity: 16, batch_size: 1),
        tick: 1.millisecond,
        random: Random.new(20260924),
        resolver: fixed_resolver,
      )

      begin
        exporter.export("one")
        wait_until(10.seconds) { exporter.backing_off? }.should be_true

        exporter.backoff_attempts.should eq 1

        remaining = exporter.backoff_remaining
        remaining.should_not be_nil
        # The ladder's first step is 5 s and the jitter is full-width
        # downward, so the pause lies in (2.5 s, 5 s]. Asserting the
        # interval rather than a value is what keeps this an assertion
        # about the policy instead of one about a random number.
        remaining.not_nil!.should be <= 5.seconds
        remaining.not_nil!.should be > 2.seconds
      ensure
        exporter.stop
      end
    end

    # The ladder reaches its cap and stays there. Untestable in real
    # time -- 5 + 10 + 30 s before the fourth step -- which is the whole
    # reason `backoff_steps` is a parameter.
    it "climbs the backoff ladder and stops at its last step" do
      transport = Burl::OTel::Transport.new(
        refused_endpoint,
        timeout: 500.milliseconds,
        max_attempts: 1,
        sleeper: no_sleep,
      )
      exporter = Burl::OTel::Exporter(String).new(
        transport,
        string_encoder,
        queue: Burl::OTel::Queue(String).new(capacity: 256, batch_size: 1),
        tick: 1.millisecond,
        backoff_steps: [2.milliseconds, 4.milliseconds, 6.milliseconds],
        resolver: fixed_resolver,
      )

      begin
        64.times { |index| exporter.export("item-#{index}") }

        wait_until(10.seconds) { exporter.backoff_attempts >= 3 }.should be_true

        # Still failing, still consuming the queue, and the count does
        # not go to four. A `Math.min` nobody exercises is a `Math.min`
        # nobody has run.
        sleep 100.milliseconds
        exporter.backoff_attempts.should eq 3
      ensure
        exporter.stop
      end
    end
  end

  describe "#flush" do
    # Required red three. The bound is the contract, not an observation
    # about how fast the code happens to be.
    it "returns within its timeout while the export fiber is stuck in a POST" do
      server = HungServer.new
      # A minute's read timeout, so the wedged POST cannot end on its own
      # while the flush is being judged; the `ensure`'s close ends it.
      transport = ExporterSpecRecordingTransport.new(
        server.uri,
        timeout: 60.seconds,
        max_attempts: 1,
        sleeper: no_sleep,
      )
      exporter = Burl::OTel::Exporter(String).new(
        transport,
        string_encoder,
        queue: Burl::OTel::Queue(String).new(capacity: 64, batch_size: 1),
        tick: 1.millisecond,
        resolver: fixed_resolver,
      )

      begin
        exporter.export("wedge")
        wait_until(5.seconds) { server.accepted > 0 }.should be_true

        exporter.export("queued-behind-the-wedge")

        flushed = exporter.flush(200.milliseconds)

        # `false` is the honest answer: nothing was posted and the
        # method says so. A `true` here would be the shape ADR-0044 §7
        # is about -- a caller told its telemetry left when it did not.
        flushed.should be_false

        # Not timed (plan 281 LOADBOUNDS-3; LOADBOUNDS-2 had it under 5 s).
        # The flush returned while the POST it would otherwise wait for is
        # still parked: no post has ended. A `#flush` that waited for the
        # fiber rather than its own deadline returns only after that POST
        # does, a minute on.
        transport.callers.size.should eq 1 # the fixture fired: the wedge is posting
        transport.finished.should eq 0
      ensure
        exporter.stop
        server.close
      end
    end

    # The reason the method exists: three spans and an exit.
    it "delivers what is queued even though it is neither a full batch nor a full window" do
      server = RecordingServer.new
      transport = Burl::OTel::Transport.new(server.uri, max_attempts: 1, sleeper: no_sleep)
      exporter = Burl::OTel::Exporter(String).new(
        transport,
        string_encoder,
        # A batch this small could never be reached by the count rule,
        # and the time rule is five seconds away. Without `#flush` a
        # CLI exiting here sends nothing at all.
        queue: Burl::OTel::Queue(String).new(capacity: 64, batch_size: 512),
        tick: 1.millisecond,
        resolver: fixed_resolver,
      )

      begin
        exporter.export("a")
        exporter.export("b")
        exporter.export("c")

        exporter.health.sent.should eq 0

        exporter.flush(10.seconds).should be_true
        exporter.health.sent.should eq 3
        exporter.health.state.should eq Burl::OTel::State::Working
        server.bodies.should eq ["a,b,c"]
      ensure
        exporter.stop
        server.close
      end
    end

    it "is a no-op on an exporter that has never exported anything" do
      transport = Burl::OTel::Transport.new(refused_endpoint, sleeper: no_sleep)
      exporter = Burl::OTel::Exporter(String).new(
        transport,
        string_encoder,
        resolver: fixed_resolver,
      )

      exporter.flush(1.second).should be_true
      exporter.stage.should eq Burl::OTel::Exporter::Stage::Idle
    end
  end

  describe "a non-retryable failure" do
    # Required red four. A 400 is what a plain-`http` endpoint against a
    # TLS-only collector returns (ADR-0044 §6, measured on Paul's
    # collector): a configuration error, and pausing on it would slow
    # down the loop that surfaces the typo.
    it "is recorded without an inter-batch backoff" do
      server = RecordingServer.new(status: 400, body: "Client sent an HTTP request to an HTTPS server.")
      transport = Burl::OTel::Transport.new(server.uri, max_attempts: 1, sleeper: no_sleep)
      exporter = Burl::OTel::Exporter(String).new(
        transport,
        string_encoder,
        queue: Burl::OTel::Queue(String).new(capacity: 16, batch_size: 1),
        tick: 1.millisecond,
        resolver: fixed_resolver,
      )

      begin
        exporter.export("one")
        wait_until(10.seconds) { exporter.health.ever_failed? }.should be_true

        exporter.health.last_failure_kind.should eq Burl::OTel::FailureKind::HttpError
        exporter.backing_off?.should be_false
        exporter.backoff_attempts.should eq 0
        exporter.backoff_remaining.should be_nil
      ensure
        exporter.stop
        server.close
      end
    end

    # The other arm, so the example above is a discrimination rather
    # than an assertion that nothing ever backs off.
    it "is distinguished from a 503, which does back off" do
      server = RecordingServer.new(status: 503, body: "")
      transport = Burl::OTel::Transport.new(server.uri, max_attempts: 1, sleeper: no_sleep)
      exporter = Burl::OTel::Exporter(String).new(
        transport,
        string_encoder,
        queue: Burl::OTel::Queue(String).new(capacity: 16, batch_size: 1),
        tick: 1.millisecond,
        random: Random.new(20260924),
        resolver: fixed_resolver,
      )

      begin
        exporter.export("one")
        wait_until(10.seconds) { exporter.backing_off? }.should be_true

        exporter.health.last_failure_kind.should eq Burl::OTel::FailureKind::HttpError
        exporter.backoff_attempts.should eq 1
      ensure
        exporter.stop
        server.close
      end
    end
  end

  describe "the dropped count" do
    # Required red five. `Queue#take_dropped` zeroes, so a reader that
    # used `Queue#dropped` instead would report the same loss on every
    # export for the rest of the process -- which reads exactly like a
    # collector that keeps losing spans.
    it "rides exactly one export, not every export after it" do
      server = RecordingServer.new
      transport = Burl::OTel::Transport.new(server.uri, max_attempts: 1, sleeper: no_sleep)
      capacity = 4
      queue = Burl::OTel::Queue(String).new(capacity: capacity, batch_size: 2)
      exporter = Burl::OTel::Exporter(String).new(
        transport,
        string_encoder,
        queue: queue,
        tick: 1.millisecond,
        resolver: fixed_resolver,
      )

      begin
        pushes = 10
        pushes.times { |index| exporter.export("item-#{index}") }
        queue.dropped.should eq(pushes - capacity)

        # Two successful exports of two items each -- which is what
        # makes this a test of "exactly once" rather than of "at least
        # once".
        wait_until(10.seconds) { exporter.health.sent >= capacity }.should be_true
        wait_until(10.seconds) { server.requests >= 2 }.should be_true

        exporter.health.sent.should eq capacity
        exporter.health.dropped.should eq(pushes - capacity)
        exporter.health.state.should eq Burl::OTel::State::Working
        queue.dropped.should eq 0
      ensure
        exporter.stop
        server.close
      end
    end

    it "counts items the encoder refused, even when that empties the batch" do
      server = RecordingServer.new
      transport = Burl::OTel::Transport.new(server.uri, max_attempts: 1, sleeper: no_sleep)
      # An encoder that refuses everything it is handed: the traces
      # case is a span that was never finished.
      encoder = ->(items : Array(String)) do
        Burl::OTel::EncodedBatch.new("", 0, items.size)
      end
      exporter = Burl::OTel::Exporter(String).new(
        transport,
        encoder,
        queue: Burl::OTel::Queue(String).new(capacity: 16, batch_size: 2),
        tick: 1.millisecond,
        resolver: fixed_resolver,
      )

      begin
        exporter.export("a")
        exporter.export("b")

        wait_until(10.seconds) { exporter.health.dropped > 0 }.should be_true
        exporter.health.dropped.should eq 2

        # And nothing was posted, because there was nothing to post. An
        # empty body would be a request the collector has to answer for
        # no reason.
        server.requests.should eq 0
      ensure
        exporter.stop
        server.close
      end
    end
  end

  describe "a partial success" do
    it "records what was accepted and what was refused, and does not back off" do
      server = RecordingServer.new(
        body: %({"partialSuccess":{"rejectedSpans":"1","errorMessage":"one was bad"}}),
      )
      transport = Burl::OTel::Transport.new(server.uri, max_attempts: 1, sleeper: no_sleep)
      exporter = Burl::OTel::Exporter(String).new(
        transport,
        string_encoder,
        queue: Burl::OTel::Queue(String).new(capacity: 16, batch_size: 2),
        tick: 1.millisecond,
        resolver: fixed_resolver,
      )

      begin
        exporter.export("a")
        exporter.export("b")

        wait_until(10.seconds) { exporter.health.state.rejecting? }.should be_true

        exporter.health.sent.should eq 1
        exporter.health.rejected.should eq 1
        # ADR-0044 §6: a 200 with `partialSuccess` is a working
        # collector. Backing off on it would be a pause taken against
        # something that is fine.
        exporter.backing_off?.should be_false
      ensure
        exporter.stop
        server.close
      end
    end
  end

  describe "the fourth property" do
    # `Tracer#span` guards its sink, so the encoder is the caller-
    # supplied thing the runtime meets unguarded. The assertion is not
    # that the raise is swallowed -- it is that the loop is still
    # running afterwards, which is the half a `rescue` alone does not
    # give you.
    it "keeps looping after the encoder raises, and records it" do
      server = RecordingServer.new
      transport = Burl::OTel::Transport.new(server.uri, max_attempts: 1, sleeper: no_sleep)
      calls = 0
      encoder = ->(items : Array(String)) do
        calls += 1
        raise "the encoder is having a bad day" if calls == 1
        Burl::OTel::EncodedBatch.new(items.join(','), items.size, 0)
      end
      exporter = Burl::OTel::Exporter(String).new(
        transport,
        encoder,
        queue: Burl::OTel::Queue(String).new(capacity: 16, batch_size: 1),
        tick: 1.millisecond,
        resolver: fixed_resolver,
      )

      begin
        exporter.export("boom")
        wait_until(10.seconds) { exporter.health.last_failure_kind.internal? }.should be_true

        exporter.export("fine")
        wait_until(10.seconds) { exporter.health.sent > 0 }.should be_true

        exporter.health.sent.should eq 1
        server.bodies.should eq ["fine"]
      ensure
        exporter.stop
        server.close
      end
    end

    # The detail is the class name and never the message. ADR-0044 §3
    # has no exemption for the exporter's own errors, and an exception
    # raised inside an encoder is raised while holding the items.
    it "records the class name of an encoder failure and never its message" do
      transport = Burl::OTel::Transport.new(refused_endpoint, max_attempts: 1, sleeper: no_sleep)
      encoder = ->(_items : Array(String)) do
        raise ArgumentError.new("a note title nobody should ever see")
        Burl::OTel::EncodedBatch.new("", 0, 0)
      end
      exporter = Burl::OTel::Exporter(String).new(
        transport,
        encoder,
        queue: Burl::OTel::Queue(String).new(capacity: 16, batch_size: 1),
        tick: 1.millisecond,
        resolver: fixed_resolver,
      )

      begin
        exporter.export("one")
        wait_until(10.seconds) { exporter.health.ever_failed? }.should be_true

        exporter.health.last_failure_detail.should eq "ArgumentError"
      ensure
        exporter.stop
      end
    end
  end

  describe "the lifecycle" do
    it "starts no fiber until something is exported" do
      transport = Burl::OTel::Transport.new(refused_endpoint, sleeper: no_sleep)
      exporter = Burl::OTel::Exporter(String).new(
        transport,
        string_encoder,
        resolver: fixed_resolver,
      )

      exporter.stage.should eq Burl::OTel::Exporter::Stage::Idle
      exporter.export("one")
      exporter.stage.should eq Burl::OTel::Exporter::Stage::Running

      exporter.stop
    end

    it "does not queue or restart after #stop" do
      transport = Burl::OTel::Transport.new(refused_endpoint, sleeper: no_sleep)
      queue = Burl::OTel::Queue(String).new(capacity: 16, batch_size: 512)
      exporter = Burl::OTel::Exporter(String).new(
        transport,
        string_encoder,
        queue: queue,
        tick: 1.millisecond,
        resolver: fixed_resolver,
      )

      exporter.stop
      exporter.export("one")

      queue.size.should eq 0
      exporter.stage.should eq Burl::OTel::Exporter::Stage::Stopped
    end
  end

  describe "DNS" do
    # ADR-0044's consequences: `getaddrinfo` blocks the thread, and the
    # scheduler here is cooperative and single-threaded, so one on the
    # export fiber stalls the frame loop. The property is "once, at
    # construction", and the counting resolver is how it is asserted
    # without owning a nameserver.
    it "is resolved once, at construction, and never again on the export path" do
      server = RecordingServer.new
      transport = Burl::OTel::Transport.new(server.uri, max_attempts: 1, sleeper: no_sleep)
      calls = [] of URI
      exporter = Burl::OTel::Exporter(String).new(
        transport,
        string_encoder,
        queue: Burl::OTel::Queue(String).new(capacity: 16, batch_size: 1),
        tick: 1.millisecond,
        resolver: fixed_resolver(calls),
      )

      begin
        calls.size.should eq 1

        5.times { |index| exporter.export("item-#{index}") }
        wait_until(10.seconds) { exporter.health.sent >= 5 }.should be_true

        calls.size.should eq 1
        exporter.resolved_address.should_not be_nil
      ensure
        exporter.stop
        server.close
      end
    end

    # Deliberately NOT ADR-0044 §7's refusal. A CA file that will not
    # load is a typo; a name that will not resolve is very often a
    # laptop whose VPN is not up, and refusing would mean tracing could
    # not be enabled at boot and could not recover without a restart.
    it "records a resolution failure rather than raising out of the constructor" do
      transport = Burl::OTel::Transport.new(refused_endpoint, sleeper: no_sleep)
      # A real resolver raises `Socket::Addrinfo::Error`, which is an
      # `IO::Error`. The constructor for it is deprecated in Crystal
      # 1.19 in favour of a `.from_os_error` that wants an errno, and
      # the class is not what is under test here: the constructor's
      # rescue is unconditional, so every exception a resolver can raise
      # takes the same path.
      failing = ->(_uri : URI) : Socket::IPAddress do
        raise IO::Error.new("Name or service not known")
      end

      exporter = Burl::OTel::Exporter(String).new(
        transport,
        string_encoder,
        resolver: failing,
      )

      exporter.resolved_address.should be_nil
      exporter.health.last_failure_kind.should eq Burl::OTel::FailureKind::ConnectionFailed
      exporter.health.state.should eq Burl::OTel::State::Failing
    end
  end

  # #569 S2: `launch:` puts the export fiber in a context of its own, so
  # a resolve or a connect that blocks holds that context's thread and
  # never the caller's. burl-ui passes one into its `burl-network`
  # context. Both examples launch into a `Concurrent` context made here,
  # and both assert that the work ran on a thread other than this
  # example's, so neither can pass by running inline.
  describe "with launch:" do
    it "resolves on the launched fiber, and constructs while that resolve is still blocked" do
      server = RecordingServer.new
      transport = Burl::OTel::Transport.new(server.uri, max_attempts: 1, sleeper: no_sleep)
      resolved_on = Channel(Thread).new(1)
      release = Channel(Nil).new(2)
      resolver_done = Atomic(Bool).new(false)
      resolver = ->(uri : URI) do
        resolved_on.send(Thread.current)
        release.receive
        resolver_done.set(true)
        Socket::IPAddress.new("127.0.0.1", uri.port || 80)
      end
      # Without this, an exporter that resolved inside its constructor
      # would hang the example on `release` instead of failing it: the
      # watchdog lets that constructor return, late, and the check just
      # below it then goes red.
      spawn(name: "exporter-spec-watchdog") do
        sleep 10.seconds
        release.send(nil) unless resolver_done.get
      end
      context = Fiber::ExecutionContext::Concurrent.new("exporter-spec-network")
      launch = ->(body : Proc(Nil)) do
        context.spawn(name: "burl-otel-export") { body.call }
        nil
      end

      exporter = Burl::OTel::Exporter(String).new(
        transport,
        string_encoder,
        queue: Burl::OTel::Queue(String).new(capacity: 16, batch_size: 1),
        tick: 1.millisecond,
        resolver: resolver,
        launch: launch,
      )

      begin
        resolver_done.get.should be_false
        exporter.stage.should eq Burl::OTel::Exporter::Stage::Running

        select
        when thread = resolved_on.receive
          thread.should_not be(Thread.current)
        when timeout(10.seconds)
          fail "the launched fiber never resolved"
        end

        release.send(nil)
        wait_until(10.seconds) { !exporter.resolved_address.nil? }.should be_true
      ensure
        exporter.stop
        server.close
      end
    end

    it "posts from the launched context, and what it posts still arrives" do
      server = RecordingServer.new
      transport = Burl::OTel::Transport.new(server.uri, max_attempts: 1, sleeper: no_sleep)
      ran_on = Channel(Thread).new(1)
      context = Fiber::ExecutionContext::Concurrent.new("exporter-spec-network")
      launch = ->(body : Proc(Nil)) do
        context.spawn(name: "burl-otel-export") do
          ran_on.send(Thread.current)
          body.call
        end
        nil
      end

      exporter = Burl::OTel::Exporter(String).new(
        transport,
        string_encoder,
        queue: Burl::OTel::Queue(String).new(capacity: 16, batch_size: 1),
        tick: 1.millisecond,
        resolver: fixed_resolver,
        launch: launch,
      )

      begin
        select
        when thread = ran_on.receive
          thread.should_not be(Thread.current)
        when timeout(10.seconds)
          fail "launch was never called"
        end

        5.times { |index| exporter.export("item-#{index}") }
        wait_until(10.seconds) { exporter.health.sent >= 5 }.should be_true
        server.requests.should be >= 1
      ensure
        exporter.stop
        server.close
      end
    end
  end

  # ADR-0044 §7's third rendering (#563 S7): *a stderr line on each
  # working/failing transition for `burl-mcp` and the CLI, which have no
  # panel*. This suite owns the EDGE; `backend/spec/trace_transition_spec.cr`
  # owns what the line says and `backend/spec/mcp_spec.cr` owns the fact
  # that it lands on stderr in a real process.
  describe "the transition sink" do
    # **The no-flap control, and the reason this slice is not one line.**
    #
    # A collector that is down stays down. A suite that only ever drove
    # ONE export attempt would return "exactly one line" from a
    # transition reporter and from a per-batch failure printer alike --
    # so the population is measured (`server.requests`) and asserted to
    # be large, and only then is the line count asserted to be one.
    #
    # The mutation it is sized to fail: replace `#record`'s
    # `report_transition if @health.record_failure(...)` with an
    # unconditional `report_transition`, and this goes red with forty
    # lines instead of one.
    it "reports a steadily failing collector exactly once, across many failed exports" do
      server = FlippingServer.new(500)
      transport = Burl::OTel::Transport.new(
        server.uri,
        timeout: 5.seconds,
        max_attempts: 1,
        sleeper: no_sleep,
      )
      states = [] of Burl::OTel::State
      exporter = Burl::OTel::Exporter(String).new(
        transport,
        string_encoder,
        queue: Burl::OTel::Queue(String).new(capacity: 512, batch_size: 1),
        tick: 1.millisecond,
        backoff_steps: [1.millisecond],
        resolver: fixed_resolver,
        on_transition: ->(health : Burl::OTel::Health) { states << health.state; nil },
      )

      begin
        attempts = 40
        attempts.times { |index| exporter.export("item-#{index}") }

        wait_until(60.seconds) { server.requests >= attempts }.should be_true

        # The population, first and separately. Without this line the
        # assertion below is satisfiable by an exporter that gave up
        # after one attempt.
        server.requests.should be >= attempts

        states.size.should eq 1
        states.first.should eq Burl::OTel::State::Failing
        exporter.health.last_failure_kind.should eq Burl::OTel::FailureKind::HttpError
      ensure
        exporter.stop
        server.close
      end
    end

    # The strict working->failing edge ADR-0044 §7 names, with a real
    # `Working` before it rather than the `Unused` a cold exporter
    # starts in. The two are both "a transition to failing" and only one
    # of them is the sentence in the ADR.
    it "reports working, then failing, when a live collector goes away" do
      server = FlippingServer.new(200)
      transport = Burl::OTel::Transport.new(
        server.uri,
        timeout: 5.seconds,
        max_attempts: 1,
        sleeper: no_sleep,
      )
      states = [] of Burl::OTel::State
      exporter = Burl::OTel::Exporter(String).new(
        transport,
        string_encoder,
        queue: Burl::OTel::Queue(String).new(capacity: 512, batch_size: 1),
        tick: 1.millisecond,
        backoff_steps: [1.millisecond],
        resolver: fixed_resolver,
        on_transition: ->(health : Burl::OTel::Health) { states << health.state; nil },
      )

      begin
        exporter.export("first")
        wait_until(60.seconds) { states.size >= 1 }.should be_true
        states.should eq [Burl::OTel::State::Working]

        # More successes must add nothing: `Working` -> `Working` is not
        # an edge, and a reporter that printed one line per accepted
        # batch would be as wrong as one that printed per failure.
        before = server.requests
        10.times { |index| exporter.export("more-#{index}") }
        wait_until(60.seconds) { server.requests >= before + 10 }.should be_true
        states.should eq [Burl::OTel::State::Working]

        server.status = 500
        before_failing = server.requests
        20.times { |index| exporter.export("after-#{index}") }
        wait_until(60.seconds) { states.size >= 2 }.should be_true
        # Waiting on `states.size >= 2` alone would return on the FIRST
        # failing line and read `[Working, Failing]` even from a
        # per-batch reporter that was about to write nineteen more. The
        # wait is on the far end's own count, so every one of the twenty
        # attempts has happened before the equality below is taken.
        wait_until(60.seconds) { server.requests >= before_failing + 20 }.should be_true

        states.should eq [Burl::OTel::State::Working, Burl::OTel::State::Failing]
      ensure
        exporter.stop
        server.close
      end
    end

    # Recovery is a transition too, and it is the half a reporter built
    # out of "log the error" never has.
    it "reports the recovery when the collector comes back" do
      server = FlippingServer.new(500)
      transport = Burl::OTel::Transport.new(
        server.uri,
        timeout: 5.seconds,
        max_attempts: 1,
        sleeper: no_sleep,
      )
      states = [] of Burl::OTel::State
      exporter = Burl::OTel::Exporter(String).new(
        transport,
        string_encoder,
        queue: Burl::OTel::Queue(String).new(capacity: 512, batch_size: 1),
        tick: 1.millisecond,
        backoff_steps: [1.millisecond],
        resolver: fixed_resolver,
        on_transition: ->(health : Burl::OTel::Health) { states << health.state; nil },
      )

      begin
        20.times { |index| exporter.export("down-#{index}") }
        wait_until(60.seconds) { states.size >= 1 }.should be_true
        states.should eq [Burl::OTel::State::Failing]

        server.status = 200
        before_working = server.requests
        20.times { |index| exporter.export("up-#{index}") }
        wait_until(60.seconds) { states.size >= 2 }.should be_true
        # As above: all twenty recovered exports, not just the first, so
        # a reporter that wrote a line per accepted batch cannot satisfy
        # the equality by arriving late.
        wait_until(60.seconds) { server.requests >= before_working + 20 }.should be_true

        states.should eq [Burl::OTel::State::Failing, Burl::OTel::State::Working]
        exporter.health.sent.should be > 0
      ensure
        exporter.stop
        server.close
      end
    end

    # ADR-0044's fourth property, applied to the reporter itself. A
    # binary's sink is an `IO#puts` and an `IO` can raise; the export
    # fiber must survive it, which means the swallow in
    # `#report_transition` is load-bearing rather than defensive.
    it "survives a sink that raises, and keeps exporting" do
      server = FlippingServer.new(200)
      transport = Burl::OTel::Transport.new(
        server.uri,
        timeout: 5.seconds,
        max_attempts: 1,
        sleeper: no_sleep,
      )
      calls = 0
      exporter = Burl::OTel::Exporter(String).new(
        transport,
        string_encoder,
        queue: Burl::OTel::Queue(String).new(capacity: 512, batch_size: 1),
        tick: 1.millisecond,
        backoff_steps: [1.millisecond],
        resolver: fixed_resolver,
        on_transition: ->(_health : Burl::OTel::Health) { calls += 1; raise "the sink is broken" },
      )

      begin
        exporter.export("first")
        wait_until(60.seconds) { calls > 0 }.should be_true

        # The export fiber is still running and still posting after the
        # sink threw, which is the property. Measured off the far end
        # rather than off `#stage`, because a stopped fiber leaves the
        # stage at `Running`.
        before = server.requests
        10.times { |index| exporter.export("after-#{index}") }
        wait_until(60.seconds) { server.requests >= before + 10 }.should be_true

        # Waited for rather than read at once. FlippingServer counts a
        # request at the TOP of its handler, before the response is
        # written, and the exporter records `sent` only after reading
        # that response. So the server's count can reach the target one
        # request before the exporter's does. Measured on Crystal 1.21
        # (#569): the immediate read failed 3 of 30 and then 9 of 30 runs,
        # every recorded failure with 10 against 11, where 1.19 was 0 of
        # 30. The property is unchanged: every post is eventually recorded
        # as sent.
        wait_until(5.seconds) { exporter.health.sent >= 11 }.should be_true
      ensure
        exporter.stop
        server.close
      end
    end

    # The constructor's own transition, which is why `on_transition` is
    # a constructor argument and not a setter. A name that will not
    # resolve is recorded inside `#initialize`, and a sink attached
    # afterwards would be silent about tracing that was never going to
    # work at all.
    it "reports a transition recorded during construction" do
      states = [] of Burl::OTel::State
      failing = ->(_uri : URI) : Socket::IPAddress do
        raise IO::Error.new("Name or service not known")
      end

      exporter = Burl::OTel::Exporter(String).new(
        Burl::OTel::Transport.new(refused_endpoint, sleeper: no_sleep),
        string_encoder,
        resolver: failing,
        on_transition: ->(health : Burl::OTel::Health) { states << health.state; nil },
      )

      states.should eq [Burl::OTel::State::Failing]
      exporter.health.last_failure_kind.should eq Burl::OTel::FailureKind::ConnectionFailed
      exporter.stop
    end
  end

  # ADR-0044's second property. A gate rather than a paragraph, in
  # `transport_spec.cr`'s style: the export fiber is exactly where
  # somebody reaches for a `puts` to work out why nothing is arriving,
  # and in `burl-mcp` stdout is the JSON-RPC stream.
  describe "stdout" do
    it "is not written by the runtime, and neither is Log" do
      {"src/burl_otel/exporter.cr", "src/burl_otel/trace_exporter.cr"}.each do |path|
        source = File.read(File.join(__DIR__, "..", path))

        # Comments are stripped first: this file's own header discusses
        # `puts` at length, and a grep over prose counts mentions.
        code = source.lines.reject(&.lstrip.starts_with?('#')).join('\n')

        code.should_not match(/\bputs\b/)
        code.should_not match(/\bprint\b/)
        code.should_not match(/\bSTDOUT\b/)
        code.should_not match(/\bLog\./)
      end
    end
  end
end

describe Burl::OTel::TraceExporter do
  # The one place in this suite that knows what a span is, which is the
  # §8 seam stated as a fact about the files rather than as a comment.
  it "wires a Tracer to the runtime and posts a conformant OTLP body" do
    server = RecordingServer.new
    transport = Burl::OTel::Transport.new(server.uri, max_attempts: 1, sleeper: no_sleep)
    resource = Burl::OTel::Resource.new("burl-spec", "0.0.0", "instance", env: {} of String => String, host_name: "spec-host", host_id: "spec-device")

    exporter = Burl::OTel::TraceExporter.build(
      transport,
      resource,
      queue: Burl::OTel::Queue(Burl::OTel::Span).new(capacity: 64, batch_size: 512),
      tick: 1.millisecond,
    )
    tracer = Burl::OTel::TraceExporter.tracer(exporter)

    begin
      tracer.span("database.save") { }
      tracer.span("protocol.handle_line") { }

      exporter.flush(10.seconds).should be_true
      exporter.health.sent.should eq 2

      server.bodies.size.should eq 1
      document = JSON.parse(server.bodies.first)
      spans = document["resourceSpans"][0]["scopeSpans"][0]["spans"]
      spans.as_a.size.should eq 2
      spans[0]["name"].as_s.should eq "database.save"
      # The hex-id rule, which is the one ADR-0044 §6 measured Paul's
      # collector actually rejecting.
      spans[0]["traceId"].as_s.should match(/\A[0-9a-f]{32}\z/)
    ensure
      exporter.stop
      server.close
    end
  end

  it "gives the tracer the exporter's own health record and not a second one" do
    transport = Burl::OTel::Transport.new(refused_endpoint, sleeper: no_sleep)
    resource = Burl::OTel::Resource.new("burl-spec", "0.0.0", "instance", env: {} of String => String, host_name: "spec-host", host_id: "spec-device")
    exporter = Burl::OTel::TraceExporter.build(transport, resource)
    tracer = Burl::OTel::TraceExporter.tracer(exporter)

    # ADR-0044 §7 forbids a second source of truth about whether
    # telemetry is working, and two records that disagree while each is
    # internally consistent is exactly how that happens.
    tracer.health.should be(exporter.health)

    exporter.stop
  end

  # The companion to the example above, and the half that was missing.
  #
  # Sharing the record is worth nothing on its own if only one of the
  # two writers can reach the sink. `Tracer#guard` records a
  # `FailureKind::Internal` for a redactor or a span sink that throws,
  # and that record moves `Health#state` to `Failing` exactly as an
  # export failure does -- so a binary whose redactor is broken has a
  # tracer that is not working and, before this, no stderr line and no
  # panel transition saying so.
  #
  # The redactor is the trigger rather than the span sink because it is
  # the case ADR-0044 §3 puts a person's own code into: `DEFAULT_REDACTOR`
  # can be replaced, and the replacement runs against every exception a
  # traced block raises.
  #
  # `tick: 1.hour` so the export fiber never posts during the example.
  # The endpoint would refuse, that refusal would record a *second*
  # failure, and a reader would not be able to tell which of the two
  # writers the sink had heard from -- the whole subject here.
  it "reports a transition the TRACER caused, not only one the exporter caused" do
    states = [] of Burl::OTel::State
    transport = Burl::OTel::Transport.new(refused_endpoint, sleeper: no_sleep)
    resource = Burl::OTel::Resource.new("burl-spec", "0.0.0", "instance", env: {} of String => String, host_name: "spec-host", host_id: "spec-device")
    exporter = Burl::OTel::TraceExporter.build(
      transport,
      resource,
      tick: 1.hour,
      on_transition: ->(health : Burl::OTel::Health) { states << health.state; nil },
    )
    exploding = ->(_exception : Exception) : Burl::OTel::Attributes { raise "the redactor is broken" }
    tracer = Burl::OTel::TraceExporter.tracer(exporter, exploding)

    begin
      states.should be_empty

      expect_raises(Exception, "the traced block") do
        tracer.span("burl.db.save") { raise "the traced block" }
      end

      # Both halves matter, and only the second was ever asserted.
      # The state moving is what `tracer_spec.cr` already checks; the
      # sink hearing about it is what nothing did.
      exporter.health.state.should eq Burl::OTel::State::Failing
      exporter.health.last_failure_kind.should eq Burl::OTel::FailureKind::Internal
      states.should eq [Burl::OTel::State::Failing]
    ensure
      exporter.stop
    end
  end
end
