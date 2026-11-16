# The OTLP Resource: who is emitting, expressed as attributes.
#
# **SIGNAL-AGNOSTIC** (ADR-0044 §8). One `Resource` is built per process
# and every signal carries the same one -- a metrics exporter posting to
# `/v1/metrics` attaches this object unchanged.
module Burl
  module OTel
    # The identity attached to every export from this process.
    #
    # ## What it must carry, and why each one earns its place
    #
    # ADR-0044 §6 binds the set. `service.name`, `service.version` and
    # `service.instance.id` are the semantic convention for "which
    # program, which build, which run" -- and the instance id is the one
    # that makes #563 answerable at all, because the question is always
    # *what was different about the occurrence that crashed* and that
    # needs one run separable from the next.
    #
    # `telemetry.sdk.name`, `.language` and `.version` say which
    # exporter produced the bytes. They are worth more here than in a
    # vendored SDK: burl emits OTLP/JSON from a shard nobody outside
    # this repo tracks the spec for, so the day a collector rejects a
    # body, the answer to *which encoder wrote this* is in the payload
    # rather than in somebody's memory of which release they are
    # running.
    #
    # ## Precedence, lowest to highest
    #
    #     the arguments (burl's own defaults, e.g. "burl-ui")
    #       < OTEL_RESOURCE_ATTRIBUTES
    #         < OTEL_SERVICE_NAME
    #
    # The top of that chain is the spec's, stated in ADR-0044 §6:
    # `OTEL_SERVICE_NAME` **beats** a `service.name` inside
    # `OTEL_RESOURCE_ATTRIBUTES`. It is asserted rather than trusted,
    # because it is the one ordering in this file a reader would guess
    # backwards -- the specific-looking variable wins over the general
    # one, not the other way round.
    #
    # The bottom is ours and is the ordinary layering: an argument is a
    # compiled-in default and an environment variable is a person at a
    # machine saying otherwise. burl's own `BURL_TRACE*` variables sit
    # above all three (ADR-0044 §4) and are resolved before anything
    # here is called; this file knows only the conforming `OTEL_*` base.
    #
    # ## Which machine (plan 1307, SPANID)
    #
    # `host.name` and `host.id` tell machines apart in a trace backend:
    # two laptops on one collector otherwise differ only by an instance
    # id, which changes on every run. Both are semantic-convention names.
    # They are arguments, never read here, so this shard needs nothing
    # from `burl-backend`; `Burl::Trace.resource` passes this machine's
    # name and its device id. Like the other arguments, they sit under
    # `OTEL_RESOURCE_ATTRIBUTES`. They are required so that a binary
    # building its own resource cannot leave the machine out by accident.
    class Resource
      # The instance id is a fresh v4-shaped random per process, because
      # "which run" is the question and nothing on the machine answers
      # it. It is deliberately not the device id: that travels in pins
      # already and identifies a machine across runs, which is what
      # `host.id` carries.
      getter attributes : Attributes

      # `env` is a parameter rather than a direct `ENV` read so the
      # precedence above can be asserted without a spec mutating the
      # process environment -- which, with specs in one process, is a
      # test that changes the world its neighbours run in.
      def initialize(
        service_name : String,
        service_version : String,
        instance_id : String = Resource.generate_instance_id,
        env : Hash(String, String) = ENV.to_h,
        *,
        host_name : String,
        host_id : String,
      )
        @attributes = Attributes.new
        @attributes["service.name"] = service_name
        @attributes["service.version"] = service_version
        @attributes["service.instance.id"] = instance_id
        @attributes["host.name"] = host_name
        @attributes["host.id"] = host_id
        @attributes["telemetry.sdk.name"] = "burl-otel"
        @attributes["telemetry.sdk.language"] = "crystal"
        @attributes["telemetry.sdk.version"] = VERSION

        @attributes.merge!(Resource.parse_resource_attributes(env["OTEL_RESOURCE_ATTRIBUTES"]?))

        # Last, so it wins. See the precedence note above.
        if name = env["OTEL_SERVICE_NAME"]?
          @attributes["service.name"] = name unless name.empty?
        end
      end

      def [](key : String) : AttributeValue
        @attributes[key]
      end

      def []?(key : String) : AttributeValue?
        @attributes[key]?
      end

      def service_name : String
        # `service.name` is written by the constructor and only ever
        # overwritten with another `String`, so the cast is a statement
        # about this class rather than a hope about the data.
        @attributes["service.name"].as(String)
      end

      # 128 random bits rendered as hex.
      #
      # Not a conforming UUIDv4 -- the version and variant nibbles are
      # not set -- and that is fine, because the semantic convention for
      # `service.instance.id` asks for a string that is unique for the
      # lifetime of the instance and merely *recommends* a UUID. What it
      # must not be is guessable across runs, which is what
      # `Random::Secure` buys.
      def self.generate_instance_id : String
        Random::Secure.random_bytes(16).hexstring
      end

      # `OTEL_RESOURCE_ATTRIBUTES` is a W3C Baggage-shaped list:
      # comma-separated `key=value`, optional whitespace around either,
      # values percent-encoded.
      #
      # Every value arrives as a `String`. The spec has no type syntax
      # in this variable, so `page_count=512` is the five characters and
      # not the number -- guessing otherwise would mean a resource
      # attribute changing type when somebody's value happened to look
      # numeric.
      #
      # Malformed entries are skipped rather than raising. This is a
      # variable a person exports in a shell profile, and a typo in it
      # must not be the reason burl fails to start; the honest failure
      # for *tracing itself* being misconfigured is ADR-0044 §7's, and
      # it is about the endpoint, not about a stray comma.
      def self.parse_resource_attributes(raw : String?) : Attributes
        attributes = Attributes.new
        return attributes if raw.nil? || raw.empty?

        raw.split(',') do |entry|
          key, separator, value = entry.partition('=')
          next if separator.empty?

          key = key.strip
          next if key.empty?

          attributes[key] = URI.decode(value.strip)
        end

        attributes
      end
    end
  end
end
