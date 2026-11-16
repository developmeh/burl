require "./spec_helper"
require "http/server"

# A request the spec server actually received. Asserting on what arrived
# rather than on what the transport says it sent is the difference
# between measuring the code and measuring its own report of itself.
private record Received, path : String, content_type : String?, body : String

private def tls_fixture(name : String) : String
  File.join(__DIR__, "fixtures", "tls", name)
end

# The TLS fixtures are CHECKED IN rather than generated here, and it is
# a measurement rather than a preference. `checks.burl-otel-spec` builds
# with `nativeBuildInputs = [ pkgs.crystal ]`; a probe derivation with
# exactly those inputs reported the `openssl` **binary** as MISSING, and
# Crystal's stdlib has no key or certificate generation in it (measured
# in `backend/src/burl/serve/host_key.cr` -- there is no `EVP_PKEY`
# binding anywhere in `openssl/`). A spec that generated its own CA
# would therefore be skipped or red inside the nix check, which is the
# "an absent failure list is green AND not-run" shape this repo refuses.
# `spec/fixtures/tls/generate.sh` regenerates them; they run to 2126.
private def server_tls : OpenSSL::SSL::Context::Server
  context = OpenSSL::SSL::Context::Server.new
  context.certificate_chain = tls_fixture("server.crt")
  context.private_key = tls_fixture("server.key")
  context
end

# Runs a real `HTTP::Server` on a loopback port for the duration of the
# block, and hands over the URL and the list of requests it received.
#
# `responder` is a positional `Proc` rather than a second block because
# a method may only take one, and this one is the caller's.
private def serving(
  responder : Proc(HTTP::Server::Context, Int32, Nil),
  tls : OpenSSL::SSL::Context::Server? = nil,
  &
)
  calls = 0
  received = [] of Received

  server = HTTP::Server.new do |context|
    calls += 1
    body = context.request.body.try(&.gets_to_end) || ""
    received << Received.new(context.request.path, context.request.headers["Content-Type"]?, body)
    responder.call(context, calls)
  end

  # Bound before the fiber is spawned, so the listening socket exists
  # before anything connects and there is no race to sleep through.
  address = tls ? server.bind_tls("127.0.0.1", 0, tls) : server.bind_tcp("127.0.0.1", 0)
  spawn { server.listen }
  Fiber.yield

  scheme = tls ? "https" : "http"
  begin
    yield "#{scheme}://127.0.0.1:#{address.port}/v1/traces", received
  ensure
    server.close
  end
end

private def responds(status : Int32, body : String = "", headers : Hash(String, String) = {} of String => String)
  ->(context : HTTP::Server::Context, _calls : Int32) do
    headers.each { |key, value| context.response.headers[key] = value }
    context.response.status_code = status
    context.response.print(body)
    nil
  end
end

# A `Transport` whose backoff records rather than sleeps. A suite that
# slept through its own retry policy is a suite nobody runs, and one
# that could not see the delays could not tell a retry from a loop.
private def transport_for(
  endpoint : String,
  delays : Array(Time::Span),
  ca_file : String? = nil,
  timeout : Time::Span = 2.seconds,
  max_attempts : Int32 = 3,
) : Burl::OTel::Transport
  Burl::OTel::Transport.new(
    URI.parse(endpoint),
    ca_file: ca_file,
    timeout: timeout,
    max_attempts: max_attempts,
    sleeper: ->(delay : Time::Span) { delays << delay; nil },
    random: Random.new(1234),
  )
end

# A port nothing is listening on. Bound and immediately released, which
# is a better refusal than a guessed number: a guessed one can be
# somebody else's service on a shared box.
private def closed_port : Int32
  socket = TCPServer.new("127.0.0.1", 0)
  port = socket.local_address.port
  socket.close
  port
end

describe Burl::OTel::Transport do
  describe ".endpoint" do
    # **The rule reads backwards and that is the whole hazard.** A
    # generic base gets the signal path APPENDED; a per-signal endpoint
    # is used AS-IS. Getting it the other way round produces a 404 from
    # a collector that is working.
    it "appends the signal path to a generic endpoint" do
      uri = Burl::OTel::Transport.endpoint("/v1/traces", generic: "https://collector:4318")
      uri.to_s.should eq("https://collector:4318/v1/traces")
    end

    it "appends to a generic endpoint that already has a path" do
      uri = Burl::OTel::Transport.endpoint("/v1/traces", generic: "https://collector:4318/otlp")
      uri.to_s.should eq("https://collector:4318/otlp/v1/traces")
    end

    it "does not double a slash on a generic endpoint that has a trailing one" do
      uri = Burl::OTel::Transport.endpoint("/v1/traces", generic: "https://collector:4318/")
      uri.to_s.should eq("https://collector:4318/v1/traces")
    end

    it "uses a per-signal endpoint as-is, appending nothing" do
      uri = Burl::OTel::Transport.endpoint(
        "/v1/traces",
        generic: "https://ignored:4318",
        per_signal: "https://collector:4318/somewhere/else",
      )
      uri.to_s.should eq("https://collector:4318/somewhere/else")
    end

    it "falls back to the spec's default base" do
      Burl::OTel::Transport.endpoint("/v1/traces").to_s.should eq("http://localhost:4318/v1/traces")
    end

    it "stays signal-agnostic: the same call builds a metrics endpoint" do
      uri = Burl::OTel::Transport.endpoint("/v1/metrics", generic: "https://collector:4318")
      uri.to_s.should eq("https://collector:4318/v1/metrics")
    end

    it "refuses a scheme that is not http or https" do
      expect_raises(Burl::OTel::ConfigurationError, /http:\/\/ or https:\/\//) do
        Burl::OTel::Transport.endpoint("/v1/traces", generic: "grpc://collector:4317")
      end
    end
  end

  describe ".check_protocol!" do
    # ADR-0044 §6's stated non-conformance: refuse loudly with the
    # reason rather than downgrade, because a silent downgrade is how
    # somebody spends an afternoon wondering why their protobuf
    # receiver is quiet.
    it "refuses grpc, and the reason names grpc" do
      error = expect_raises(Burl::OTel::ConfigurationError) do
        Burl::OTel::Transport.check_protocol!("grpc")
      end

      error.kind.should eq(Burl::OTel::FailureKind::Misconfigured)
      error.message.not_nil!.should contain("grpc")
      error.message.not_nil!.should contain("http/json")
    end

    it "refuses http/protobuf, which is the spec's own default" do
      error = expect_raises(Burl::OTel::ConfigurationError) do
        Burl::OTel::Transport.check_protocol!("http/protobuf")
      end

      error.kind.should eq(Burl::OTel::FailureKind::Misconfigured)
      error.message.not_nil!.should contain("http/protobuf")
    end

    it "accepts http/json, and nil, which is the control for both refusals" do
      Burl::OTel::Transport.check_protocol!("http/json")
      Burl::OTel::Transport.check_protocol!(" HTTP/JSON ")
      Burl::OTel::Transport.check_protocol!(nil)
      Burl::OTel::Transport.check_protocol!("")
    end

    it "refuses a protocol it has never heard of rather than trying it" do
      expect_raises(Burl::OTel::ConfigurationError, /not a protocol/) do
        Burl::OTel::Transport.check_protocol!("http/thrift")
      end
    end
  end

  describe ".parse_headers and .parse_timeout" do
    it "reads OTEL_EXPORTER_OTLP_HEADERS as percent-decoded key=value pairs" do
      headers = Burl::OTel::Transport.parse_headers("api-key=abc123, x-scope = a%20b")

      headers["api-key"].should eq("abc123")
      headers["x-scope"].should eq("a b")
    end

    it "skips a malformed entry rather than refusing to start" do
      headers = Burl::OTel::Transport.parse_headers("good=1,rubbish,=2,also-good=3")

      headers["good"].should eq("1")
      headers["also-good"].should eq("3")
    end

    it "reads OTEL_EXPORTER_OTLP_TIMEOUT as milliseconds" do
      Burl::OTel::Transport.parse_timeout("2500").should eq(2500.milliseconds)
      Burl::OTel::Transport.parse_timeout(nil).should eq(Burl::OTel::Transport::DEFAULT_TIMEOUT)
      Burl::OTel::Transport.parse_timeout("not a number").should eq(Burl::OTel::Transport::DEFAULT_TIMEOUT)
      Burl::OTel::Transport.parse_timeout("0").should eq(Burl::OTel::Transport::DEFAULT_TIMEOUT)
    end
  end

  describe "the CA file" do
    # MUTATION TARGET. ADR-0044 §7: the configuration error must surface
    # when the person sets it, not silently at export time, because the
    # Tracing panel's checkbox must not latch on over an exporter that
    # will never send anything. `ca_certificates=` is
    # `SSL_CTX_load_verify_locations`, which raises unless it returns 1.
    it "fails at CONSTRUCTION with CaUnreadable when the file is missing" do
      error = expect_raises(Burl::OTel::ConfigurationError) do
        Burl::OTel::Transport.new(URI.parse("https://collector:4318/v1/traces"), ca_file: "/nonexistent/ca.crt")
      end

      error.kind.should eq(Burl::OTel::FailureKind::CaUnreadable)
      error.message.not_nil!.should contain("CA certificate")
    end

    it "fails at construction when the file is not a certificate" do
      path = File.tempname("burl-otel-ca", ".crt")
      File.write(path, "this is not a certificate\n")

      begin
        error = expect_raises(Burl::OTel::ConfigurationError) do
          Burl::OTel::Transport.new(URI.parse("https://collector:4318/v1/traces"), ca_file: path)
        end
        error.kind.should eq(Burl::OTel::FailureKind::CaUnreadable)
      ensure
        File.delete?(path)
      end
    end

    it "accepts the real fixture, which is the control for both refusals above" do
      # Without this, "a bad CA is refused" is satisfied by a
      # constructor that refuses every CA.
      Burl::OTel::Transport.new(
        URI.parse("https://collector:4318/v1/traces"),
        ca_file: tls_fixture("ca.crt"),
      )
    end

    it "refuses a CA supplied for an http:// endpoint rather than ignoring it" do
      error = expect_raises(Burl::OTel::ConfigurationError) do
        Burl::OTel::Transport.new(URI.parse("http://collector:4318/v1/traces"), ca_file: tls_fixture("ca.crt"))
      end

      error.kind.should eq(Burl::OTel::FailureKind::Misconfigured)
    end
  end

  describe "a successful POST" do
    it "sends the body to the endpoint's path as application/json" do
      delays = [] of Time::Span

      serving(responds(200, %({"partialSuccess":{}}))) do |endpoint, received|
        outcome = transport_for(endpoint, delays).post(%({"resourceSpans":[]}))

        outcome.accepted?.should be_true
        outcome.status.should eq(200)
        outcome.attempts.should eq(1)
        outcome.rejected.should eq(0)

        received.size.should eq(1)
        received[0].path.should eq("/v1/traces")
        received[0].content_type.should eq("application/json")
        received[0].body.should eq(%({"resourceSpans":[]}))
      end
    end

    it "treats an empty 200 body as full acceptance" do
      delays = [] of Time::Span

      serving(responds(200)) do |endpoint, _received|
        transport_for(endpoint, delays).post("{}").accepted?.should be_true
      end
    end

    it "treats an UNPARSEABLE 200 body as full acceptance and never as a parse failure" do
      # ADR-0044 §6: never report a failure to parse a body as the
      # reason the export failed. The collector said 200; inventing a
      # failure out of our own inability to read its reply would be the
      # exporter reporting on itself and blaming the far end.
      delays = [] of Time::Span

      serving(responds(200, "\x08\x03\x12\x1bnot json, not even close")) do |endpoint, _received|
        outcome = transport_for(endpoint, delays).post("{}")

        outcome.accepted?.should be_true
        outcome.kind.should eq(Burl::OTel::FailureKind::None)
      end
    end
  end

  describe "partial success" do
    it "is a counted outcome with HTTP 200, and is NOT retried" do
      delays = [] of Time::Span
      body = %({"partialSuccess":{"rejectedSpans":"3","errorMessage":"3 spans dropped"}})

      serving(responds(200, body)) do |endpoint, received|
        outcome = transport_for(endpoint, delays).post("{}")

        outcome.partial?.should be_true
        outcome.accepted?.should be_false
        outcome.failed?.should be_false
        outcome.kind.should eq(Burl::OTel::FailureKind::PartialSuccess)
        outcome.rejected.should eq(3)
        outcome.detail.should contain("3 spans dropped")

        received.size.should eq(1)
        delays.should be_empty
      end
    end

    it "reads rejectedSpans as the JSON string an int64 must be, and tolerates a number" do
      Burl::OTel::Transport.partial_success(%({"partialSuccess":{"rejectedSpans":"7"}})).should eq({7_i64, ""})
      Burl::OTel::Transport.partial_success(%({"partialSuccess":{"rejectedSpans":7}})).should eq({7_i64, ""})
    end

    it "stays signal-agnostic by reading whichever rejected* key is present" do
      Burl::OTel::Transport.partial_success(%({"partialSuccess":{"rejectedDataPoints":"4"}})).should eq({4_i64, ""})
      Burl::OTel::Transport.partial_success(%({"partialSuccess":{"rejectedLogRecords":"2"}})).should eq({2_i64, ""})
    end

    it "is full acceptance when rejected is zero, which is what a working collector sends" do
      delays = [] of Time::Span

      serving(responds(200, %({"partialSuccess":{"rejectedSpans":"0"}}))) do |endpoint, _received|
        transport_for(endpoint, delays).post("{}").accepted?.should be_true
      end
    end
  end

  describe "the retry policy" do
    # MUTATION TARGET. A plain-`http` endpoint against Paul's TLS-only
    # collector returns exactly 400 (measured, ADR-0044 §6), so a policy
    # that retried it would turn a scheme typo into a loop that never
    # surfaces the typo.
    it "does NOT retry a 400" do
      delays = [] of Time::Span

      serving(responds(400, %({"code":3,"message":"ID.UnmarshalJSONIter: length mismatch"}))) do |endpoint, received|
        outcome = transport_for(endpoint, delays).post("{}")

        received.size.should eq(1)
        delays.should be_empty
        outcome.attempts.should eq(1)
        outcome.retryable?.should be_false
        outcome.failed?.should be_true
        outcome.kind.should eq(Burl::OTel::FailureKind::HttpError)
        outcome.status.should eq(400)
        outcome.detail.should contain("HTTP 400")
      end
    end

    it "does NOT retry a 500, which a broader policy would have" do
      delays = [] of Time::Span

      serving(responds(500)) do |endpoint, received|
        transport_for(endpoint, delays).post("{}").attempts.should eq(1)
        received.size.should eq(1)
      end
    end

    it "does NOT retry a 404 or a 401" do
      delays = [] of Time::Span

      serving(responds(404)) do |endpoint, received|
        transport_for(endpoint, delays).post("{}").attempts.should eq(1)
        received.size.should eq(1)
      end

      serving(responds(401)) do |endpoint, received|
        transport_for(endpoint, delays).post("{}").attempts.should eq(1)
        received.size.should eq(1)
      end
    end

    # The positive control for all four of those: a policy that retried
    # nothing at all would pass every example above.
    it "retries a 503 up to max_attempts and then gives up" do
      delays = [] of Time::Span

      serving(responds(503)) do |endpoint, received|
        outcome = transport_for(endpoint, delays, max_attempts: 3).post("{}")

        received.size.should eq(3)
        delays.size.should eq(2)
        outcome.attempts.should eq(3)
        outcome.status.should eq(503)
        outcome.failed?.should be_true
      end
    end

    it "retries 429, 502 and 504 as well" do
      [429, 502, 504].each do |status|
        delays = [] of Time::Span
        serving(responds(status)) do |endpoint, received|
          transport_for(endpoint, delays, max_attempts: 2).post("{}")
          received.size.should eq(2)
        end
      end
    end

    it "stops retrying as soon as the collector recovers" do
      delays = [] of Time::Span
      flaky = ->(context : HTTP::Server::Context, calls : Int32) do
        context.response.status_code = calls < 2 ? 503 : 200
        nil
      end

      serving(flaky) do |endpoint, received|
        outcome = transport_for(endpoint, delays, max_attempts: 5).post("{}")

        outcome.accepted?.should be_true
        outcome.attempts.should eq(2)
        received.size.should eq(2)
        delays.size.should eq(1)
      end
    end

    it "honours Retry-After when the collector sends one" do
      delays = [] of Time::Span

      serving(responds(429, headers: {"Retry-After" => "2"})) do |endpoint, _received|
        transport_for(endpoint, delays, max_attempts: 2).post("{}")

        delays.size.should eq(1)
        delays[0].should eq(2.seconds)
      end
    end

    it "backs off exponentially with jitter when there is no Retry-After" do
      delays = [] of Time::Span

      serving(responds(503)) do |endpoint, _received|
        transport_for(endpoint, delays, max_attempts: 4).post("{}")

        delays.size.should eq(3)
        # Jitter is a uniform draw from half the computed delay to the
        # whole of it, so each is bounded rather than exact -- and the
        # bounds are what the assertion can honestly make.
        delays[0].should be <= 1.second
        delays[0].should be >= 500.milliseconds
        delays[1].should be <= 2.seconds
        delays[1].should be >= 1.second
        delays[2].should be <= 4.seconds
        delays[2].should be >= 2.seconds
      end
    end

    it "clamps a Retry-After that would park the export fiber" do
      Burl::OTel::Transport.retry_after("99999").should eq(Burl::OTel::Transport::MAX_RETRY_AFTER)
    end

    it "reads an HTTP-date Retry-After as well as delta-seconds" do
      now = Time.utc(2026, 9, 24, 12, 0, 0)
      span = Burl::OTel::Transport.retry_after("Thu, 24 Sep 2026 12:00:05 GMT", now)
      span.should eq(5.seconds)
    end

    it "reads a Retry-After in the past as zero rather than as a negative delay" do
      now = Time.utc(2026, 9, 24, 12, 0, 0)
      Burl::OTel::Transport.retry_after("Thu, 24 Sep 2026 11:00:00 GMT", now).should eq(Time::Span.zero)
    end

    it "ignores a Retry-After it cannot read" do
      Burl::OTel::Transport.retry_after("soon").should be_nil
      Burl::OTel::Transport.retry_after(nil).should be_nil
    end
  end

  describe "the error body" do
    it "is carried as opaque diagnostic text, never parsed for a reason" do
      # Paul's collector sends JSON here; the spec says protobuf. The
      # detail must be readable either way and must never be the output
      # of a parse that could itself fail.
      delays = [] of Time::Span

      serving(responds(400, %({"code":3,"message":"ID.UnmarshalJSONIter: length mismatch"}))) do |endpoint, _received|
        detail = transport_for(endpoint, delays).post("{}").detail
        detail.should contain("HTTP 400")
        detail.should contain("length mismatch")
      end
    end

    it "scrubs a binary body into something a panel row can hold" do
      binary = String.new(Bytes[0x08, 0x03, 0x12, 0x07]) + "Status" + String.new(Bytes[0x00, 0x01])
      scrubbed = Burl::OTel::Transport.scrub(binary)

      scrubbed.should contain("Status")
      scrubbed.each_char { |char| char.ascii?.should be_true }
      scrubbed.size.should be <= Burl::OTel::Transport::DETAIL_LIMIT
    end

    it "clamps a very long body" do
      Burl::OTel::Transport.scrub("y" * 5000).size.should eq(Burl::OTel::Transport::DETAIL_LIMIT)
    end
  end

  describe "a collector that is not there" do
    # **The control the brief names and it is the point of this
    # describe.** A run where everything is clean cannot distinguish
    # "handled the failure" from "never sent anything", so each of these
    # asserts a NONZERO failure and then proves the transport is still
    # usable afterwards.
    it "records ConnectionFailed for a refused connection and stays usable" do
      delays = [] of Time::Span
      transport = transport_for("http://127.0.0.1:#{closed_port}/v1/traces", delays)

      outcome = transport.post("{}")
      outcome.failed?.should be_true
      outcome.kind.should eq(Burl::OTel::FailureKind::ConnectionFailed)
      outcome.attempts.should eq(1)

      # Still usable: a second call goes the same way rather than
      # raising on a client left in an unknown state.
      transport.post("{}").kind.should eq(Burl::OTel::FailureKind::ConnectionFailed)
      transport.close
    end

    it "records Timeout for a collector that accepts and then hangs" do
      delays = [] of Time::Span
      hangs = ->(context : HTTP::Server::Context, _calls : Int32) do
        sleep 500.milliseconds
        context.response.status_code = 200
        nil
      end

      serving(hangs) do |endpoint, _received|
        outcome = transport_for(endpoint, delays, timeout: 100.milliseconds).post("{}")

        outcome.failed?.should be_true
        outcome.kind.should eq(Burl::OTel::FailureKind::Timeout)
      end
    end

    it "records into Health, so the failure is nonzero somewhere a person can read it" do
      health = Burl::OTel::Health.new
      delays = [] of Time::Span
      transport = transport_for("http://127.0.0.1:#{closed_port}/v1/traces", delays)

      outcome = transport.post("{}")
      health.record_failure(outcome.kind, outcome.detail)

      health.state.should eq(Burl::OTel::State::Failing)
      health.last_failure_kind.should eq(Burl::OTel::FailureKind::ConnectionFailed)
      health.ever_succeeded?.should be_false
    end
  end

  describe "TLS" do
    it "verifies against a custom CA and exports" do
      delays = [] of Time::Span

      serving(responds(200, %({"partialSuccess":{}})), tls: server_tls) do |endpoint, received|
        outcome = transport_for(endpoint, delays, ca_file: tls_fixture("ca.crt")).post(%({"resourceSpans":[]}))

        outcome.accepted?.should be_true
        received.size.should eq(1)
        received[0].body.should eq(%({"resourceSpans":[]}))
      end
    end

    # **The negative arm, and without it the arm above proves nothing.**
    # A transport that skipped verification entirely would pass the
    # positive one.
    it "REFUSES a server whose certificate is under a different CA, and leaves the process alive" do
      delays = [] of Time::Span

      serving(responds(200), tls: server_tls) do |endpoint, received|
        outcome = transport_for(endpoint, delays, ca_file: tls_fixture("other-ca.crt")).post("{}")

        outcome.failed?.should be_true
        outcome.kind.should eq(Burl::OTel::FailureKind::TlsVerifyFailed)
        outcome.attempts.should eq(1)
        delays.should be_empty

        # Nothing got through, which is the half a status code cannot
        # tell you: the handshake failed before any request was made.
        received.should be_empty
      end

      # And the process is alive to run this: the same endpoint, the
      # right CA, and an export that works.
      serving(responds(200), tls: server_tls) do |endpoint, received|
        transport_for(endpoint, delays, ca_file: tls_fixture("ca.crt")).post("{}").accepted?.should be_true
        received.size.should eq(1)
      end
    end

    it "refuses a TLS server when no CA is supplied at all" do
      # The fixture CA is not in the machine's trust store, so the
      # default store cannot verify it -- which is ADR-0044 §6's
      # measured "no CA supplied: TLS verify failure, no HTTP exchange".
      delays = [] of Time::Span

      serving(responds(200), tls: server_tls) do |endpoint, received|
        outcome = transport_for(endpoint, delays).post("{}")

        outcome.failed?.should be_true
        outcome.kind.should eq(Burl::OTel::FailureKind::TlsVerifyFailed)
        received.should be_empty
      end
    end

    # ADR-0044 §7: *"there is deliberately no `VerifyMode::NONE` branch
    # anywhere, not behind an env var. An escape hatch is what the next
    # surface inherits by copying its neighbour."*
    #
    # A gate rather than a paragraph, and it is a grep over the SOURCE
    # tree only -- `src/`, never `spec/` -- so that the literal in this
    # comment cannot satisfy it. That is also why no comment in `src/`
    # writes the name out.
    it "has no way to switch verification off, anywhere in src/" do
      offending = [] of String

      Dir.glob(File.join(__DIR__, "..", "src", "**", "*.cr")).each do |path|
        offending << path if File.read(path).includes?("VerifyMode::NONE")
      end

      # The control: the grep found files to read, so an empty result
      # means "no match" rather than "no corpus".
      Dir.glob(File.join(__DIR__, "..", "src", "**", "*.cr")).size.should be > 5
      offending.should be_empty
    end
  end

  it "posts a body the encoder produced, which is the only pairing that matters" do
    delays = [] of Time::Span
    resource = Burl::OTel::Resource.new("burl-ui", "1.45.2", "instance", env: {} of String => String, host_name: "spec-host", host_id: "spec-device")
    queue = Burl::OTel::Queue(Burl::OTel::Span).new
    health = Burl::OTel::Health.new

    tracer = Burl::OTel::Tracer.new(
      ->(span : Burl::OTel::Span) { queue.push(span); nil },
      Burl::OTel::Redact.redactor,
      health,
    )

    tracer.span("burl.db.save") { }
    expect_raises(ArgumentError) { tracer.span("burl.db.migrate") { raise ArgumentError.new("secret value 42") } }

    payload = Burl::OTel::TraceEncoder.encode(queue.drain, resource)
    payload.span_count.should eq(2)

    serving(responds(200, %({"partialSuccess":{}}))) do |endpoint, received|
      outcome = transport_for(endpoint, delays).post(payload.body)
      outcome.accepted?.should be_true
      health.record_success(payload.span_count, queue.take_dropped)

      # What the collector received is conformant, and carries no
      # message from the exception that was not on the allowlist.
      document = JSON.parse(received[0].body)
      spans = document["resourceSpans"][0]["scopeSpans"][0]["spans"].as_a
      spans.size.should eq(2)
      spans[0]["traceId"].as_s.should match(/\A[0-9a-f]{32}\z/)
      spans[0]["kind"].raw.should be_a(Int64)
      spans[0]["startTimeUnixNano"].raw.should be_a(String)

      received[0].body.should_not contain("secret value 42")
      event = spans[1]["events"][0]
      event["name"].as_s.should eq("exception")
      keys = event["attributes"].as_a.map { |entry| entry["key"].as_s }
      keys.should contain("burl.exception.message_withheld")
      keys.should_not contain("exception.message")
    end

    health.state.should eq(Burl::OTel::State::Working)
    health.sent.should eq(2)
  end
end

# #569, the Crystal 1.21 bump. A server that answers WITHOUT reading the
# request body closes the connection after each response, so every
# kept-alive POST after the first meets a peer that has already hung up.
# 1.19's `HTTP::Client` retried that once, silently; 1.21 retries only
# replayable requests, and a POST with a body is not one. Transport now
# owns that retry (`#post_retrying_a_stale_connection`), and these pin it.
private def serving_without_reading_bodies(&)
  calls = 0
  server = HTTP::Server.new do |context|
    calls += 1
    context.response.status_code = 200
    context.response.print(%({"partialSuccess":{}}))
  end
  address = server.bind_tcp("127.0.0.1", 0)
  spawn { server.listen }
  Fiber.yield
  begin
    yield "http://127.0.0.1:#{address.port}/v1/traces", -> { calls }
  ensure
    server.close
  end
end

describe "Burl::OTel::Transport on a kept-alive connection the server has closed (#569)" do
  # The failing shape on 1.21 without the retry: every second post raised
  # IO::EOFError, so 5 posts gave 3 successes (measured, and the same
  # alternation exporter_spec's transition sink saw as 20 of 40).
  it "delivers every post, once each, by retrying once on a fresh connection" do
    serving_without_reading_bodies do |endpoint, calls|
      delays = [] of Time::Span
      transport = transport_for(endpoint, delays, max_attempts: 1)
      outcomes = (1..5).map { transport.post("{}") }
      outcomes.map(&.kind).uniq.should eq [Burl::OTel::FailureKind::None]
      calls.call.should eq 5
      delays.should be_empty # the stale retry is immediate, never a backoff
    end
  end

  it "counts only the peer-closed signals as stale, and never a timeout" do
    Burl::OTel::Transport.stale_connection?(IO::EOFError.new("Unexpected end of http response")).should be_true
    Burl::OTel::Transport.stale_connection?(IO::Error.from_os_error("write", Errno::EPIPE)).should be_true
    Burl::OTel::Transport.stale_connection?(IO::Error.from_os_error("read", Errno::ECONNRESET)).should be_true
    Burl::OTel::Transport.stale_connection?(IO::TimeoutError.new("Read timed out")).should be_false
    Burl::OTel::Transport.stale_connection?(IO::Error.from_os_error("connect", Errno::ECONNREFUSED)).should be_false
  end
end
