# The wire: endpoint resolution, the TLS context, the POST, the retry
# policy, and the classification of what came back.
#
# **SIGNAL-AGNOSTIC** (ADR-0044 §8). The signal appears exactly once, as
# the `signal_path` argument to `.endpoint` -- a metrics exporter passes
# `"/v1/metrics"` and gets the same object back. If a declaration, a
# signature or a branch in this file ever names `Span`, that is the seam
# closing and it should be resisted.
#
# ## Four rules that are narrower than the instinct, and why each is
#
# **Retry only 429, 502, 503 and 504.** ADR-0044 §6, and it is a
# measurement rather than a preference: a plain-`http` endpoint against
# Paul's TLS-only collector returns **400**, so a retry policy built on
# "5xx and a few 4xx" would turn a scheme typo into a loop that never
# surfaces the typo. The same argument covers the connection and TLS
# failures below, which are also configuration errors far more often
# than they are weather.
#
# **A 200 with `partialSuccess` MUST NOT be retried.** It is a working
# collector saying it kept some and refused others; retrying is a storm
# against something that is fine. `Health#record_partial_success` is the
# counted outcome for it, and `State::Rejecting` keeps it distinguisha-
# ble from a failure everywhere the record is read.
#
# **Never parse an error body.** The spec says every 4xx/5xx body is a
# protobuf `Status` even for a JSON request; Paul's collector sends JSON
# (measured 2026-09-24). Neither can be assumed, so this file reads the
# status code and `Retry-After`, and treats the body as **opaque
# diagnostic text** -- scrubbed and clamped for a panel row. A failure
# to parse it is never reported as the reason the export failed, and the
# way that is guaranteed is that there is no parse on that path at all.
#
# **Refuse a protocol rather than downgrading it.** `grpc` and
# `http/protobuf` are stated non-conformances (ADR-0044 §6) and they
# refuse loudly with the reason. A silent downgrade to JSON is how
# somebody spends an afternoon wondering why their protobuf receiver is
# quiet.
#
# ## There is no way to switch verification off
#
# ADR-0044 §7, stated as a refusal because an escape hatch is what the
# next surface inherits by copying its neighbour. `verify_mode` is set
# to `PEER` and nothing reads an environment variable to decide
# otherwise. `transport_spec.cr` greps this whole `src/` tree for the
# name of the mode that would turn it off, so the rule is a gate rather
# than a paragraph -- which is also why that name is not written
# anywhere in these comments.
require "http/client"
require "openssl"
require "json"
require "uri"

module Burl
  module OTel
    # A setting that is wrong, refused at the moment it is made.
    #
    # ADR-0044 §7: *"a configuration error refuses at the moment it is
    # made, not at export time"*, so that the Tracing panel's checkbox
    # does not latch on over an exporter that will never send anything.
    # It carries the `FailureKind` a caller with no panel -- `burl-mcp`,
    # the CLI -- records instead.
    class ConfigurationError < Exception
      getter kind : FailureKind

      def initialize(@kind : FailureKind, message : String)
        super(message)
      end
    end

    # One HTTP POST of an already-encoded body, with the retry policy
    # and the classification around it.
    class Transport
      # The spec's default for OTLP/HTTP.
      DEFAULT_ENDPOINT = "http://localhost:4318"

      # `OTEL_EXPORTER_OTLP_TIMEOUT`'s default, which the spec states in
      # milliseconds (10000).
      DEFAULT_TIMEOUT = 10.seconds

      # The four ADR-0044 §6 permits, and the list is the whole policy.
      RETRYABLE_STATUS = [429, 502, 503, 504]

      # Three attempts, so a collector restarting mid-batch is survived
      # and a collector that is down does not hold the export fiber for
      # longer than the batch interval it is blocking.
      DEFAULT_MAX_ATTEMPTS = 3

      # Exponential from here, doubling, capped. The cap matters more
      # than the base: `Retry-After` is honoured when the collector
      # sends one, and a collector that sends a very large one is not
      # allowed to park this fiber for an hour.
      BASE_BACKOFF       = 1.second
      MAX_BACKOFF        = 30.seconds
      MAX_RETRY_AFTER    = 60.seconds
      JITTER_FRACTION    = 0.5
      DETAIL_LIMIT       = 200
      SUPPORTED_PROTOCOL = "http/json"
      REFUSED_PROTOCOLS  = ["grpc", "http/protobuf"]
      # Only the traces path is named. ADR-0044 §8 is direction and not
      # scope -- it grants nothing -- and a `METRICS_SIGNAL_PATH` with
      # no reader would be this file claiming a signal that does not
      # exist yet. `.endpoint` takes the path as an argument, which is
      # where the seam actually is.
      TRACES_SIGNAL_PATH = "/v1/traces"

      # What one call to `#post` came to.
      #
      # `rejected` rather than `sent`: this object never knows how many
      # items were in the body it was handed, so the caller subtracts --
      # which is the same division `Health#record_partial_success`
      # already documents.
      struct Outcome
        getter status : Int32?
        getter kind : FailureKind
        getter detail : String
        getter rejected : Int64
        getter attempts : Int32
        getter retry_after : Time::Span?
        getter? retryable : Bool

        def initialize(
          @kind : FailureKind = FailureKind::None,
          @status : Int32? = nil,
          @detail : String = "",
          @rejected : Int64 = 0_i64,
          @attempts : Int32 = 1,
          @retryable : Bool = false,
          @retry_after : Time::Span? = nil,
        )
        end

        # Accepted in full. Deliberately not `!failed?`: a partial
        # success is neither, and a predicate pair that made it one
        # would be how it gets recorded as the wrong thing.
        def accepted? : Bool
          @kind.none?
        end

        def partial? : Bool
          @kind.partial_success?
        end

        def failed? : Bool
          !accepted? && !partial?
        end

        def with_attempts(attempts : Int32) : Outcome
          Outcome.new(@kind, @status, @detail, @rejected, attempts, @retryable, @retry_after)
        end
      end

      getter endpoint : URI
      getter timeout : Time::Span
      getter max_attempts : Int32

      # `sleeper` and `random` are parameters for one reason each, and
      # both are about the specs being runnable rather than about
      # flexibility. A backoff that slept for real would make the retry
      # examples take tens of seconds, which is a suite nobody runs; and
      # a jitter that could not be pinned would make "the delay grows"
      # an assertion about a random number.
      def initialize(
        @endpoint : URI,
        ca_file : String? = nil,
        @headers : HTTP::Headers = HTTP::Headers.new,
        @timeout : Time::Span = DEFAULT_TIMEOUT,
        @max_attempts : Int32 = DEFAULT_MAX_ATTEMPTS,
        @sleeper : Proc(Time::Span, Nil) = ->(delay : Time::Span) { sleep delay },
        @random : Random = Random.new,
      )
        raise ArgumentError.new("max_attempts must be positive, got #{@max_attempts}") if @max_attempts < 1

        scheme = @endpoint.scheme
        unless scheme == "http" || scheme == "https"
          raise ConfigurationError.new(
            FailureKind::Misconfigured,
            "endpoint scheme must be http or https, got #{scheme.inspect}"
          )
        end

        @tls = scheme == "https" ? Transport.tls_context(ca_file) : nil

        # A CA file supplied for a plain-`http` endpoint is a person who
        # believes they have TLS and does not. ADR-0044 §7's whole
        # subject is the failure nobody sees, and silently ignoring the
        # setting is exactly that shape.
        if scheme == "http" && ca_file && !ca_file.empty?
          raise ConfigurationError.new(
            FailureKind::Misconfigured,
            "a CA file was supplied for an http:// endpoint, which is not verified at all; " \
            "use https:// or remove the CA file"
          )
        end
      end

      # The TLS client context, built here so that a CA that cannot be
      # loaded fails at **construction** rather than at export time.
      #
      # `OpenSSL::SSL::Context::Client#ca_certificates=` is
      # `SSL_CTX_load_verify_locations` and raises unless it returns 1.
      # Measured on Crystal 1.19.1 rather than assumed, all three ways
      # it can go wrong, and all three raise `OpenSSL::Error`:
      #
      #     missing file   error:80000002:system library::No such file or directory
      #     not a cert     error:05800088:x509 ... no certificate or crl found
      #     a directory    error:05800088:x509 ... no certificate or crl found
      #
      # That is the property ADR-0044 §7 leans on for the Tracing panel:
      # the checkbox cannot latch on over a CA path that was typed
      # wrong, because there is no object to enable.
      def self.tls_context(ca_file : String?) : OpenSSL::SSL::Context::Client
        context = OpenSSL::SSL::Context::Client.new

        if ca = ca_file
          unless ca.empty?
            begin
              context.ca_certificates = ca
            rescue exception : OpenSSL::Error
              raise ConfigurationError.new(
                FailureKind::CaUnreadable,
                "could not load the CA certificate: #{exception.message}"
              )
            end
          end
        end

        # Crystal's client context already defaults to PEER (measured),
        # and it is set anyway: a default is a fact about a dependency
        # and this is a statement about burl. There is deliberately no
        # branch that sets anything else -- ADR-0044 §7.
        context.verify_mode = OpenSSL::SSL::VerifyMode::PEER
        context
      end

      # The URL to POST to, and **the rule reads backwards** so it is
      # worth saying in one line: a **generic** endpoint has the signal
      # path **appended**, a **per-signal** endpoint is used **as-is**.
      #
      # ADR-0044 §6. `OTEL_EXPORTER_OTLP_ENDPOINT` is a base --
      # `http://host:4318` becomes `http://host:4318/v1/traces` -- while
      # `OTEL_EXPORTER_OTLP_TRACES_ENDPOINT` is the whole URL and gets
      # nothing appended. Getting it the other way round produces a 404
      # from a collector that is working, which is the most expensive
      # kind of configuration bug to read.
      def self.endpoint(
        signal_path : String,
        generic : String? = nil,
        per_signal : String? = nil,
      ) : URI
        if per_signal && !per_signal.empty?
          return parse_endpoint(per_signal)
        end

        base = generic && !generic.empty? ? generic : DEFAULT_ENDPOINT
        parse_endpoint(base.rstrip('/') + signal_path)
      end

      def self.parse_endpoint(raw : String) : URI
        uri = URI.parse(raw)
        unless uri.scheme == "http" || uri.scheme == "https"
          raise ConfigurationError.new(
            FailureKind::Misconfigured,
            "endpoint must be an http:// or https:// URL, got #{raw.inspect}"
          )
        end
        uri
      rescue exception : URI::Error
        raise ConfigurationError.new(
          FailureKind::Misconfigured,
          "endpoint is not a URL: #{exception.message}"
        )
      end

      # Refuses `grpc` and `http/protobuf` with the reason, per
      # ADR-0044 §6's stated non-conformance list.
      #
      # `nil` and an empty value are accepted rather than refused, and
      # that is the non-conformance itself rather than an oversight: the
      # spec's default for this variable is `http/protobuf`, and burl
      # sends JSON when nobody has said anything. What is refused is
      # somebody **explicitly** asking for a protocol this shard does
      # not speak, because that is the person who would otherwise sit
      # watching a quiet receiver.
      def self.check_protocol!(protocol : String?) : Nil
        return if protocol.nil?

        value = protocol.strip.downcase
        return if value.empty? || value == SUPPORTED_PROTOCOL

        if REFUSED_PROTOCOLS.includes?(value)
          raise ConfigurationError.new(
            FailureKind::Misconfigured,
            "OTEL_EXPORTER_OTLP_PROTOCOL=#{value} is not supported by burl-otel, which " \
            "speaks #{SUPPORTED_PROTOCOL} only (ADR-0044 §6). Refusing rather than " \
            "downgrading to JSON, because a silent downgrade leaves a #{value} receiver quiet."
          )
        end

        raise ConfigurationError.new(
          FailureKind::Misconfigured,
          "OTEL_EXPORTER_OTLP_PROTOCOL=#{value} is not a protocol burl-otel knows; " \
          "it speaks #{SUPPORTED_PROTOCOL} only (ADR-0044 §6)."
        )
      end

      # `OTEL_EXPORTER_OTLP_HEADERS`, which is W3C-Baggage-shaped:
      # comma-separated `key=value`, percent-encoded values.
      #
      # Same shape and same forgiveness as
      # `Resource.parse_resource_attributes`, for the same reason -- it
      # is a variable a person exports in a shell profile and a stray
      # comma must not be why burl will not start. What a malformed
      # *endpoint* does is different and louder, above.
      def self.parse_headers(raw : String?) : HTTP::Headers
        headers = HTTP::Headers.new
        return headers if raw.nil? || raw.empty?

        raw.split(',') do |entry|
          key, separator, value = entry.partition('=')
          next if separator.empty?

          key = key.strip
          next if key.empty?

          headers[key] = URI.decode(value.strip)
        end

        headers
      end

      # `OTEL_EXPORTER_OTLP_TIMEOUT`, which the spec states in
      # **milliseconds**. A value that is not a positive integer falls
      # back to the default rather than raising: it is the same shell
      # profile, and the honest refusal ADR-0044 §7 asks for is about
      # the endpoint and the CA, not about a stray unit.
      def self.parse_timeout(raw : String?, default : Time::Span = DEFAULT_TIMEOUT) : Time::Span
        return default if raw.nil?

        millis = raw.strip.to_i64?
        return default if millis.nil? || millis <= 0

        millis.milliseconds
      end

      # Posts `body`, retrying only what ADR-0044 §6 permits.
      #
      # Never raises. Every failure is an `Outcome` carrying a
      # `FailureKind`, because the caller is an export fiber whose
      # fourth property is that telemetry cannot crash the application
      # -- and a method that sometimes returns an outcome and sometimes
      # raises is a method whose callers have two paths to get right.
      def post(body : String) : Outcome
        attempt = 0

        loop do
          attempt += 1
          outcome = attempt_post(body).with_attempts(attempt)

          return outcome unless outcome.retryable?
          return outcome if attempt >= @max_attempts

          @sleeper.call(delay_for(outcome, attempt))
        end
      end

      def close : Nil
        @client.try(&.close)
      rescue
        # A close that raises has nothing to tell anybody: the client is
        # being discarded either way, and this shard has no logging.
      ensure
        @client = nil
      end

      @client : HTTP::Client? = nil

      private def attempt_post(body : String) : Outcome
        response = post_retrying_a_stale_connection(body)
        classify(response)
      rescue exception : IO::TimeoutError
        discard_client
        Outcome.new(FailureKind::Timeout, detail: "no response within #{@timeout}")
      rescue exception : OpenSSL::SSL::Error
        # The server presented something this machine will not verify.
        # Not retried: a certificate that does not verify now will not
        # verify in two seconds, and ADR-0044 §7 wants it surfaced
        # rather than looped on.
        discard_client
        Outcome.new(FailureKind::TlsVerifyFailed, detail: Transport.scrub(exception.message || exception.class.name))
      rescue exception : IO::Error
        # Refused, reset, unreachable, DNS: `Socket::ConnectError` and
        # `Socket::Addrinfo::Error` are both `IO::Error`, and so is a
        # connection that died mid-body.
        discard_client
        Outcome.new(FailureKind::ConnectionFailed, detail: Transport.scrub(exception.message || exception.class.name))
      rescue exception
        # The transport itself raised where it had no business raising.
        # Recorded, never propagated -- ADR-0044's fourth property.
        discard_client
        Outcome.new(FailureKind::Internal, detail: exception.class.name)
      end

      # #569: one retry on a fresh connection when a KEPT-ALIVE one turns
      # out to be dead, because Crystal 1.21's `HTTP::Client` stopped
      # doing it for us.
      #
      # Up to 1.19, `HTTP::Client#exec` retried any request once, silently,
      # when a reused connection failed ("Server probably closed the
      # connection"). 1.21 retries only when `Request#replayable?`, and a
      # request with a body never is (stdlib `http/request.cr`, modelled on
      # Go's net/http). An OTLP export is a POST with a body. So on 1.21 a
      # collector that closes an idle keep-alive between batches -- or any
      # server that answers without reading the body, which closes the
      # connection after every response -- costs a whole batch and a
      # working/failing flap, where 1.19 hid it. Measured on the bump: the
      # transition-sink examples in `exporter_spec.cr` saw 20 of 40 exports
      # arrive, every second POST raising `IO::EOFError`.
      #
      # So the retry is ours now, and deliberately as narrow as the one it
      # replaces:
      #
      # - **Only for a reused client.** A fresh connection that fails did
      #   not meet a stale peer, and retrying it just doubles the failure.
      # - **Only on the signals of a connection the peer already closed**:
      #   EOF before any response, ECONNRESET, EPIPE. `.stale_connection?`
      #   is the whole list.
      # - **Never on a timeout.** A peer that is slow is not stale, and a
      #   retry would double the wait the caller budgeted for.
      # - **Once.** The second failure is the answer, and it is classified
      #   below like any other.
      #
      # **Risk accepted, the same one 1.19 took on our behalf:** a server
      # that processed the batch and THEN reset the connection receives it
      # twice. OTLP gives the collector no way to deduplicate, so that is a
      # duplicated batch, not a lost one -- the direction ADR-0044's
      # "measurements, never content" design can best afford.
      private def post_retrying_a_stale_connection(body : String) : HTTP::Client::Response
        reused = !@client.nil?
        begin
          client.post(@endpoint.request_target, headers: request_headers, body: body)
        rescue exception : IO::Error
          raise exception unless reused && Transport.stale_connection?(exception)
          discard_client
          client.post(@endpoint.request_target, headers: request_headers, body: body)
        end
      end

      # The signals of a kept-alive connection the peer has already closed.
      # Public so the spec can pin the list rather than infer it.
      def self.stale_connection?(exception : IO::Error) : Bool
        return false if exception.is_a?(IO::TimeoutError)
        return true if exception.is_a?(IO::EOFError)
        exception.os_error.in?(Errno::ECONNRESET, Errno::EPIPE)
      end

      private def classify(response : HTTP::Client::Response) : Outcome
        status = response.status_code

        return classify_success(response) if status >= 200 && status < 300

        retryable = RETRYABLE_STATUS.includes?(status)

        Outcome.new(
          FailureKind::HttpError,
          status: status,
          detail: http_detail(response),
          retryable: retryable,
          retry_after: retryable ? Transport.retry_after(response.headers["Retry-After"]?) : nil,
        )
      end

      # A 2xx. The **one** body this file parses, and only for
      # `partialSuccess`.
      #
      # A body that will not parse is treated as full acceptance rather
      # than as a failure. ADR-0044 §6 is explicit that a parse failure
      # must never be reported as the reason an export failed, and the
      # collector has already said 200 -- inventing a failure from our
      # own inability to read its reply would be the exporter reporting
      # on itself and blaming the far end.
      private def classify_success(response : HTTP::Client::Response) : Outcome
        rejected, message = Transport.partial_success(response.body)
        return Outcome.new(FailureKind::None, status: response.status_code) if rejected <= 0

        Outcome.new(
          FailureKind::PartialSuccess,
          status: response.status_code,
          detail: Transport.scrub(message.empty? ? "#{rejected} rejected" : message),
          rejected: rejected,
        )
      end

      # `rejectedSpans` (or `rejectedDataPoints`, or `rejectedLogRecords`
      # -- this file stays signal-agnostic by reading whichever
      # `rejected*` key is present) and the `errorMessage` beside it.
      #
      # The count is an int64 and therefore a **JSON string** in a
      # conforming reply; a number is accepted too, because a collector
      # that sends one is still telling us something true and this is a
      # reader rather than the conformance test.
      def self.partial_success(body : String) : {Int64, String}
        return {0_i64, ""} if body.empty?

        parsed = JSON.parse(body)
        partial = parsed["partialSuccess"]?
        return {0_i64, ""} unless partial

        rejected = 0_i64
        partial.as_h.each do |key, value|
          next unless key.starts_with?("rejected")
          rejected += to_i64(value)
        end

        message = partial["errorMessage"]?.try(&.as_s?) || ""
        {rejected, message}
      rescue
        # Not a failure. See `#classify_success`.
        {0_i64, ""}
      end

      private def self.to_i64(value : JSON::Any) : Int64
        if int = value.as_i64?
          int
        elsif str = value.as_s?
          str.to_i64? || 0_i64
        else
          0_i64
        end
      end

      # `Retry-After` is either delta-seconds or an HTTP-date, and both
      # are accepted. Clamped, because honouring a collector's "come
      # back in an hour" would park the export fiber for an hour with a
      # queue filling behind it.
      def self.retry_after(raw : String?, now : Time = Time.utc) : Time::Span?
        return nil if raw.nil?

        value = raw.strip
        return nil if value.empty?

        span =
          if seconds = value.to_i64?
            seconds.seconds
          elsif at = HTTP.parse_time(value)
            at - now
          end

        return nil if span.nil?
        return Time::Span.zero if span < Time::Span.zero

        span > MAX_RETRY_AFTER ? MAX_RETRY_AFTER : span
      end

      # The status line, plus the body as opaque diagnostic text.
      #
      # It is **not parsed** -- see this file's header. Scrubbing is not
      # redaction and is not pretending to be: a protobuf `Status`
      # message rendered into a panel row would otherwise be a line of
      # control characters, and the clamp is what keeps a row a row.
      private def http_detail(response : HTTP::Client::Response) : String
        line = "HTTP #{response.status_code}"
        body = Transport.scrub(response.body)
        body.empty? ? line : "#{line}: #{body}"
      end

      # Printable ASCII, clamped. Everything else becomes `.`, which is
      # what a hex dumper does and reads as "there were bytes here".
      def self.scrub(text : String, limit : Int32 = DETAIL_LIMIT) : String
        out = String.build do |io|
          count = 0
          text.each_char do |char|
            break if count >= limit
            io << (char.ascii? && (char.printable? || char == ' ') ? char : '.')
            count += 1
          end
        end
        out.strip
      end

      # `Retry-After` when the collector sent one, exponential backoff
      # with jitter when it did not.
      #
      # The jitter is **full-width downward** -- a uniform draw from
      # half the computed delay to the whole of it -- which is the shape
      # that stops several burls that lost the same collector from
      # coming back in lockstep.
      private def delay_for(outcome : Outcome, attempt : Int32) : Time::Span
        if after = outcome.retry_after
          return after
        end

        exponential = BASE_BACKOFF * (1 << Math.min(attempt - 1, 16))
        capped = exponential > MAX_BACKOFF ? MAX_BACKOFF : exponential
        capped * (1.0 - JITTER_FRACTION * @random.rand)
      end

      private def request_headers : HTTP::Headers
        headers = @headers.dup
        headers["Content-Type"] = "application/json"
        headers
      end

      private def client : HTTP::Client
        existing = @client
        return existing if existing

        fresh =
          if tls = @tls
            HTTP::Client.new(@endpoint, tls: tls)
          else
            HTTP::Client.new(@endpoint)
          end
        fresh.connect_timeout = @timeout
        fresh.read_timeout = @timeout
        fresh.write_timeout = @timeout
        @client = fresh
      end

      # A connection that raised is a connection whose state nobody
      # knows. Keeping it would mean the next attempt inherits it, which
      # is how one refused connection becomes a permanent failure.
      private def discard_client : Nil
        close
      end
    end
  end
end
